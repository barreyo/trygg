# Read-only stats for one child: diapers, weight/height and feeding. Prints one
# JSON document. Everything runs in a READ ONLY transaction.
#
# stats.sh substitutes __CHILD_NAME__ and __MILESTONES__ before running this in
# the production release. To run it by hand against a local DB, replace both
# placeholders (or set CHILD_NAME) and use `mix run scripts/wrapped/stats.exs`.

name = System.get_env("CHILD_NAME") || "__CHILD_NAME__"
milestones = Enum.join([__MILESTONES__], ", ")

q = fn sql, params ->
  %{columns: cols, rows: rows} = Trygg.Repo.query!(sql, params)
  Enum.map(rows, fn row -> cols |> Enum.zip(row) |> Map.new() end)
end

{:ok, result} =
  Trygg.Repo.transaction(fn ->
    Trygg.Repo.query!("SET TRANSACTION READ ONLY")

    [child | _] =
      q.("SELECT id, name, birth_date, timezone FROM children WHERE name ILIKE $1 ORDER BY id", [name])

    id = child["id"]
    tz = child["timezone"]

    # Every entry of the child with local time and who logged it.
    base = """
    WITH e AS (
      SELECT e.id, e.type, e.data, e.started_at, e.ended_at,
             (e.started_at AT TIME ZONE 'UTC' AT TIME ZONE $2) AS local_at,
             COALESCE(NULLIF(u.first_name, ''), u.email, e.logged_via, 'unknown') AS who,
             e.logged_via
      FROM log_entries e
      LEFT JOIN users u ON u.id = e.logged_by_id
      WHERE e.child_id = $1
    ),
    d AS (SELECT *, data->>'kind' AS kind FROM e WHERE type = 'diaper'),
    f AS (SELECT *, (data->>'amount_ml')::float AS ml, data->>'bottle_contents' AS contents FROM e WHERE type = 'feeding'),
    b AS (SELECT *, extract(epoch FROM ended_at - started_at) / 60.0 AS mins, data->>'pattern' AS pattern FROM e WHERE type = 'breastfeeding' AND ended_at IS NOT NULL)
    """

    run = fn sql -> q.(base <> sql, [id, tz]) end

    %{
      child: child,
      now_local: hd(q.("SELECT (now() AT TIME ZONE $1) AS t", [tz]))["t"],
      entry_counts: run.("SELECT type, count(*) AS n, min(local_at) AS first_at, max(local_at) AS last_at FROM e GROUP BY 1 ORDER BY 1"),

      # ---------------------------------------------------------- diapers
      diaper_totals: run.("SELECT count(*) AS total, min(local_at) AS first_at, max(local_at) AS last_at, count(DISTINCT local_at::date) AS days_with_diapers, count(*) FILTER (WHERE logged_via IS NOT NULL) AS via_integration FROM d"),
      diaper_by_kind: run.("SELECT kind, count(*) AS n FROM d GROUP BY 1 ORDER BY 2 DESC"),
      diaper_by_week: run.("SELECT date_trunc('week', local_at)::date AS week, count(*) AS n, count(*) FILTER (WHERE kind='pee') AS pee, count(*) FILTER (WHERE kind='poo') AS poo, count(*) FILTER (WHERE kind='mixed') AS mixed FROM d GROUP BY 1 ORDER BY 1"),
      diaper_by_hour: run.("SELECT extract(hour FROM local_at)::int AS hour, count(*) AS n FROM d GROUP BY 1 ORDER BY 1"),
      diaper_milestones: run.("SELECT n, local_at, kind FROM (SELECT row_number() OVER (ORDER BY started_at, id) AS n, local_at, kind FROM d) x WHERE n IN (#{milestones}) ORDER BY n"),
      diaper_by_day: run.("SELECT local_at::date AS day, count(*) AS n FROM d GROUP BY 1 ORDER BY 1"),
      diaper_busiest_days: run.("SELECT local_at::date AS day, count(*) AS n FROM d GROUP BY 1 ORDER BY 2 DESC, 1 LIMIT 5"),
      diaper_days_poo_streak: run.("SELECT local_at::date AS day, count(*) FILTER (WHERE kind IN ('poo','mixed')) AS poos FROM d GROUP BY 1 ORDER BY 1"),
      diaper_longest_gaps: run.("SELECT prev_at AS from_at, local_at AS to_at, round(extract(epoch FROM local_at - prev_at)/3600.0, 1) AS hours FROM (SELECT local_at, lag(local_at) OVER (ORDER BY local_at) AS prev_at FROM d) x WHERE prev_at IS NOT NULL ORDER BY 3 DESC LIMIT 3"),

      # ----------------------------------------------------------- growth
      growth: q.("SELECT (measured_at AT TIME ZONE 'UTC' AT TIME ZONE $2)::date AS day, weight_g, height_cm, note FROM growth_measurements WHERE child_id = $1 ORDER BY measured_at", [id, tz]),

      # ---------------------------------------------------------- feeding
      bottle_totals: run.("SELECT count(*) AS feeds, round(sum(ml)::numeric, 0) AS total_ml, round(avg(ml)::numeric, 1) AS avg_ml, max(ml) AS max_ml, min(local_at) AS first_at, count(DISTINCT local_at::date) AS days FROM f"),
      bottle_by_contents: run.("SELECT COALESCE(contents, 'unspecified') AS contents, count(*) AS n, round(sum(ml)::numeric, 0) AS ml FROM f GROUP BY 1 ORDER BY 2 DESC"),
      bottle_by_week: run.("SELECT date_trunc('week', local_at)::date AS week, count(*) AS feeds, round(sum(ml)::numeric, 0) AS ml, round(avg(ml)::numeric, 1) AS avg_ml FROM f GROUP BY 1 ORDER BY 1"),
      bottle_by_hour: run.("SELECT extract(hour FROM local_at)::int AS hour, count(*) AS n FROM f GROUP BY 1 ORDER BY 1"),
      bottle_biggest_day: run.("SELECT local_at::date AS day, count(*) AS feeds, round(sum(ml)::numeric, 0) AS ml FROM f GROUP BY 1 ORDER BY 3 DESC LIMIT 3"),
      vitamin_d_drops: run.("SELECT count(*) AS n FROM f WHERE (data->>'vitamin_d') = 'true'"),
      breast_totals: run.("SELECT count(*) AS sessions, round(sum(mins)::numeric, 0) AS total_min, round(avg(mins)::numeric, 1) AS avg_min, round(max(mins)::numeric, 0) AS max_min, min(local_at) AS first_at, count(DISTINCT local_at::date) AS days FROM b"),
      breast_by_week: run.("SELECT date_trunc('week', local_at)::date AS week, count(*) AS sessions, round(sum(mins)::numeric, 0) AS minutes, round(avg(mins)::numeric, 1) AS avg_min FROM b GROUP BY 1 ORDER BY 1"),
      breast_by_pattern: run.("SELECT COALESCE(pattern, 'unspecified') AS pattern, count(*) AS n FROM b GROUP BY 1 ORDER BY 2 DESC"),
      feeds_per_day_recent: run.("SELECT local_at::date AS day, count(*) FILTER (WHERE type='feeding') AS bottles, count(*) FILTER (WHERE type='breastfeeding') AS breast FROM e WHERE type IN ('feeding','breastfeeding') AND local_at >= (now() AT TIME ZONE $2) - interval '14 days' GROUP BY 1 ORDER BY 1")
    }
  end)

IO.puts(Jason.encode!(result, pretty: true))
