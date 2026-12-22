defmodule Trygg.Wrapped.HolidayTest do
  use ExUnit.Case, async: true

  alias Trygg.Wrapped.Holiday

  defp id(date, tz) do
    case Holiday.near(date, tz) do
      %{"id" => id} -> id
      nil -> nil
    end
  end

  test "the dates of the movable holidays" do
    assert Holiday.date_of("easter", 2026) == ~D[2026-04-05]
    assert Holiday.date_of("easter", 2027) == ~D[2027-03-28]
    assert Holiday.date_of("midsummer", 2026) == ~D[2026-06-20]
    assert Holiday.date_of("midsummer", 2027) == ~D[2027-06-26]
    assert Holiday.date_of("thanksgiving", 2026) == ~D[2026-11-26]
    assert Holiday.date_of("thanksgiving", 2027) == ~D[2027-11-25]
  end

  test "universal holidays apply anywhere, within their window" do
    assert id(~D[2026-12-22], "Europe/Stockholm") == "christmas"
    assert id(~D[2026-12-26], "Asia/Tokyo") == "christmas"
    assert id(~D[2026-10-29], "Australia/Sydney") == "halloween"
    assert id(~D[2026-04-04], "Etc/UTC") == "easter"
    assert id(~D[2026-02-13], "Etc/UTC") == "valentines"
  end

  test "New Year spans the turn of the year" do
    assert id(~D[2026-12-30], "Etc/UTC") == "newyear"
    assert id(~D[2027-01-02], "Etc/UTC") == "newyear"
    # no gap between Christmas (through Dec 27) and New Year (from Dec 28)
    assert id(~D[2026-12-27], "Etc/UTC") == "christmas"
    assert id(~D[2026-12-28], "Etc/UTC") == "newyear"
    assert id(~D[2027-01-04], "Etc/UTC") == "newyear"
    assert id(~D[2027-01-05], "Etc/UTC") == nil
  end

  test "regional holidays only where they are celebrated" do
    assert id(~D[2026-11-26], "America/Los_Angeles") == "thanksgiving"
    assert id(~D[2026-11-26], "Europe/Stockholm") == nil
    assert id(~D[2026-07-04], "America/New_York") == "july4"
    assert id(~D[2026-07-04], "Europe/London") == nil
    assert id(~D[2026-06-19], "Europe/Stockholm") == "midsummer"
    assert id(~D[2026-06-19], "America/Los_Angeles") == nil
  end

  test "ordinary days have no holiday" do
    assert id(~D[2026-09-14], "America/Los_Angeles") == nil
    assert id(~D[2026-03-10], "Europe/Stockholm") == nil
  end

  test "carries what the data needs" do
    holiday = Holiday.near(~D[2026-12-24], "Etc/UTC")
    assert holiday["greeting"] == "Merry Christmas"
    assert "🎄" in holiday["emojis"]
  end
end
