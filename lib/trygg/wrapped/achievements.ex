defmodule Trygg.Wrapped.Achievements do
  @moduledoc """
  Unlockable "firsts" detected from the log: the first 6-hour sleep, the first
  150 ml bottle, the 1,000th diaper, the first time they weigh 5 kg.

  They carry over between months through the report `state`: every recap
  stores the achievements it knows about (id => the day it was earned), and the
  next one only celebrates what is new. A recap's trophy scene plays the
  newest few; the list is capped so a first recap that finds a dozen at once
  shows the most impressive.

  Caregiver-neutral by construction: every achievement is about the baby.
  """
  import Trygg.Wrapped.Format

  # {id, emoji, title}, most impressive first (the order is the display priority).
  @defs [
    {"weight_tripled", "🚀", "Tripled birth weight"},
    {"weight_doubled", "✌️", "Doubled birth weight"},
    {"diapers_3000", "🧷", "3,000th diaper"},
    {"diapers_2000", "🧷", "2,000th diaper"},
    {"diapers_1000", "🏆", "1,000th diaper"},
    {"sleep_8h", "🛌", "First 8-hour night"},
    {"sleep_6h", "🌙", "First 6-hour sleep"},
    {"no_mixed_week", "🎉", "First full week with no mixed diapers"},
    {"bottle_200", "🍼", "First 200 ml bottle"},
    {"weight_10", "⚖️", "Hit 10 kg"},
    {"weight_9", "⚖️", "Hit 9 kg"},
    {"weight_8", "⚖️", "Hit 8 kg"},
    {"weight_7", "⚖️", "Hit 7 kg"},
    {"weight_6", "⚖️", "Hit 6 kg"},
    {"weight_5", "⚖️", "Hit 5 kg"},
    {"weight_4", "⚖️", "Hit 4 kg"},
    {"diapers_500", "🧷", "500th diaper"},
    {"bottle_150", "🥛", "First 150 ml bottle"},
    {"sleep_4h", "😴", "First 4-hour sleep"},
    {"diapers_250", "🧷", "250th diaper"},
    {"bottle_100", "🍼", "First 100 ml bottle"},
    {"diapers_100", "💯", "100th diaper"}
  ]

  @shown 4

  @doc """
  Every achievement earned as of the stats, as `%{id => "YYYY-MM-DD"}`.
  `ctx` is the builder's context (`:today`, `:weight`).
  """
  @spec detect(map(), map()) :: %{String.t() => String.t()}
  def detect(stats, ctx) do
    [
      for(
        %{threshold: t, day: day} <- stats.sleep_firsts,
        do: {"sleep_#{div(trunc(t), 60)}h", day}
      ),
      for(%{threshold: t, day: day} <- stats.bottle_firsts, do: {"bottle_#{trunc(t)}", day}),
      for(
        %{n: n, local_at: at} <- stats.diaper_nth,
        do: {"diapers_#{trunc(n)}", NaiveDateTime.to_date(at)}
      ),
      weight(stats, ctx),
      no_mixed_week(stats, ctx)
    ]
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
    |> Map.new(fn {id, day} -> {id, Date.to_iso8601(day)} end)
  end

  defp weight(%{growth: rows}, %{weight: %{startLabel: "Birth", startValue: start}})
       when rows != [] do
    kg = Enum.map(rows, &{&1.day, &1.weight_g / 1000})
    first_over = fn limit -> Enum.find_value(kg, fn {day, w} -> if w >= limit, do: day end) end

    for(k <- 4..10, day = first_over.(k), do: {"weight_#{k}", day}) ++
      [
        (d = first_over.(start * 2)) && {"weight_doubled", d},
        (d = first_over.(start * 3)) && {"weight_tripled", d}
      ]
  end

  defp weight(_stats, _ctx), do: []

  # The first full week without a mixed diaper, once there had been some.
  defp no_mixed_week(%{diaper_by_week: weeks}, %{today: today}) do
    full = Enum.filter(weeks, &(not Date.after?(Date.add(&1.week, 7), today) and &1.n >= 10))

    full
    |> Enum.with_index()
    |> Enum.find(fn {w, i} ->
      w.mixed == 0 and Enum.any?(Enum.take(full, i), &(&1.mixed > 0))
    end)
    |> case do
      nil -> nil
      {w, _} -> {"no_mixed_week", Date.add(w.week, 6)}
    end
  end

  @doc """
  The achievements to show this month: earned but not in `prev` (the previous
  report's `achievements`, or `nil`), best first, capped. Returns
  `%{items: [...], more: n, total: n}` or `nil` when nothing is new.
  """
  @spec scene(%{String.t() => String.t()}, map() | nil) :: map() | nil
  def scene(detected, prev) do
    fresh = Map.drop(detected, Map.keys(prev || %{}))

    items =
      for {id, emoji, title} <- @defs, day = fresh[id] do
        %{id: id, emoji: emoji, title: title, date: fmt_day(Date.from_iso8601!(day))}
      end

    if items != [] do
      %{
        items: Enum.take(items, @shown),
        more: max(length(items) - @shown, 0),
        total: map_size(detected)
      }
    end
  end

  @doc "What to store in the report state: everything ever earned."
  def merge(detected, prev), do: Map.merge(detected, prev || %{})
end
