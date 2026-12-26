defmodule Trygg.Wrapped.Voice do
  @moduledoc """
  The narrator of a recap: a voice that stays the same within a month and
  rotates between months, so the captions change tone (plain, sports
  commentator, nature documentary, movie trailer) without changing the facts.

  Also the month's sign-off, which gets its own line at milestones like six
  months. Everything is a plain string by the time it reaches the player.
  """

  @voices ~w(plain sports nature trailer)

  # caption key => lines, by voice. `%{name}` is the child's name.
  @captions %{
    "plain" => %{},
    "sports" => %{
      "diapers" => "LIVE: THE DIAPER COUNT",
      "weight" => "THE SCALE REPORT",
      "feeding" => "FUELING UP",
      "awards" => "And the MVP goes to…",
      "age" => "%{name}'s season so far:",
      "trophies" => "New personal bests!",
      "compare" => "Season stats",
      "logDay" => "Biggest game of the month",
      "quietNight" => "The big sleep-in",
      "howWeLog" => "Assists"
    },
    "nature" => %{
      "diapers" => "A WONDER OF NATURE",
      "weight" => "OBSERVED GROWTH",
      "feeding" => "THE FEEDING GROUNDS",
      "awards" => "Remarkable specimens",
      "age" => "In the wild, %{name} has lived…",
      "trophies" => "Behaviours observed",
      "compare" => "Seasonal migration",
      "logDay" => "The busiest day in the habitat",
      "quietNight" => "The great stillness",
      "howWeLog" => "How the herd keeps notes"
    },
    "trailer" => %{
      "diapers" => "IN A WORLD OF DIAPERS",
      "weight" => "ONE BABY. ONE SCALE.",
      "feeding" => "THE QUEST FOR MILK",
      "awards" => "This month, legends were made",
      "age" => "%{name}'s story so far:",
      "trophies" => "Achievement unlocked",
      "compare" => "The sequel is bigger",
      "logDay" => "The longest day",
      "quietNight" => "The calm before the storm",
      "howWeLog" => "The supporting cast"
    }
  }

  @taglines %{
    "plain" => nil,
    "sports" => "the highlight reel.",
    "nature" => "a nature documentary.",
    "trailer" => "coming soon."
  }

  @openers %{
    "plain" => nil,
    "sports" => "What a season,",
    "nature" => "And so we leave",
    "trailer" => "This summer: "
  }

  @doc "The voice id for month `m` (1 = one month old)."
  @spec for_month(pos_integer()) :: String.t()
  def for_month(m), do: Enum.at(@voices, rem(m - 1, length(@voices)))

  @doc "Captions for the voice, with the child's name filled in."
  @spec captions(String.t(), String.t()) :: %{String.t() => String.t()}
  def captions(voice, name) do
    @captions
    |> Map.fetch!(voice)
    |> Map.new(fn {k, v} -> {k, String.replace(v, "%{name}", name)} end)
  end

  @doc "The voice's own tagline for the intro (`nil`: use the monthly rotation)."
  def tagline(voice), do: @taglines[voice]

  @doc "The voice's own outro opener (`nil`: use the monthly rotation)."
  def opener(voice), do: @openers[voice]

  @doc "The closing line: a special one at milestone months, else by voice."
  @spec signoff(String.t(), pos_integer()) :: String.t()
  def signoff(_voice, 3), do: "A whole season done"
  def signoff(_voice, 6), do: "Half a year already"
  def signoff(_voice, 9), do: "Three quarters of the way to one"
  def signoff(_voice, 11), do: "Next month: the big one"
  def signoff("sports", _m), do: "See you at the next game"
  def signoff("nature", _m), do: "Until the next migration"
  def signoff("trailer", m), do: "Coming soon: month #{m + 1}"
  def signoff(_voice, _m), do: "See you next month"
end
