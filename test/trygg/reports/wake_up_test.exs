defmodule Trygg.Reports.WakeUpTest do
  use ExUnit.Case, async: true

  alias Trygg.Families.Child
  alias Trygg.Log.Entry
  alias Trygg.Reports.Day
  alias Trygg.Reports.Insights

  @today ~D[2026-03-11]

  defp child(attrs \\ %{}) do
    Map.merge(
      %Child{timezone: "Etc/UTC", day_start: ~T[08:00:00], night_start: ~T[20:00:00]},
      attrs
    )
  end

  defp entry(type, start, finish) do
    %Entry{
      id: System.unique_integer([:positive]),
      type: type,
      started_at: start,
      ended_at: finish,
      data: %{}
    }
  end

  defp sleep(start, finish), do: entry(:sleep, start, finish)
  defp at(date, time), do: DateTime.new!(date, time, "Etc/UTC")
  defp minutes(from, to), do: DateTime.diff(to, from, :second) / 60

  # Ten days: a morning nap of 40 or 50 minutes, an afternoon one of 90 or 110, and a night
  # with one feed from 02:00 to 02:30.
  defp history do
    for {date, i} <- Enum.with_index(Date.range(~D[2026-02-28], ~D[2026-03-10])),
        next = Date.add(date, 1),
        {short, long} = if(rem(i, 2) == 0, do: {40, 90}, else: {50, 110}),
        entry <- [
          sleep(at(date, ~T[09:30:00]), DateTime.add(at(date, ~T[09:30:00]), short, :minute)),
          sleep(at(date, ~T[14:00:00]), DateTime.add(at(date, ~T[14:00:00]), long, :minute)),
          sleep(at(date, ~T[20:30:00]), at(next, ~T[02:00:00])),
          sleep(at(next, ~T[02:30:00]), at(next, ~T[07:00:00]))
        ],
        do: entry
  end

  defp wake_up(entries, now, child \\ child()) do
    days =
      for date <- Date.range(~D[2026-03-01], DateTime.to_date(now)),
          do: Day.build(child, date, entries, now)

    Insights.summarize(child, days, List.last(days), now).prediction.wake_up
  end

  test "a nap is as long as naps at that time of day usually are" do
    morning = at(@today, ~T[09:30:00])
    wake = wake_up(history() ++ [sleep(morning, nil)], DateTime.add(morning, 5, :minute))

    assert wake.kind == :nap
    assert minutes(morning, wake.at) >= 40
    assert minutes(morning, wake.at) <= 50
    assert wake.in_seconds == DateTime.diff(wake.at, DateTime.add(morning, 5, :minute))

    afternoon = at(@today, ~T[14:00:00])
    wake = wake_up(history() ++ [sleep(afternoon, nil)], DateTime.add(afternoon, 5, :minute))

    assert minutes(afternoon, wake.at) >= 90
    assert minutes(afternoon, wake.range.from) >= 90
    assert minutes(afternoon, wake.range.to) <= 110
  end

  test "it is there from the moment they fall asleep" do
    start = at(@today, ~T[14:00:00])

    assert %{kind: :nap, at: %DateTime{}} = wake_up(history() ++ [sleep(start, nil)], start)
  end

  test "it moves on as they sleep past their shorter naps" do
    start = at(@today, ~T[14:00:00])
    wake = wake_up(history() ++ [sleep(start, nil)], DateTime.add(start, 100, :minute))

    assert minutes(start, wake.at) == 110
  end

  test "past every nap like it, there is no time left to give" do
    start = at(@today, ~T[14:00:00])

    assert %{kind: :nap, at: nil, range: nil} =
             wake_up(history() ++ [sleep(start, nil)], DateTime.add(start, 130, :minute))
  end

  test "at night it is the next waking, counted from the last one" do
    bed = at(@today, ~T[20:30:00])
    wake = wake_up(history() ++ [sleep(bed, nil)], DateTime.add(bed, 60, :minute))

    assert wake.kind == :night
    assert wake.at == at(~D[2026-03-12], ~T[02:00:00])

    # After the feed, and past midnight: the stretch that runs into the morning.
    resumed = at(~D[2026-03-12], ~T[02:30:00])

    wake =
      wake_up(
        history() ++ [sleep(bed, at(~D[2026-03-12], ~T[02:00:00])), sleep(resumed, nil)],
        DateTime.add(resumed, 10, :minute)
      )

    assert wake.at == at(~D[2026-03-12], ~T[07:00:00])
  end

  test "a feed logged with the timer still running starts the count again" do
    bed = at(@today, ~T[20:30:00])
    feed = entry(:feeding, at(~D[2026-03-12], ~T[02:05:00]), nil)

    wake = wake_up(history() ++ [sleep(bed, nil), feed], at(~D[2026-03-12], ~T[03:00:00]))

    assert wake.kind == :night
    assert DateTime.compare(wake.at, at(~D[2026-03-12], ~T[06:00:00])) == :gt
  end

  test "with no history a nap goes by the usual length for the age" do
    child = child(%{birth_date: Date.add(@today, -60)})
    start = at(@today, ~T[12:00:00])
    wake = wake_up([sleep(start, nil)], DateTime.add(start, 10, :minute), child)

    assert wake.source == :age_prior
    assert minutes(start, wake.range.from) == 30
    assert minutes(start, wake.at) == 60
    assert minutes(start, wake.range.to) == 120
  end

  test "nothing without an age or a history, or while awake" do
    start = at(@today, ~T[12:00:00])
    now = DateTime.add(start, 10, :minute)

    assert wake_up([sleep(start, nil)], now) == nil
    assert wake_up(history(), now) == nil
  end
end
