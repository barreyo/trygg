defmodule Trygg.Wrapped.YearInReview do
  @moduledoc """
  The birthday edition: on a child's first (and second) birthday the monthly
  recap becomes a year in review.

  It is built from two things the normal recap does not use: the whole year of
  stats, and the *history*, the snapshot every earlier month's report left
  behind. That memory is what powers the scenes that only a year can have:

    * `yearMonths`: diapers month by month, with the weight line over it
    * `yearProjection`: how the first-year diaper guess evolved month to month
      and how close it landed
    * `yearChapters`: twelve quick chapter cards, one per month
    * `yearNumbers`, `yearGrowth`, `yearIntro` and `yearOutro`: the big-number
      montage, "she tripled her birth weight", and the party.

  Pure functions over `Trygg.Wrapped.Stats` and the stored `state` maps
  (string keys, as read back from the database).
  """
  import Trygg.Wrapped.Format

  # Playlist for the edition; scenes without data are skipped. The monthly
  # spotlights (tower, milk, sleep, clock, awards, age) are reused, with the
  # year's bigger numbers.
  @order ~w(yearIntro yearNumbers diaperTower yearMonths yearProjection weightChart yearGrowth
            feedChart milkBath sleepStretch clock24 awards ageUnits yearChapters yearOutro)

  @chapters [
    "The Arrival",
    "Getting the Hang of It",
    "The Plot Thickens",
    "Finding a Rhythm",
    "Bigger and Bolder",
    "Halfway Hero",
    "Into the Swing",
    "Busy Season",
    "Big Moves",
    "Double Digits",
    "Almost Famous",
    "The Big One"
  ]

  @words ~w(ZERO ONE TWO THREE FOUR)

  @doc "Whether month `m` is a birthday (12, 24, ...)."
  def birthday?(m), do: m > 0 and rem(m, 12) == 0

  @doc "\"1 year\", \"2 years\"."
  def age_title(m), do: "#{div(m, 12)} year#{plural(div(m, 12))}"

  @doc "The eyebrow line for the intro."
  def eyebrow(m, today),
    do:
      "#{ordinal_word(div(m, 12))} BIRTHDAY · " <>
        "#{String.upcase(month_name(today.month))} #{today.day}, #{today.year}"

  defp ordinal_word(1), do: "FIRST"
  defp ordinal_word(2), do: "SECOND"
  defp ordinal_word(n), do: "#{n}TH"

  @doc "Scene ids in the order they play, restricted to those with data."
  def order(available), do: Enum.filter(@order, &MapSet.member?(available, &1))

  @doc """
  Builds the year-only scenes. `history` is every earlier report's `state`;
  `ctx` has what the builder already computed (`:diapers`, `:weight`,
  `:feeding`, `:today`).
  """
  @spec scenes(map(), map(), [map()], non_neg_integer()) :: %{String.t() => map()}
  def scenes(stats, ctx, history, m) do
    points = points(history, ctx, m)

    %{
      "yearIntro" => %{
        years: div(m, 12),
        word: Enum.at(@words, div(m, 12)) || to_string(div(m, 12))
      },
      "yearOutro" => %{years: div(m, 12)},
      "yearNumbers" => numbers(stats, ctx),
      "yearMonths" => months(points, stats, ctx, m),
      "yearProjection" => projection(history, ctx, m),
      "yearGrowth" => growth(stats, ctx),
      "yearChapters" => chapters(points, m)
    }
    |> Enum.reject(fn {_id, data} -> is_nil(data) end)
    |> Map.new()
  end

  # Earlier months' snapshots plus this month's, by month of age.
  defp points(history, ctx, m) do
    now = %{
      "months" => m,
      "total" => ctx.diapers.total,
      "weight_kg" => ctx.weight && ctx.weight.nowValue
    }

    (history ++ [now]) |> Enum.uniq_by(& &1["months"]) |> Enum.sort_by(& &1["months"])
  end

  # ----------------------------------------------------------------- numbers
  defp numbers(stats, ctx) do
    d = ctx.diapers
    f = ctx.feeding
    w = ctx.weight
    sleep = stats.sleep_totals

    items =
      [
        d.total > 0 && ["🧷", commas(d.total), "diapers"],
        f && ["🍼", commas(f.bottles), "bottles"],
        f && ["🥛", f.liters, "liters of milk"],
        sleep.sessions >= 30 &&
          ["😴", commas(round_half_up(sleep.total_min / 60)), "hours of sleep logged"],
        w && ["📈", String.replace(w.gain, ~r/ \(.*\)/, ""), "gained since day one"],
        stats.entry_total.n >= 100 && ["✍️", commas(stats.entry_total.n), "moments logged"]
      ]
      |> Enum.filter(& &1)

    if length(items) >= 3, do: %{items: Enum.take(items, 6)}
  end

  # ------------------------------------------------------------------ months
  defp months(points, stats, ctx, m) do
    by = Map.new(points, &{&1["months"], &1})
    range = max(1, m - 11)..m
    weights = weight_points(stats)

    cols =
      for k <- range do
        cur = by[k]
        prev = if k == 1, do: %{"total" => 0}, else: by[k - 1]

        %{
          m: k,
          diapers: if(cur && prev, do: cur["total"] - prev["total"]),
          # Weight at that month's birthday, read off the weigh-ins around it:
          # no value where there are no weigh-ins to read it from.
          kg: weight_on(weights, Date.shift(ctx.birth, month: k))
        }
      end

    known = Enum.filter(cols, & &1.diapers)

    if length(known) >= 5 do
      busiest = Enum.max_by(known, & &1.diapers)
      %{columns: cols, busiestMonth: busiest.m, busiestCount: busiest.diapers}
    end
  end

  defp weight_points(%{growth: rows}), do: Enum.map(rows, &{&1.day, &1.weight_g / 1000})

  # Linear between the two weigh-ins around `date`; nil outside the range.
  defp weight_on([], _date), do: nil

  defp weight_on(points, date) do
    {first_day, _} = hd(points)
    {last_day, last_kg} = List.last(points)

    cond do
      Date.before?(date, first_day) or Date.after?(date, last_day) ->
        nil

      Date.compare(date, last_day) == :eq ->
        last_kg

      true ->
        points
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.find_value(fn [{d1, k1}, {d2, k2}] ->
          if not Date.before?(date, d1) and not Date.after?(date, d2) do
            span = max(Date.diff(d2, d1), 1)
            k1 + (k2 - k1) * Date.diff(date, d1) / span
          end
        end)
    end
  end

  # -------------------------------------------------------------- projection
  # How the "diapers in the first year" guess moved as the months went by.
  defp projection(history, ctx, 12) do
    pts =
      history
      |> Enum.filter(&(is_number(&1["year_total"]) and &1["year_total"] > 0))
      |> Enum.map(&[&1["months"], &1["year_total"]])
      |> Enum.sort()

    if length(pts) >= 4 do
      [first_m, first] = hd(pts)
      actual = ctx.diapers.total

      %{
        points: pts,
        firstMonth: first_m,
        first: first,
        actual: actual,
        offPct: round_half_up(abs(first - actual) / actual * 100)
      }
    end
  end

  defp projection(_, _, _), do: nil

  # ------------------------------------------------------------------ growth
  defp growth(%{growth: [_, _, _ | _] = rows}, %{weight: %{nowValue: now, startValue: start}}) do
    times = now / start

    if times >= 1.8 do
      cross = fn factor ->
        case Enum.find(rows, &(&1.weight_g / 1000 >= start * factor)) do
          nil -> nil
          row -> fmt_day(row.day)
        end
      end

      %{
        startKg: fmt(start, 2),
        nowKg: fmt(now, 2),
        timesValue: times,
        times: fmt(times, 1),
        doubled: cross.(2),
        tripled: cross.(3)
      }
    end
  end

  defp growth(_, _), do: nil

  # --------------------------------------------------------------- chapters
  defp chapters(points, m) do
    by = Map.new(points, &{&1["months"], &1})
    range = max(1, m - 11)..m

    cards =
      for {k, i} <- Enum.with_index(range),
          cur = by[k],
          prev = if(k == 1, do: %{"total" => 0}, else: by[k - 1]),
          prev != nil do
        lines =
          [
            "+#{commas(cur["total"] - prev["total"])} diapers",
            cur["weight_kg"] && "#{fmt(cur["weight_kg"], 2)} kg"
          ]
          |> Enum.filter(& &1)

        %{m: k, title: Enum.at(@chapters, rem(i, 12)), lines: lines}
      end

    if length(cards) >= 4, do: %{cards: cards}
  end
end
