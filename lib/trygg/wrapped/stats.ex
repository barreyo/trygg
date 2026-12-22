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
        |> hd()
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
