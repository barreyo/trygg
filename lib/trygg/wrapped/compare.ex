defmodule Trygg.Wrapped.Compare do
  @moduledoc """
  "This month vs last month": the last 30 days against the 30 days before.

  Each recap stores its own 30-day `window` (counts and averages) in the report
  state; the next one lines the two up. No window in the previous state (the
  first recap, or one from before this existed) means no comparison scene.
  """
  import Trygg.Wrapped.Format

  # The state to store: just the numbers the comparison needs.
  @spec snapshot(map()) :: map()
  def snapshot(window) do
    %{
      "diapers" => window.diapers,
      "bottles" => window.bottles,
      "ml_avg" => window.ml_avg && round_to(window.ml_avg, 1),
      "sleep_max_min" => window.sleep_max_min,
      "sleep_total_min" => window.sleep_total_min,
      "sleep_n" => window.sleep_n
    }
  end

  @doc """
  The comparison scene, or `nil` when there is nothing to compare. `now` is the
  current window (from `Stats`), `prev` the previous report's stored one.
  """
  @spec scene(map(), map() | nil) :: map() | nil
  def scene(_now, nil), do: nil

  def scene(now, prev) do
    rows =
      [
        row("Diapers a day", prev["diapers"] / 30, now.diapers / 30, 1, ""),
        row("Bottles a day", prev["bottles"] / 30, now.bottles / 30, 1, ""),
        ml_row(prev, now),
        sleep_row(prev, now)
      ]
      |> Enum.reject(&is_nil/1)

    if length(rows) >= 2 do
      %{rows: rows, headline: headline(rows)}
    end
  end

  defp ml_row(%{"ml_avg" => last}, %{ml_avg: cur})
       when is_number(last) and not is_nil(cur) and last > 0,
       do: row("Average bottle", last, cur, 0, " ml")

  defp ml_row(_, _), do: nil

  defp sleep_row(%{"sleep_max_min" => last}, %{sleep_max_min: cur}) when last > 0 and cur > 0,
    do: row("Longest sleep", last / 60, cur / 60, 1, " h")

  defp sleep_row(_, _), do: nil

  defp row(label, last, cur, decimals, unit) when last > 0 do
    pct = round_half_up(abs(cur - last) / last * 100)

    %{
      label: label,
      last: fmt(last, decimals) <> unit,
      now: fmt(cur, decimals) <> unit,
      lastValue: last,
      nowValue: cur,
      pct: pct,
      dir:
        cond do
          pct == 0 -> "same"
          cur > last -> "up"
          true -> "down"
        end
    }
  end

  defp row(_label, _last, _cur, _decimals, _unit), do: nil

  # The loudest mover, in a sentence.
  defp headline(rows) do
    top = Enum.max_by(rows, & &1.pct)

    case {top.dir, top.pct} do
      {"same", _} -> "Steady as she goes"
      {"up", p} -> "#{top.label}: up #{p}%"
      {"down", p} -> "#{top.label}: down #{p}%"
    end
  end
end
