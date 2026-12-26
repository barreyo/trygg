defmodule Trygg.Wrapped.Stats do
  @moduledoc """
  The raw numbers behind a wrapped recap: diapers, weight and feeding for one
  child, counting only entries logged before `until`.

  Pure reads (plain SQL, no writes). Times are returned as naive datetimes in
  the child's own time zone ("local"), dates as `Date`, counts as integers.
  `Trygg.Wrapped.Builder` turns this into what the player shows.
  """

  alias Trygg.Families.Child
  alias Trygg.Repo

  # The diaper counts that unlock an achievement.
  @achievement_diapers [100, 250, 500, 1000, 2000, 3000]

  @type t :: map()

  @doc """
  Collects the stats for `child` as of `until` (a UTC `DateTime`).
  `milestones` are diaper counts whose dates the report card needs.
  """
  @spec collect(Child.t(), DateTime.t(), [pos_integer()]) :: t()
  def collect(%Child{} = child, %DateTime{} = until, milestones \\ []) do
    until = until |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)
    tz = child.timezone
    id = child.id

    entries = """
    WITH e AS (
      SELECT e.id, e.type, e.data, e.started_at, e.ended_at, e.logged_via,
             (e.started_at AT TIME ZONE 'UTC' AT TIME ZONE $2) AS local_at
      FROM log_entries e
      WHERE e.child_id = $1 AND e.started_at < $3
    ),
    d AS (SELECT *, data->>'kind' AS kind FROM e WHERE type = 'diaper'),
    f AS (SELECT *, (data->>'amount_ml')::float AS ml FROM e WHERE type = 'feeding'),
    b AS (SELECT *, extract(epoch FROM ended_at - started_at) / 60.0 AS mins
          FROM e WHERE type = 'breastfeeding' AND ended_at IS NOT NULL),
    s AS (SELECT *, extract(epoch FROM ended_at - started_at) / 60.0 AS mins
          FROM e WHERE type = 'sleep' AND ended_at IS NOT NULL
            AND ended_at - started_at <= interval '16 hours' AND ended_at > started_at)
    """

    q = fn sql, params -> query(entries <> sql, params) end
    base = [id, tz, until]

    %{
      now_local:
        until
        |> DateTime.from_naive!("Etc/UTC")
        |> DateTime.shift_zone!(tz)
        |> DateTime.to_naive(),
      diaper_totals:
        q.(
          "SELECT count(*) AS total, min(local_at) AS first_at, max(local_at) AS last_at FROM d",
          base
        )
        |> hd(),
      diaper_by_kind: q.("SELECT kind, count(*) AS n FROM d GROUP BY 1", base),
      diaper_by_week:
        q.(
          """
          SELECT date_trunc('week', local_at)::date AS week, count(*) AS n,
                 count(*) FILTER (WHERE kind = 'pee') AS pee,
                 count(*) FILTER (WHERE kind = 'poo') AS poo,
                 count(*) FILTER (WHERE kind = 'mixed') AS mixed
          FROM d GROUP BY 1 ORDER BY 1
          """,
          base
        ),
      diaper_by_day:
        q.("SELECT local_at::date AS day, count(*) AS n FROM d GROUP BY 1 ORDER BY 1", base),
      diaper_milestones: milestone_dates(q, base, milestones),
      diaper_by_weekday:
        q.(
          "SELECT extract(isodow FROM local_at)::int AS dow, count(*) AS n FROM d GROUP BY 1 ORDER BY 1",
          base
        ),
      diaper_busiest_days:
        q.(
          "SELECT local_at::date AS day, count(*) AS n FROM d GROUP BY 1 ORDER BY 2 DESC, 1 DESC LIMIT 5",
          base
        ),
      entry_total: q.("SELECT count(*) AS n FROM e", base) |> hd(),
      bottle_max:
        q.(
          "SELECT local_at::date AS day, ml FROM f WHERE ml IS NOT NULL ORDER BY ml DESC, local_at LIMIT 1",
          base
        ),
      sleep_totals:
        q.(
          "SELECT count(*) AS sessions, COALESCE(sum(mins), 0) AS total_min, COALESCE(max(mins), 0) AS max_min FROM s",
          base
        )
        |> hd(),
      sleep_longest:
        q.(
          "SELECT local_at::date AS day, mins FROM s ORDER BY mins DESC, local_at LIMIT 1",
          base
        ),
      sleep_by_week:
        q.(
          """
          SELECT date_trunc('week', local_at)::date AS week, count(*) AS sessions,
                 sum(mins) AS total_min, max(mins) AS max_min
          FROM s GROUP BY 1 ORDER BY 1
          """,
          base
        ),
      growth:
        query(
          """
          SELECT (measured_at AT TIME ZONE 'UTC' AT TIME ZONE $2)::date AS day, weight_g
          FROM growth_measurements
          WHERE child_id = $1 AND measured_at < $3 AND weight_g IS NOT NULL
          ORDER BY measured_at
          """,
          base
        ),
      bottle_totals:
        q.(
          """
          SELECT count(*) AS feeds, COALESCE(sum(ml), 0) AS total_ml, min(local_at) AS first_at
          FROM f
          """,
          base
        )
        |> hd(),
      bottle_by_week:
        q.(
          """
          SELECT date_trunc('week', local_at)::date AS week, count(*) AS feeds,
                 avg(ml) AS avg_ml
          FROM f GROUP BY 1 ORDER BY 1
          """,
          base
        ),
      bottle_by_hour:
        q.(
          "SELECT extract(hour FROM local_at)::int AS hour, count(*) AS n FROM f GROUP BY 1 ORDER BY 1",
          base
        ),
      bottle_biggest_day:
        q.(
          """
          SELECT local_at::date AS day, count(*) AS feeds, sum(ml) AS ml
          FROM f GROUP BY 1 ORDER BY 3 DESC, 1 LIMIT 1
          """,
          base
        ),
      vitamin_d_drops:
        q.("SELECT count(*) AS n FROM f WHERE (data->>'vitamin_d') = 'true'", base) |> hd(),
      breast_totals:
        q.(
          "SELECT count(*) AS sessions, COALESCE(avg(mins), 0) AS avg_min FROM b",
          base
        )
        |> hd(),
      # Cumulative "firsts", for achievements: the first day a sleep stretch
      # reached N minutes, a bottle N ml, and the day of the Nth diaper.
      sleep_firsts:
        q.(
          """
          SELECT t AS threshold, min(local_at::date) AS day
          FROM s, unnest(ARRAY[240, 360, 480]) AS t WHERE mins >= t GROUP BY t ORDER BY t
          """,
          base
        ),
      bottle_firsts:
        q.(
          """
          SELECT t AS threshold, min(local_at::date) AS day
          FROM f, unnest(ARRAY[100, 150, 200]) AS t WHERE ml >= t GROUP BY t ORDER BY t
          """,
          base
        ),
      diaper_nth: milestone_dates(q, base, @achievement_diapers),
      # The last 30 days: what "this month vs last month" compares, and the
      # shared-moment scenes (the busiest day, the quietest night, who logged).
      window:
        q.(
          """
          SELECT
            (SELECT count(*) FROM d WHERE started_at >= $3 - interval '30 days') AS diapers,
            (SELECT count(*) FROM f WHERE started_at >= $3 - interval '30 days') AS bottles,
            (SELECT avg(ml) FROM f
              WHERE ml IS NOT NULL AND started_at >= $3 - interval '30 days') AS ml_avg,
            (SELECT COALESCE(max(mins), 0) FROM s
              WHERE started_at >= $3 - interval '30 days') AS sleep_max_min,
            (SELECT COALESCE(sum(mins), 0) FROM s
              WHERE started_at >= $3 - interval '30 days') AS sleep_total_min,
            (SELECT count(*) FROM s WHERE started_at >= $3 - interval '30 days') AS sleep_n,
            (SELECT count(*) FROM e WHERE started_at >= $3 - interval '30 days') AS entries
          """,
          base
        )
        |> hd(),
      window_busiest_day:
        q.(
          """
          SELECT local_at::date AS day, count(*) AS n FROM e
          WHERE started_at >= $3 - interval '30 days'
          GROUP BY 1 ORDER BY 2 DESC, 1 DESC LIMIT 1
          """,
          base
        )
        |> List.first(),
      # The longest night-time gap with nothing logged: the night everyone slept.
      window_quiet_night:
        q.(
          """
          SELECT (prev_end AT TIME ZONE 'UTC' AT TIME ZONE $2) AS from_local,
                 (started_at AT TIME ZONE 'UTC' AT TIME ZONE $2) AS to_local,
                 extract(epoch FROM started_at - prev_end) / 60.0 AS mins
          FROM (
            SELECT started_at,
                   lag(COALESCE(ended_at, started_at)) OVER (ORDER BY started_at) AS prev_end
            FROM e WHERE started_at >= $3 - interval '31 days'
          ) x
          WHERE prev_end IS NOT NULL AND started_at >= $3 - interval '30 days'
            AND started_at - prev_end BETWEEN interval '3 hours' AND interval '14 hours'
            AND (extract(hour FROM prev_end AT TIME ZONE 'UTC' AT TIME ZONE $2) >= 18
                 OR extract(hour FROM prev_end AT TIME ZONE 'UTC' AT TIME ZONE $2) < 4)
          ORDER BY mins DESC, started_at LIMIT 1
          """,
          base
        )
        |> List.first(),
      window_via:
        q.(
          """
          SELECT logged_via AS name, count(*) AS n FROM e
          WHERE logged_via IS NOT NULL AND started_at >= $3 - interval '30 days'
          GROUP BY 1 ORDER BY 2 DESC, 1 LIMIT 3
          """,
          base
        )
    }
  end

  defp milestone_dates(_q, _base, []), do: []

  defp milestone_dates(q, base, milestones) do
    list = Enum.filter(milestones, &is_integer/1)

    q.(
      """
      SELECT n, local_at FROM (
        SELECT row_number() OVER (ORDER BY started_at, id) AS n, local_at FROM d
      ) x WHERE n = ANY($4::bigint[]) ORDER BY n
      """,
      base ++ [list]
    )
  end

  # `sql` is always a literal in this module (values go through parameters) and
  # the atom keys are our own column names, a small fixed set.
  # sobelow_skip ["SQL.Query", "DOS.StringToAtom"]
  defp query(sql, params) do
    %{columns: cols, rows: rows} = Repo.query!(sql, params)
    cols = Enum.map(cols, &String.to_atom/1)

    Enum.map(rows, fn row -> cols |> Enum.zip(Enum.map(row, &normalize/1)) |> Map.new() end)
  end

  defp normalize(%Decimal{} = d), do: Decimal.to_float(d)
  defp normalize(other), do: other
end
