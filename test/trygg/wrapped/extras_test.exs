defmodule Trygg.Wrapped.ExtrasTest do
  use ExUnit.Case, async: true

  alias Trygg.Wrapped.Achievements
  alias Trygg.Wrapped.Compare
  alias Trygg.Wrapped.Season
  alias Trygg.Wrapped.Voice

  describe "Achievements.scene/2" do
    test "celebrates only what is new" do
      detected = %{"sleep_4h" => "2026-10-01", "diapers_100" => "2026-10-12"}

      assert %{items: items, total: 2} = Achievements.scene(detected, nil)
      assert Enum.map(items, & &1.id) == ["sleep_4h", "diapers_100"]

      assert is_nil(Achievements.scene(detected, detected))

      newer = Map.put(detected, "bottle_100", "2026-11-20")
      assert %{items: [%{id: "bottle_100", date: "Nov 20"}]} = Achievements.scene(newer, detected)
    end

    test "shows the most impressive few and counts the rest" do
      detected =
        for id <- ~w(weight_4 weight_5 diapers_100 diapers_250 sleep_4h bottle_100 diapers_1000),
            into: %{},
            do: {id, "2026-12-01"}

      assert %{items: items, more: 3} = Achievements.scene(detected, %{})
      assert hd(items).id == "diapers_1000"
      assert length(items) == 4
    end

    test "merge keeps what was earned before" do
      assert Achievements.merge(%{"a" => "2"}, %{"a" => "1", "b" => "1"}) ==
               %{"a" => "1", "b" => "1"}
    end
  end

  describe "Compare.scene/2" do
    @now %{
      diapers: 300,
      bottles: 240,
      ml_avg: 120.0,
      sleep_max_min: 360,
      sleep_total_min: 5000,
      sleep_n: 40,
      entries: 700
    }

    test "needs last month's numbers" do
      assert is_nil(Compare.scene(@now, nil))
    end

    test "lines this month up against last and finds the loudest mover" do
      prev = %{
        "diapers" => 270,
        "bottles" => 240,
        "ml_avg" => 100.0,
        "sleep_max_min" => 300,
        "sleep_total_min" => 4000,
        "sleep_n" => 40
      }

      assert %{rows: rows, headline: headline} = Compare.scene(@now, prev)
      by = Map.new(rows, &{&1.label, &1})

      assert by["Diapers a day"].dir == "up"
      assert by["Diapers a day"].pct == 11
      assert by["Bottles a day"].dir == "same"
      assert by["Average bottle"].pct == 20
      assert by["Longest sleep"].now == "6.0 h"
      assert headline == "Average bottle: up 20%"
    end

    test "snapshot stores just what the next month needs" do
      assert %{"diapers" => 300, "ml_avg" => 120.0} = Compare.snapshot(@now)
    end
  end

  describe "Voice" do
    test "rotates through four voices by month" do
      assert Enum.map(1..5, &Voice.for_month/1) == ~w(plain sports nature trailer plain)
    end

    test "captions carry the child's name; the plain voice leaves the defaults alone" do
      assert Voice.captions("plain", "Alma") == %{}
      assert Voice.captions("sports", "Alma")["age"] == "Alma's season so far:"
    end

    test "milestone months get their own sign-off" do
      assert Voice.signoff("sports", 6) == "Half a year already"
      assert Voice.signoff("sports", 5) == "See you at the next game"
      assert Voice.signoff("trailer", 4) == "Coming soon: month 5"
    end
  end

  describe "Season" do
    test "follows the calendar, flipped south of the equator" do
      assert Season.for_date(~D[2027-01-10], "Europe/Stockholm")["id"] == "winter"
      assert Season.for_date(~D[2027-04-10], "America/New_York")["id"] == "spring"
      assert Season.for_date(~D[2027-01-10], "Australia/Sydney")["id"] == "summer"
      assert Season.for_date(~D[2026-10-10], "Pacific/Auckland")["id"] == "spring"
    end
  end
end
