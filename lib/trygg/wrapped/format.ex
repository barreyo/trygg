defmodule Trygg.Wrapped.Format do
  @moduledoc """
  Number and date formatting shared by the wrapped builders: half-up rounding
  done on integers (so float noise never shows), thousands separators and the
  short month names the video uses.
  """

  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sept Oct Nov Dec)
  @weekdays ~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday)

  @doc "Half-up rounding to an integer."
  def round_half_up(x), do: trunc(Float.round(x * 1.0, 6) + 0.5)

  @doc "`x` as a decimal string with `decimals` places, rounded half-up (\"5.92\", \"6.1\")."
  def fmt(x, decimals) do
    scale = Integer.pow(10, decimals)
    scaled = round_half_up(x * scale)
    whole = div(scaled, scale)

    if decimals == 0 do
      Integer.to_string(whole)
    else
      frac = scaled |> rem(scale) |> Integer.to_string() |> String.pad_leading(decimals, "0")
      "#{whole}.#{frac}"
    end
  end

  @doc "`x` rounded half-up to `decimals` places, as a float."
  def round_to(x, decimals) do
    scale = Integer.pow(10, decimals)
    round_half_up(x * scale) / scale
  end

  def round50(x), do: round(x / 50) * 50

  @doc "1234567 -> \"1,234,567\"."
  def commas(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  def plural(1), do: ""
  def plural(_), do: "s"

  @doc "\"Dec 14\" (September is \"Sept\", the way people write it)."
  def fmt_day(%Date{} = d), do: "#{Enum.at(@months, d.month - 1)} #{d.day}"

  @doc "\"Wed, Nov 3\"."
  def fmt_weekday_day(%Date{} = d),
    do: "#{String.slice(weekday(d), 0, 3)}, #{fmt_day(d)}"

  @doc "\"Wednesday\" for a date."
  def weekday(%Date{} = d), do: Enum.at(@weekdays, Date.day_of_week(d) - 1)

  def weekday_name(dow) when dow in 1..7, do: Enum.at(@weekdays, dow - 1)

  def month_name(m), do: Enum.at(@months, m - 1)

  @doc "0 -> \"12 AM\", 19 -> \"7 PM\"."
  def hour12(h),
    do: "#{if(rem(h, 12) == 0, do: 12, else: rem(h, 12))} #{if h < 12, do: "AM", else: "PM"}"

  @doc "345.0 minutes -> \"5h 45m\"."
  def duration(mins) do
    total = round_half_up(mins)
    h = div(total, 60)
    m = rem(total, 60)

    cond do
      h == 0 -> "#{m}m"
      m == 0 -> "#{h}h"
      true -> "#{h}h #{m}m"
    end
  end
end
