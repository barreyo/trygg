defmodule Trygg.Reports.FeedSizeTest do
  use ExUnit.Case, async: true

  import Trygg.ReportDays

  alias Trygg.Log.Entry
  alias Trygg.Reports.FeedSize

  @start ~U[2026-03-01 08:00:00Z]
  # Day-and-night child: no night feeds, so nothing varies but what a test varies.
  @always_day %{day_start: ~T[00:00:00], night_start: ~T[23:59:59]}

  # Bottles after the given gaps (hours), cycled, each sized by `fun.(gap, i)`.
  # Returns the entries and the time of the last bottle.
  defp bottles(gaps, count, fun) do
    {entries, last} =
      gaps
      |> Stream.cycle()
      |> Stream.take(count)
      |> Enum.with_index()
      |> Enum.map_reduce(@start, fn {gap, i}, at ->
        at = DateTime.add(at, round(gap * 3600), :second)
        {feed(i, at, fun.(gap, i)), at}
      end)

    {entries, last}
  end

  defp hours_after(at, hours), do: DateTime.add(at, round(hours * 3600), :second)

  # 20 ml more for every extra hour since the last bottle.
  defp hungry_when_waiting(count \\ 70),
    do: bottles([2, 3, 4, 3, 2, 4, 3], count, fn gap, _ -> 40 + 20 * gap end)

  test "nothing to say without bottles or a birth date" do
    assert FeedSize.predict(child(), [], @start) == nil
  end

  test "falls back to the typical bottle for the age, labelled as such" do
    child = child(%{birth_date: Date.add(~D[2026-03-01], -60)})

    assert %{source: :age_prior, now: %{ml: 165.0, range: {150, 180}, reasons: []}, next: nil} =
             FeedSize.predict(child, [], @start)
  end

  test "a handful of bottles gives their usual one, day and night apart" do
    child = child()
    day = for i <- 0..3, do: feed(i, at(Date.add(~D[2026-03-01], i), ~T[12:00:00]), 100)
    night = for i <- 0..3, do: feed(10 + i, at(Date.add(~D[2026-03-01], i), ~T[23:00:00]), 150)

    noon = FeedSize.predict(child, day ++ night, ~U[2026-03-05 12:00:00Z])
    midnight = FeedSize.predict(child, day ++ night, ~U[2026-03-05 02:00:00Z])

    assert noon.source == :usual
    assert noon.n == 8
    assert_in_delta noon.now.ml, 100, 0.1
    assert_in_delta midnight.now.ml, 150, 0.1
  end

  test "a longer wait predicts a bigger bottle and says why" do
    {entries, last} = hungry_when_waiting()
    child = child(@always_day)

    short = FeedSize.predict(child, entries, hours_after(last, 2))
    long = FeedSize.predict(child, entries, hours_after(last, 4))

    assert short.source == :pattern
    assert_in_delta short.now.ml, 80, 8
    assert_in_delta long.now.ml, 120, 8
    assert %{direction: :high, ml: more} = Enum.find(long.now.reasons, &(&1.factor == :gap))
    assert more > 0
    assert %{direction: :low, ml: less} = Enum.find(short.now.reasons, &(&1.factor == :gap))
    assert less < 0
    assert {lo, hi} = long.now.range
    assert lo <= long.now.ml and long.now.ml <= hi
  end

  test "having eaten a lot over the last day predicts a smaller bottle" do
    # Same gap throughout; the bottles swing around a steady daily total, each
    # making up for the ones before it.
    {entries, last} =
      Enum.map_reduce(1..90, {@start, []}, fn i, {at, sizes} ->
        at = hours_after(at, 3)
        eaten = sizes |> Enum.take(7) |> Enum.sum()
        wobble = Enum.at([-30, 10, 25, -15, 30, -20, 5, -25, 20], rem(i, 9))
        ml = if length(sizes) < 7, do: 100 + wobble, else: 100 - 0.4 * (eaten - 700) + wobble
        {feed(i, at, ml), {at, [ml | sizes]}}
      end)

    {last_at, _} = last
    child = child(@always_day)
    now = hours_after(last_at, 3)
    since = hours_after(now, -20)

    resize = fn factor ->
      Enum.map(entries, fn entry ->
        if DateTime.after?(entry.started_at, since) and entry.started_at != last_at,
          do: put_in(entry.data["amount_ml"], entry.data["amount_ml"] * factor),
          else: entry
      end)
    end

    hungry = FeedSize.predict(child, resize.(0.8), now)
    full = FeedSize.predict(child, resize.(1.2), now)

    assert %{source: :pattern} = hungry
    assert %{source: :pattern} = full
    assert hungry.now.ml > full.now.ml + 10
  end

  test "sleep since the last bottle counts" do
    # They take 60 ml more after sleeping between bottles.
    {entries, last} =
      bottles([3], 70, fn _gap, i -> if rem(i * i, 7) in [1, 2], do: 130, else: 70 end)

    naps =
      for %{id: i, started_at: at, data: %{"amount_ml" => 130}} <- entries,
          do: sleep(1000 + i, hours_after(at, -2.5), hours_after(at, -0.5))

    now = hours_after(last, 3)
    child = child(@always_day)
    awake = FeedSize.predict(child, entries ++ naps, now)
    nap = sleep(5000, hours_after(now, -2.5), hours_after(now, -0.5))
    slept = FeedSize.predict(child, [nap | entries ++ naps], now)

    assert slept.source == :pattern
    assert slept.now.ml > awake.now.ml + 20
    assert Enum.any?(slept.now.reasons, &match?(%{factor: :slept, direction: :high}, &1))
  end

  test "keeps to the usual bottle when nothing explains the sizes" do
    :rand.seed(:exsss, {1, 2, 3})
    {entries, last} = bottles([2, 3, 4], 90, fn _, _ -> 90 + :rand.uniform(40) end)
    child = child(@always_day)
    now = hours_after(last, 3)

    assert %{source: :usual, now: %{reasons: []}} = FeedSize.predict(child, entries, now)
    assert %{used?: false, n: 40} = FeedSize.score(child, entries, now)
  end

  test "no estimate for now right after a bottle, but one for the next feed" do
    {entries, last} = hungry_when_waiting()
    now = hours_after(last, 0.25)
    next_at = hours_after(last, 4)

    prediction = FeedSize.predict(child(@always_day), entries, now, next_at: next_at)
    assert prediction.now == nil
    assert_in_delta prediction.next.ml, 120, 8
  end

  test "once the next feed is overdue it is predicted for now" do
    {entries, last} = hungry_when_waiting()
    now = hours_after(last, 4)

    prediction =
      FeedSize.predict(child(@always_day), entries, now, next_at: hours_after(last, 3))

    assert prediction.next == prediction.now
  end

  test "a top-up counts as part of the bottle before it" do
    {entries, last} = hungry_when_waiting()

    split =
      Enum.flat_map(entries, fn %Entry{} = entry ->
        half = put_in(entry.data["amount_ml"], entry.data["amount_ml"] / 2)

        [half, %{half | id: entry.id + 500, started_at: hours_after(entry.started_at, 0.1)}]
      end)

    now = hours_after(last, 4)
    whole = FeedSize.predict(child(@always_day), entries, now)
    topped_up = FeedSize.predict(child(@always_day), split, now)

    assert_in_delta topped_up.now.ml, whole.now.ml, 0.01
    assert topped_up.n == whole.n
  end

  test "entries after now are ignored" do
    {entries, last} = hungry_when_waiting()
    now = hours_after(last, 3)
    later = feed(9999, hours_after(now, 1), 500)

    assert FeedSize.predict(child(@always_day), [later | entries], now) ==
             FeedSize.predict(child(@always_day), entries, now)
  end

  test "compares today so far with a usual full day" do
    dates = dates_ending(~D[2026-03-10], 5)
    entries = Enum.flat_map(dates, &feed_day(&1, ml: 100, count: 6))
    # 06:00, 09:00 and 12:00 have happened today.
    prediction = FeedSize.predict(child(), entries, ~U[2026-03-10 13:00:00Z])

    assert prediction.today_ml == 300
    assert prediction.usual_day_ml == 600.0
  end

  test "score needs enough bottles to be worth anything" do
    {few, last} = hungry_when_waiting(15)
    assert FeedSize.score(child(@always_day), few, last) == nil

    {many, last} = hungry_when_waiting()

    assert %{used?: true, model_ml: model, usual_ml: usual} =
             FeedSize.score(child(@always_day), many, last)

    assert model < usual
  end
end
