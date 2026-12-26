defmodule Trygg.Wrapped.Season do
  @moduledoc """
  The season a recap lands in, for months that have no holiday: snow in
  winter, cherry blossoms in spring, sunshine in summer, leaves in autumn.

  Hemisphere-aware by the child's time zone (December is summer in Sydney).
  The player owns the palette and the falling decorations, keyed by `id`.
  """

  @southern ~w(Australia/ Pacific/Auckland Pacific/Fiji Pacific/Chatham America/Sao_Paulo
               America/Argentina/ America/Santiago America/Montevideo America/Lima
               America/Asuncion Africa/Johannesburg Africa/Maputo Africa/Harare
               Africa/Windhoek Africa/Lusaka Antarctica/)

  # Northern-hemisphere season by calendar month.
  @by_month %{
    12 => "winter",
    1 => "winter",
    2 => "winter",
    3 => "spring",
    4 => "spring",
    5 => "spring",
    6 => "summer",
    7 => "summer",
    8 => "summer",
    9 => "autumn",
    10 => "autumn",
    11 => "autumn"
  }

  @emojis %{
    "winter" => ~w(❄️ ❄️ ❄️ ⛄),
    "spring" => ~w(🌸 🌷 🐝 🌸),
    "summer" => ~w(☀️ 🌻 🍦 🫧),
    "autumn" => ~w(🍂 🍁 🍄 🍂)
  }

  @opposite %{
    "winter" => "summer",
    "summer" => "winter",
    "spring" => "autumn",
    "autumn" => "spring"
  }

  @doc "`%{\"id\" => \"winter\", \"emojis\" => [...]}` for the date and time zone."
  @spec for_date(Date.t(), String.t()) :: %{String.t() => term()}
  def for_date(%Date{month: month}, timezone) do
    north = Map.fetch!(@by_month, month)
    id = if southern?(timezone), do: Map.fetch!(@opposite, north), else: north
    %{"id" => id, "emojis" => Map.fetch!(@emojis, id)}
  end

  defp southern?(timezone), do: String.starts_with?(timezone, @southern)
end
