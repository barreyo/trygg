defmodule Trygg.Wrapped.Holiday do
  @moduledoc """
  Holiday flair for a recap: when the day a recap lands on is near a holiday,
  the player dresses up (colors, falling snow or leaves, a greeting).

  Pure functions of the date and the child's time zone. Regional holidays only
  apply where they are celebrated: Thanksgiving and the 4th of July in US
  zones, Midsummer in the Nordics and Baltics. The rest are universal.

  Returns the part the *data* needs (name, greeting, emoji); the colors and
  animations belong to the player and are keyed by `id`.
  """

  # {id, name, greeting, emojis, days-before, days-after, regions}
  @holidays [
    {"newyear", "New Year", "Happy New Year", ~w(🎆 🥂 ✨ 🎉 🕛), 4, 3, :world},
    {"valentines", "Valentine's Day", "Happy Valentine's Day", ~w(💘 💕 🌹 💌 🧸), 3, 1, :world},
    {"easter", "Easter", "Happy Easter", ~w(🐣 🐰 🥚 🌷 🐥), 3, 2, :world},
    {"midsummer", "Midsummer", "Happy Midsummer", ~w(🌼 🌸 🍓 💐 ☀️), 3, 2, :nordic},
    {"july4", "the 4th of July", "Happy 4th of July", ~w(🎆 🇺🇸 🧨 🎇 ⭐), 3, 2, :us},
    {"halloween", "Halloween", "Happy Halloween", ~w(🎃 👻 🦇 🕷️ 🍬), 6, 1, :world},
    {"thanksgiving", "Thanksgiving", "Happy Thanksgiving", ~w(🦃 🍂 🥧 🌽 🍁), 3, 2, :us},
    {"christmas", "Christmas", "Merry Christmas", ~w(🎄 🎅 ❄️ 🎁 ⭐), 9, 2, :world}
  ]

  @nordic ~w(Europe/Stockholm Europe/Oslo Europe/Copenhagen Europe/Helsinki Europe/Tallinn
             Europe/Riga Europe/Vilnius Atlantic/Reykjavik)

  @doc """
  The holiday `date` falls in or near, or `nil`. When two overlap, the nearer
  one wins.
  """
  @spec near(Date.t(), String.t()) :: %{String.t() => term()} | nil
  def near(%Date{} = date, timezone) do
    for {id, name, greeting, emojis, before, after_, region} <- @holidays,
        applies?(region, timezone),
        year <- (date.year - 1)..(date.year + 1),
        day = date_of(id, year),
        delta = Date.diff(date, day),
        delta >= -before and delta <= after_ do
      {abs(delta), %{"id" => id, "name" => name, "greeting" => greeting, "emojis" => emojis}}
    end
    |> Enum.min_by(&elem(&1, 0), &<=/2, fn -> nil end)
    |> case do
      nil -> nil
      {_, holiday} -> holiday
    end
  end

  @doc "The date of holiday `id` in `year`."
  def date_of("newyear", year), do: Date.new!(year, 1, 1)
  def date_of("valentines", year), do: Date.new!(year, 2, 14)
  def date_of("easter", year), do: easter(year)
  def date_of("midsummer", year), do: nth_weekday(year, 6, 6, 20)
  def date_of("july4", year), do: Date.new!(year, 7, 4)
  def date_of("halloween", year), do: Date.new!(year, 10, 31)
  def date_of("thanksgiving", year), do: nth_weekday(year, 11, 4, 22)
  def date_of("christmas", year), do: Date.new!(year, 12, 25)

  defp applies?(:world, _tz), do: true
  defp applies?(:nordic, tz), do: tz in @nordic
  defp applies?(:us, tz), do: us_zone?(tz)

  defp us_zone?(tz) do
    String.starts_with?(tz, ["America/New_York", "America/Chicago", "America/Denver"]) or
      String.starts_with?(tz, ["America/Los_Angeles", "America/Phoenix", "America/Anchorage"]) or
      String.starts_with?(tz, ["America/Detroit", "America/Boise", "America/Indiana"]) or
      String.starts_with?(tz, ["America/Kentucky", "America/Juneau", "Pacific/Honolulu", "US/"])
  end

  # The first `dow` (1 = Monday .. 7 = Sunday) on or after `year-month-start_day`.
  defp nth_weekday(year, month, dow, start_day) do
    first = Date.new!(year, month, start_day)
    Date.add(first, Integer.mod(dow - Date.day_of_week(first), 7))
  end

  # Anonymous Gregorian algorithm (Meeus/Jones/Butcher).
  defp easter(y) do
    a = rem(y, 19)
    b = div(y, 100)
    c = rem(y, 100)
    d = div(b, 4)
    e = rem(b, 4)
    f = div(b + 8, 25)
    g = div(b - f + 1, 3)
    h = rem(19 * a + b - d - g + 15, 30)
    i = div(c, 4)
    k = rem(c, 4)
    l = rem(32 + 2 * e + 2 * i - h - k, 7)
    m = div(a + 11 * h + 22 * l, 451)
    month = div(h + l - 7 * m + 114, 31)
    day = rem(h + l - 7 * m + 114, 31) + 1
    Date.new!(y, month, day)
  end
end
