defmodule Trygg.Reports.FeedSize do
  @moduledoc """
  Predicts how much the next bottle will be, now and at the time the next feed
  is expected.

  Every past feeding episode (bottles within half an hour of each other count
  as one) is described by what was known just before it:

    * `:gap` — time since the last bottle
    * `:slept` — how much of that time they slept
    * `:eaten` — how much they had over the previous day (see `eaten_before/2`)
    * `:last` — how big the last bottle was
    * `:nursed` — breastfeeding since the last bottle
    * `:night` — whether it was a night feed

  A ridge regression, weighted towards recent days, learns how those moved this
  child's bottles away from their usual one. The ridge penalty shrinks every
  effect towards zero until there are enough bottles to back it up.

  The regression also has to prove itself: a walk-forward backtest predicts the
  recent bottles from only the ones before them, and the model is used only when
  it beats the plain usual bottle (the weighted median for that part of the
  day). `:source` says which one answered:

    * `:pattern` — the regression
    * `:usual` — their usual bottle: too few bottles, or no pattern in them
    * `:age_prior` — no history yet, so the typical bottle for their age

  This describes what they are likely to take, never what they should: the
  baby's cues decide. A baby eating less than usual gets a smaller prediction,
  so it must not be read as a target. Too little intake is for
  `Trygg.Reports.Alerts` to flag.

  Pure: takes the child, entries of any type and `now`.
  """

  alias Trygg.Families.Child
  alias Trygg.Reports.Norms
  alias Trygg.Reports.Stats

  # Matches `Trygg.Reports.Feeding`: closer bottles are one feed, and a longer
  # gap means missing logs.
  @episode_gap 30 * 60
  @max_gap 12 * 3600

  @window_days 14
  @half_life_days 5

  # `:eaten` counts bottles fully up to 20 hours back, then fades to nothing at
  # 28. A hard 24-hour edge would jump by a whole bottle whenever yesterday's
  # feed was a few minutes earlier or later than today's.
  @eaten_full 20 * 3600
  @eaten_none 28 * 3600

  @min_usual 3
  @min_train 12
  @min_tests 12
  # The backtest covers at most this many of the latest bottles.
  @max_tests 40
  # Share of the usual bottle's error the regression must save to be used.
  @min_gain 0.05
  # Ridge penalty, in bottles' worth of evidence.
  @penalty 8.0
  # Nothing is extrapolated further than this many standard deviations.
  @max_z 2.0

  @factors [:gap, :slept, :eaten, :last, :nursed, :night]
  # Smaller effects than this (ml) aren't worth explaining.
  @min_reason_ml 4
  @max_reasons 2

  @doc """
  Predicts the next bottle.

  Options: `:next_at` — when the next feed is expected.

  Returns `nil` with nothing to go on, else a map with

    * `:source` and `:n` (bottles in the window)
    * `:now` — the bottle if they ate now; `nil` within half an hour of the last
      one, when any more is a top-up
    * `:next` — the bottle at `:next_at` (or now, once that has passed); `nil`
      without `:next_at`
    * `:today_ml` and `:usual_day_ml` (median of the full days; `nil` without one)

  `:now` and `:next` are `%{ml, range: {lo, hi} | nil, reasons}`. A reason is
  `%{factor, direction: :high | :low, ml}`: that factor is higher or lower than
  usual, which moves the bottle by `ml`. Only those that pull the same way as
  the prediction are listed, biggest first.
  """
  def predict(%Child{} = child, entries, %DateTime{} = now, opts \\ []) when is_list(entries) do
    now = DateTime.truncate(now, :second)
    log = build_log(child, entries, now)

    if model = model(log, now) || age_prior(child, now) do
      last = List.last(log.episodes)
      topping_up? = last != nil and DateTime.diff(now, last.last_at, :second) <= @episode_gap
      next_at = opts[:next_at] && latest(opts[:next_at], now)

      Map.merge(day_totals(child, log.episodes, now), %{
        source: model.source,
        n: length(log.bottles),
        now: if(topping_up?, do: nil, else: estimate(model, log, now, now)),
        next: next_at && estimate(model, log, next_at, now)
      })
    end
  end

  @doc """
  How the regression and the plain usual bottle did on the child's recent
  bottles, each predicted from only the ones before it: `%{n, model_ml,
  usual_ml, used?}` (mean absolute errors in ml), or `nil` with too few bottles.
  """
  def score(%Child{} = child, entries, %DateTime{} = now) when is_list(entries) do
    child |> build_log(entries, now) |> Map.fetch!(:samples) |> backtest() |> summarize_backtest()
  end

  ## The log, as samples ----------------------------------------------------

  defp build_log(child, entries, now) do
    since = DateTime.add(now, -@window_days * 86_400, :second)
    entries = Enum.filter(entries, &(DateTime.compare(&1.started_at, now) != :gt))
    episodes = entries |> Enum.filter(&bottle?/1) |> episodes()

    log = %{
      child: child,
      episodes: episodes,
      sleeps: spans(entries, :sleep, now),
      nursing: spans(entries, :breastfeeding, now)
    }

    Map.merge(log, %{bottles: bottles(log, since), samples: samples(log, since)})
  end

  defp bottle?(%{type: :feeding, data: %{"amount_ml" => ml}}) when is_number(ml), do: ml > 0
  defp bottle?(_entry), do: false

  defp episodes(bottles) do
    bottles
    |> Enum.sort_by(& &1.started_at, DateTime)
    |> Enum.reduce([], fn %{started_at: at, data: %{"amount_ml" => ml}}, acc ->
      with [current | rest] <- acc,
           true <- DateTime.diff(at, current.last_at, :second) <= @episode_gap do
        [%{current | last_at: at, ml: current.ml + ml} | rest]
      else
        _ -> [%{at: at, last_at: at, unix: DateTime.to_unix(at), ml: ml} | acc]
      end
    end)
    |> Enum.reverse()
  end

  # Unix seconds: every sample is measured against every span, and `DateTime`
  # arithmetic is slow enough to notice there.
  defp spans(entries, type, now) do
    for %{type: ^type} = entry <- entries,
        do: {DateTime.to_unix(entry.started_at), DateTime.to_unix(entry.ended_at || now)}
  end

  # Every episode in the window: all the usual bottle needs.
  defp bottles(log, since) do
    for episode <- log.episodes, DateTime.compare(episode.at, since) != :lt do
      %{at: episode.at, ml: episode.ml, x: %{night: night(log.child, episode.at)}}
    end
  end

  # One sample per episode in the window with a believable gap before it and a
  # full day of log behind it.
  defp samples(%{episodes: []}, _since), do: []

  defp samples(%{episodes: [first | _] = episodes} = log, since) do
    full_from = DateTime.add(first.at, @eaten_none, :second)

    episodes
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.filter(fn [previous, episode] ->
      DateTime.diff(episode.at, previous.at, :second) <= @max_gap and
        DateTime.compare(episode.at, since) != :lt and
        DateTime.compare(episode.at, full_from) != :lt
    end)
    |> Enum.map(fn [previous, episode] ->
      %{at: episode.at, ml: episode.ml, x: features(log, previous, episode.at)}
    end)
  end

  defp features(log, previous, at) do
    unix = DateTime.to_unix(at)
    gap = unix - previous.unix

    %{
      gap: gap,
      slept: min(overlap(log.sleeps, previous.unix, unix), gap),
      eaten: eaten_before(log.episodes, unix),
      last: previous.ml,
      nursed: min(overlap(log.nursing, previous.unix, unix), gap),
      night: night(log.child, at)
    }
  end

  defp night(child, at), do: if(Child.daytime?(child, at), do: 0, else: 1)

  defp eaten_before(episodes, unix) do
    Enum.reduce(episodes, 0.0, fn episode, total ->
      ago = unix - episode.unix

      cond do
        ago <= 0 or ago >= @eaten_none -> total
        ago <= @eaten_full -> total + episode.ml
        true -> total + episode.ml * (@eaten_none - ago) / (@eaten_none - @eaten_full)
      end
    end)
  end

  defp overlap(spans, from, to) do
    Enum.reduce(spans, 0, fn {start, finish}, total ->
      total + max(min(finish, to) - max(start, from), 0)
    end)
  end

  ## Choosing a model -------------------------------------------------------

  defp model(%{bottles: bottles}, _now) when length(bottles) < @min_usual, do: nil

  defp model(%{bottles: bottles, samples: samples}, now) do
    usual = fit_usual(bottles, now)
    results = backtest(samples)

    if match?(%{used?: true}, summarize_backtest(results)) do
      samples
      |> fit_pattern(now)
      |> Map.merge(%{source: :pattern, spread: spread(Enum.map(results, & &1.model))})
    else
      errors =
        if results,
          do: Enum.map(results, & &1.usual),
          else: Enum.map(bottles, &(&1.ml - usual_ml(usual, &1.x)))

      Map.merge(usual, %{source: :usual, spread: spread(errors)})
    end
  end

  defp age_prior(child, now) do
    today = local_date(child, now)

    case Norms.typical_feeds(Norms.corrected_age_days(child, today)) do
      %{ml_per_feed: {lo, hi}} -> %{source: :age_prior, ml: (lo + hi) / 2, range: {lo, hi}}
      _ -> nil
    end
  end

  # Signed errors (actual - predicted) of each approach on the latest samples.
  defp backtest(samples) when length(samples) < @min_train + @min_tests, do: nil

  defp backtest(samples) do
    n = length(samples)

    for i <- max(@min_train, n - @max_tests)..(n - 1) do
      {train, [test | _]} = Enum.split(samples, i)

      %{
        model: test.ml - pattern_ml(fit_pattern(train, test.at), test.x),
        usual: test.ml - usual_ml(fit_usual(train, test.at), test.x)
      }
    end
  end

  defp summarize_backtest(nil), do: nil

  defp summarize_backtest(results) do
    model = results |> Enum.map(&abs(&1.model)) |> Stats.mean()
    usual = results |> Enum.map(&abs(&1.usual)) |> Stats.mean()

    %{
      n: length(results),
      model_ml: model,
      usual_ml: usual,
      used?: model < usual * (1 - @min_gain)
    }
  end

  defp spread(errors), do: Stats.quartiles(errors)

  ## The usual bottle -------------------------------------------------------

  defp fit_usual(samples, now) do
    overall = weighted_median(samples, now)

    by_period =
      Map.new([0, 1], fn night ->
        group = Enum.filter(samples, &(&1.x.night == night))
        {night, if(length(group) >= @min_usual, do: weighted_median(group, now), else: overall)}
      end)

    %{by_period: by_period}
  end

  defp usual_ml(%{by_period: by_period}, x), do: Map.fetch!(by_period, x.night)

  defp weighted_median(samples, now),
    do: Stats.weighted_median(Enum.map(samples, & &1.ml), Enum.map(samples, &weight(&1, now)))

  defp weight(sample, now) do
    days = DateTime.diff(now, sample.at, :second) / 86_400
    :math.pow(0.5, days / @half_life_days)
  end

  ## The regression ---------------------------------------------------------

  defp fit_pattern(samples, now) do
    weights = Enum.map(samples, &weight(&1, now))
    mls = Enum.map(samples, & &1.ml)
    # One odd bottle (a spill, a typo) shouldn't bend the fit.
    lo = Stats.weighted_quantile(mls, weights, 0.05)
    hi = Stats.weighted_quantile(mls, weights, 0.95)
    ys = Enum.map(mls, &clamp(&1, lo, hi))
    mean = weighted_mean(ys, weights)

    # A factor that never varies (no nursing, only day feeds) says nothing.
    scales =
      for factor <- @factors,
          values = Enum.map(samples, & &1.x[factor]),
          center = weighted_mean(values, weights),
          sd = :math.sqrt(weighted_mean(Enum.map(values, &((&1 - center) ** 2)), weights)),
          sd > 1.0e-6,
          do: {factor, center, sd}

    # One column of standardized values per factor.
    columns =
      for {factor, center, sd} <- scales do
        Enum.map(samples, &standardize(&1.x[factor], center, sd))
      end

    total = Enum.sum(weights)
    weighted = Enum.map(columns, fn column -> Enum.zip_with(column, weights, &(&1 * &2)) end)
    ridge = @penalty / Stats.effective_n(weights)

    matrix =
      for {a, i} <- Enum.with_index(weighted) do
        for {b, j} <- Enum.with_index(columns) do
          dot(a, b) / total + if(i == j, do: ridge, else: 0.0)
        end
      end

    residuals = Enum.map(ys, &(&1 - mean))
    vector = Enum.map(weighted, &(dot(&1, residuals) / total))

    %{mean: mean, scales: scales, betas: solve(matrix, vector), limits: {lo, hi}}
  end

  defp standardize(value, center, sd), do: clamp((value - center) / sd, -@max_z, @max_z)

  defp pattern_ml(%{mean: mean, limits: {lo, hi}} = model, x) do
    shift = model |> effects(x) |> Enum.map(& &1.ml) |> Enum.sum()
    clamp(mean + shift, lo, hi)
  end

  defp effects(%{scales: scales, betas: betas}, x) do
    Enum.zip_with(scales, betas, fn {factor, center, sd}, beta ->
      z = standardize(x[factor], center, sd)
      %{factor: factor, direction: if(z >= 0, do: :high, else: :low), ml: z * beta}
    end)
  end

  # Gauss-Jordan elimination. The ridge term keeps the matrix positive definite,
  # so the pivots are never zero and need no reordering.
  defp solve(matrix, vector) do
    rows = Enum.zip_with(matrix, vector, fn row, y -> row ++ [y] end)

    rows
    |> length()
    |> then(&Range.new(0, &1 - 1, 1))
    |> Enum.reduce(rows, fn i, rows ->
      pivot_row = Enum.at(rows, i)
      pivot = Enum.at(pivot_row, i)
      pivot_row = Enum.map(pivot_row, &(&1 / pivot))

      rows
      |> Enum.with_index()
      |> Enum.map(fn
        {_row, ^i} ->
          pivot_row

        {row, _} ->
          factor = Enum.at(row, i)
          Enum.zip_with(row, pivot_row, fn a, b -> a - factor * b end)
      end)
    end)
    |> Enum.map(&List.last/1)
  end

  ## Estimates --------------------------------------------------------------

  defp estimate(%{source: :age_prior} = model, _log, _at, _now),
    do: %{ml: model.ml, range: model.range, reasons: []}

  defp estimate(model, log, at, now) do
    x = expected_features(log, at, now)

    {ml, reasons} =
      case model.source do
        :pattern -> {pattern_ml(model, x), reasons(model, x)}
        :usual -> {usual_ml(model, x), []}
      end

    %{ml: ml, range: range(ml, model.spread), reasons: reasons}
  end

  # For a feed still to come, assume they sleep their usual share of the wait.
  defp expected_features(log, at, now) do
    x = features(log, List.last(log.episodes), at)
    ahead = DateTime.diff(at, now, :second)
    group = Enum.filter(log.samples, &(&1.x.night == x.night))
    gaps = group |> Enum.map(& &1.x.gap) |> Enum.sum()

    if ahead > 0 and gaps > 0 do
      share = (group |> Enum.map(& &1.x.slept) |> Enum.sum()) / gaps
      %{x | slept: min(x.slept + ahead * share, x.gap)}
    else
      x
    end
  end

  defp range(_ml, nil), do: nil
  defp range(ml, {lo, hi}), do: {max(ml + min(lo, 0), 0), ml + max(hi, 0)}

  defp reasons(model, x) do
    effects = effects(model, x)
    shift = effects |> Enum.map(& &1.ml) |> Enum.sum()

    effects
    |> Enum.filter(&(abs(&1.ml) >= @min_reason_ml and &1.ml * shift > 0))
    |> Enum.sort_by(&(-abs(&1.ml)))
    |> Enum.take(@max_reasons)
  end

  defp day_totals(child, episodes, now) do
    today = local_date(child, now)
    by_date = Enum.group_by(episodes, &local_date(child, &1.at), & &1.ml)
    # The first day in the log is usually only part of one.
    first = by_date |> Map.keys() |> Enum.min(Date, fn -> today end)

    full_days =
      for {date, mls} <- by_date,
          Date.after?(date, first),
          Date.before?(date, today),
          Date.diff(today, date) <= @window_days,
          do: Enum.sum(mls)

    %{
      today_ml: by_date |> Map.get(today, []) |> Enum.sum(),
      usual_day_ml: Stats.median(full_days)
    }
  end

  ## Helpers ----------------------------------------------------------------

  defp weighted_mean(values, weights), do: dot(values, weights) / Enum.sum(weights)

  defp dot(a, b), do: a |> Enum.zip_with(b, &(&1 * &2)) |> Enum.sum()

  defp clamp(value, lo, hi), do: value |> max(lo) |> min(hi)

  defp latest(a, b), do: if(DateTime.compare(a, b) == :lt, do: b, else: a)

  defp local_date(%Child{timezone: tz}, %DateTime{} = dt),
    do: dt |> DateTime.shift_zone!(tz) |> DateTime.to_date()
end
