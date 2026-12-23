defmodule Trygg.Wrapped.Builder do
  @moduledoc """
  Turns `Trygg.Wrapped.Stats` into what the in-app wrapped player draws, plus
  the snapshot the next month's report card is scored against.

  Pure: no database, no clock. Every number and caption the player shows is
  computed here, so the player (`assets/js/wrapped/player.js`) has nothing
  hard-coded to one child or month. Scenes with no data (no weigh-ins, no
  bottles, no earlier report) are simply left out of `order`.

  `build/3` returns `%{data: map, state: map}`, both JSON-safe (string keys
  once stored), so a report read back from the database behaves exactly like a
  fresh one.
  """
  import Trygg.Wrapped.Format

  alias Trygg.Families.Child
  alias Trygg.Wrapped.Achievements
  alias Trygg.Wrapped.Compare
  alias Trygg.Wrapped.Holiday
  alias Trygg.Wrapped.Season
  alias Trygg.Wrapped.Spotlights
  alias Trygg.Wrapped.Voice
  alias Trygg.Wrapped.YearInReview

  @words ~w(ZERO ONE TWO THREE FOUR FIVE SIX SEVEN EIGHT NINE TEN ELEVEN TWELVE)
  @big_milestones [500, 1000, 1500, 2000, 3000, 4000, 5000]

  # The player has this many color themes and these transitions; the month
  # picks (rotating), so no two in a row match.
  @themes 6
  @transitions ~w(circle slide split zoom)
  @taglines [
    "wrapped.",
    "in review.",
    "the highlight reel.",
    "the sequel.",
    "plot twist.",
    "by the numbers."
  ]
  @outro_openers ["Happy", "Cheers to", "Hooray for", "Big hugs for", "Here's to"]

  @doc "The diaper counts worth marking as milestones, for the previous report's pick."
  def big_milestones, do: @big_milestones

  @doc """
  Builds the player data and next-month state.

    * `stats` — from `Trygg.Wrapped.Stats.collect/3`
    * `child` — name, birth date and sex
    * `prev_state` — the previous report's `state` (string keys), or `nil`
    * `m` — which month of age this recap is for (1 = one month old). On a
      birthday (12, 24) the recap is the year-in-review edition.
    * `history` — every earlier report's `state` (oldest first); the year
      edition replays it
  """
  @spec build(map(), Child.t(), map() | nil, non_neg_integer(), [map()]) ::
          %{data: map(), state: map()}
  def build(stats, %Child{} = child, prev_state, m, history \\ []) when is_integer(m) do
    now = stats.now_local
    today = NaiveDateTime.to_date(now)
    birth = child.birth_date
    # The recap is for the birthday itself. `now` is the end of that day, which
    # is already the next date.
    birthday = Date.shift(birth, month: m)
    holiday = Holiday.near(birthday, child.timezone)
    voice = Voice.for_month(max(m, 1))

    {diapers, pace14, next} = diapers_block(stats, birth, now, prev_state)
    {weight, _ref} = weight_block(stats, birth, now)
    feeding = feeding_block(stats, birth, now, child)

    ctx = %{today: today, birth: birth, diapers: diapers, weight: weight, feeding: feeding}
    year? = YearInReview.birthday?(m)
    spotlights = Spotlights.scenes(stats, child, ctx, m)
    year_scenes = if year?, do: YearInReview.scenes(stats, ctx, history, m), else: %{}
    detected = Achievements.detect(stats, ctx)
    prev_achievements = prev_state && prev_state["achievements"]

    extras =
      %{
        "trophies" => Achievements.scene(detected, prev_achievements),
        "compare" => Compare.scene(stats.window, prev_state && prev_state["window"])
      }
      |> Enum.reject(fn {_id, data} -> is_nil(data) end)
      |> Map.new()

    all_scenes = spotlights |> Map.merge(year_scenes) |> Map.merge(extras)

    available =
      MapSet.new(
        if(diapers.total > 0, do: ["diapers"], else: []) ++
          if(diapers[:pooFrom], do: ["shift"], else: []) ++
          if(weight, do: ["weightHero", "weightChart"], else: []) ++
          if(feeding, do: ["feedHero", "feedChart", "feedFun"], else: []) ++
          Map.keys(all_scenes)
      )

    prev_ids = (prev_state && prev_state["scenes"]) || []

    order =
      if year? do
        YearInReview.order(available)
      else
        middle = Spotlights.compose(available, child, m, prev_ids, not is_nil(diapers[:report]))
        ["intro"] ++ middle ++ ["outro"]
      end

    data = %{
      child: child.name,
      months: m,
      edition: if(year?, do: "year", else: "month"),
      ageTitle: if(year?, do: YearInReview.age_title(m), else: "#{m} month#{plural(m)}"),
      eyebrow:
        if(year?,
          do: YearInReview.eyebrow(m, birthday),
          else:
            "#{Enum.at(@words, m) || to_string(m)} MONTH#{String.upcase(plural(m))} OLD · " <>
              "#{String.upcase(month_name(birthday.month))} #{birthday.day}, #{birthday.year}"
        ),
      # Every month looks different: colors, transition and the words around it.
      # The birthday edition gets its own party colors and mixes transitions.
      theme: if(year?, do: @themes, else: rem(m - 1, @themes)),
      transition: if(year?, do: "mix", else: Enum.at(@transitions, rem(m, length(@transitions)))),
      tagline: Voice.tagline(voice) || Enum.at(@taglines, rem(m - 1, length(@taglines))),
      outroOpener:
        Voice.opener(voice) || Enum.at(@outro_openers, rem(m - 1, length(@outro_openers))),
      voice: voice,
      captions: Voice.captions(voice, child.name),
      signoff: Voice.signoff(voice, m),
      season: Season.for_date(birthday, child.timezone),
      holiday: holiday,
      order: order,
      diapers: diapers,
      weight: weight,
      feeding: feeding,
      scenes: Map.take(all_scenes, order)
    }

    state = %{
      at: NaiveDateTime.to_iso8601(now),
      months: m,
      total: diapers.total,
      pace: round_to(pace14, 2),
      year_total: round50(pace14 * 365),
      milestone: next,
      weight_kg: weight && weight.nowValue,
      kinds: diapers.kinds,
      liters: feeding && feeding.litersValue,
      bottles: feeding && feeding.bottles,
      # What this month showed, so next month leads with something else.
      scenes: order,
      # Carried to next month: what has been unlocked, and this month's numbers
      # to compare against.
      achievements: Achievements.merge(detected, prev_achievements),
      window: Compare.snapshot(stats.window)
    }

    %{data: json(data), state: json(state)}
  end

  # ------------------------------------------------------------------ diapers
  defp diapers_block(stats, birth, now, prev) do
    today = NaiveDateTime.to_date(now)
    dt = stats.diaper_totals
    total = dt.total
    first = dt.first_at || now
    secs = max(NaiveDateTime.diff(now, first, :second), 1)
    days = max(1, round_half_up(secs / 86_400))
    kinds = Map.new(stats.diaper_by_kind, &{&1.kind, &1.n})
    by_day = Map.new(stats.diaper_by_day, &{&1.day, &1.n})

    last14 = Enum.sum(for i <- 1..14, do: Map.get(by_day, Date.add(today, -i), 0))
    pace14 = last14 / 14

    weeks = stats.diaper_by_week
    first_date = NaiveDateTime.to_date(first)

    full =
      Enum.filter(weeks, fn w ->
        Date.after?(w.week, first_date) and not Date.after?(Date.add(w.week, 7), today)
      end)

    shown = Enum.take(if(full == [], do: weeks, else: full), -10)

    block = %{
      total: total,
      days: days,
      perDay: fmt(total / secs * 86_400, 1),
      kinds: %{pee: kinds["pee"] || 0, mixed: kinds["mixed"] || 0, poo: kinds["poo"] || 0},
      weekly: Enum.map(shown, &[&1.pee, &1.mixed, &1.poo]),
      weeklyLabels: Enum.map(shown, &week_label(&1.week, birth))
    }

    block =
      if length(full) >= 3 do
        ppd = Enum.map(full, &((&1.mixed + &1.poo) / 7))
        from = Enum.max(ppd)
        to = List.last(ppd)

        Map.merge(block, %{
          pooFrom: fmt(from, 1),
          pooTo: fmt(to, 1),
          shiftTitle:
            if(to <= from * 0.5,
              do: ["The poonami era", "is over."],
              else: ["Diapers,", "week by week"]
            )
        })
      else
        block
      end

    next =
      case Enum.find(@big_milestones, &(&1 > total)) do
        n when pace14 > 0 and not is_nil(n) ->
          eta = Date.add(today, ceil((n - total) / pace14))
          %{n: n, eta: Date.to_iso8601(eta)}

        _ ->
          nil
      end

    block =
      case report_card(stats, total, pace14, next, now, prev) do
        nil -> block
        report -> Map.put(block, :report, report)
      end

    {block, pace14, next}
  end

  # How last month's projections did. Only when there is an earlier report to
  # score and at least a week has passed since it.
  defp report_card(_stats, _total, _pace14, _next, _now, nil), do: nil

  defp report_card(stats, total, pace14, next, now, prev) do
    prev_at = NaiveDateTime.from_iso8601!(prev["at"])
    since = NaiveDateTime.diff(now, prev_at, :second) / 86_400

    if since < 7 do
      nil
    else
      ms = Map.new(stats.diaper_milestones, &{&1.n, &1.local_at})
      rows = milestone_row(prev["milestone"], ms) ++ pace_row(prev, total, since)
      rows = rows ++ year_row(prev, pace14)

      report = %{rows: rows}

      if next do
        Map.put(
          report,
          :footer,
          "Next up: diaper ##{commas(next.n)}, around #{fmt_day(Date.from_iso8601!(next.eta))}"
        )
      else
        report
      end
    end
  end

  defp milestone_row(%{"n" => n, "eta" => eta}, ms) do
    eta = Date.from_iso8601!(eta)

    {actual, verdict, hit} =
      case Map.get(ms, n) do
        nil ->
          {"Not yet", "Still going", false}

        at ->
          diff = Date.diff(NaiveDateTime.to_date(at), eta)

          {verdict, hit} =
            cond do
              abs(diff) <= 1 -> {"Nailed it", true}
              abs(diff) <= 3 -> {"Close", true}
              true -> {"#{abs(diff)} days #{if diff < 0, do: "early", else: "late"}", false}
            end

          {fmt_day(NaiveDateTime.to_date(at)), verdict, hit}
      end

    [["#{commas(n)}TH DIAPER", fmt_day(eta), actual, verdict, hit]]
  end

  defp milestone_row(_, _), do: []

  defp pace_row(prev, total, since) do
    act = (total - prev["total"]) / since
    prev_pace = prev["pace"]
    ratio = if prev_pace && prev_pace > 0, do: act / prev_pace, else: 1.0

    {verdict, hit} =
      cond do
        ratio >= 0.9 and ratio <= 1.1 -> {"On track", true}
        ratio < 0.9 -> {"Slowed down", false}
        true -> {"Speeding up", false}
      end

    [["DAILY PACE", "#{fmt(prev_pace || 0, 1)} a day", "#{fmt(act, 1)} a day", verdict, hit]]
  end

  defp year_row(%{"year_total" => py}, pace14) when is_number(py) and py > 0 do
    # Forward-looking, so it uses the recent pace.
    act = round50(pace14 * 365)
    r = act / py

    {verdict, hit} =
      cond do
        r >= 0.95 and r <= 1.05 -> {"On track", true}
        r < 0.95 -> {"Revised down", false}
        true -> {"Revised up", false}
      end

    [["FIRST YEAR", commas(py), "~#{commas(act)}", verdict, hit]]
  end

  defp year_row(_, _), do: []

  # ------------------------------------------------------------------- weight
  defp weight_block(stats, birth, now) do
    pts = Enum.map(stats.growth, &{&1.day, &1.weight_g / 1000})

    if length(pts) < 3 do
      {nil, nil}
    else
      {origin, first_kg} = hd(pts)
      series = Enum.map(pts, fn {d, kg} -> {Date.diff(d, origin), kg} end)
      {last_d, last_kg} = List.last(series)
      gain = last_kg - first_kg
      oz = last_kg * 35.27396
      lb = trunc(oz / 16)
      ozr = round_half_up(oz - lb * 16)
      {lb, ozr} = if ozr == 16, do: {lb + 1, 0}, else: {lb, ozr}
      from_birth? = Date.diff(origin, birth) <= 1

      marks = [
        %{
          d: 0,
          kg: first_kg,
          text: if(from_birth?, do: "Birth ", else: "First ") <> fmt(first_kg, 2),
          kind: "start"
        }
      ]

      early = Enum.filter(tl(series), fn {d, _} -> d <= 14 end)
      nadir = if early == [], do: nil, else: Enum.min_by(early, &elem(&1, 1))

      {marks, regain} =
        case nadir do
          {nd, nkg} when nkg < first_kg * 0.99 ->
            regain =
              Enum.find_value(series, fn {d, kg} -> if d > nd and kg >= first_kg, do: d end)

            {marks ++ [%{d: nd, kg: nkg, text: "Day #{nd}: #{fmt(nkg, 2)}", kind: "nadir"}],
             regain}

          _ ->
            {marks, nil}
        end

      marks = marks ++ month_marks(series, last_d)
      marks = marks ++ [%{d: last_d, kg: last_kg, text: "#{fmt(last_kg, 2)} kg", kind: "now"}]

      ref = Enum.min_by(Enum.drop(series, -1), fn {d, _} -> abs(d - (last_d - 30)) end)
      {ref_d, ref_kg} = ref

      recent =
        if abs(ref_d - (last_d - 30)) <= 6 and last_d - ref_d >= 20 do
          g = last_kg - ref_kg
          per_day = g * 1000 / (last_d - ref_d)

          %{
            text: "+#{fmt(g, 2)} kg in the last month",
            perDay: round(per_day / 5) * 5,
            refKg: fmt(ref_kg, 2),
            refDay: ref_d,
            delta: "+#{fmt(g, 2)} kg"
          }
        end

      kmin = Float.floor((series |> Enum.map(&elem(&1, 1)) |> Enum.min()) * 2 - 0.4) / 2
      kmax = Float.ceil((series |> Enum.map(&elem(&1, 1)) |> Enum.max()) * 2 + 0.4) / 2

      xlabels =
        [[0, fmt_day(origin), "left"]] ++
          for k <- 1..11,
              rem(k, label_step(last_d)) == 0,
              d = 30 * k,
              d > 0.22 * last_d and d < 0.78 * last_d do
            [d, fmt_day(Date.add(origin, d)), "center"]
          end ++ [[last_d, fmt_day(Date.add(origin, last_d)), "right"]]

      last_date = Date.add(origin, last_d)

      block = %{
        series: Enum.map(series, &Tuple.to_list/1),
        lastDay: last_d,
        now: fmt(last_kg, 2),
        start: fmt(first_kg, 2),
        startLabel: if(from_birth?, do: "Birth", else: "First reading"),
        lbOz: "#{lb} lb #{ozr} oz",
        gain: "+#{fmt(gain, 2)} kg (+#{round_half_up(gain / first_kg * 100)}%)",
        marks: marks,
        recent: recent,
        regainDay: regain,
        kmin: kmin,
        kmax: kmax,
        xlabels: xlabels,
        nowValue: last_kg,
        startValue: first_kg,
        asOf: if(Date.diff(NaiveDateTime.to_date(now), last_date) > 3, do: fmt_day(last_date))
      }

      {block, if(recent, do: ref)}
    end
  end

  # Every n-th month gets a label so a year-long chart stays readable: the
  # chart is ~770px wide and a label needs ~120px.
  defp label_step(last_d), do: max(1, ceil(120 * last_d / (770 * 30)))

  defp month_marks(series, last_d) do
    for k <- 1..12,
        rem(k, label_step(last_d)) == 0,
        30 * k <= last_d - 10,
        {nd, nkg} = Enum.min_by(series, fn {d, _} -> abs(d - 30 * k) end),
        abs(nd - 30 * k) <= 5 do
      %{d: nd, kg: nkg, text: "#{k} month#{plural(k)}: #{fmt(nkg, 2)}", kind: "month"}
    end
  end

  # ------------------------------------------------------------------ feeding
  defp feeding_block(stats, birth, now, child) do
    bt = stats.bottle_totals

    if bt.feeds < 20 do
      nil
    else
      today = NaiveDateTime.to_date(now)
      first = bt.first_at
      secs = max(NaiveDateTime.diff(now, first, :second), 1)
      days = max(1, round_half_up(secs / 86_400))
      liters = bt.total_ml / 1000

      first_date = NaiveDateTime.to_date(first)
      all = stats.bottle_by_week

      full =
        Enum.filter(all, fn w ->
          Date.after?(w.week, first_date) and not Date.after?(Date.add(w.week, 7), today)
        end)

      weeks = Enum.take(if(length(full) >= 3, do: full, else: all), -10)
      avg = Enum.map(weeks, & &1.avg_ml)

      rows =
        [[to_string(round_half_up(bt.feeds / days)), "bottles a day, on average"]] ++
          biggest_day_row(stats.bottle_biggest_day) ++
          peak_hour_row(stats.bottle_by_hour, child) ++
          breast_row(stats.breast_totals) ++
          vitamin_row(stats.vitamin_d_drops)

      %{
        liters: fmt(liters, 1),
        litersValue: liters,
        bottles: bt.feeds,
        days: days,
        gallons: round_half_up(liters / 3.78541),
        weekly: Enum.map(avg, &round_half_up/1),
        weeklyLabels: Enum.map(weeks, &week_label(&1.week, birth)),
        from: round_half_up(hd(avg)),
        to: round_half_up(List.last(avg)),
        fromOz: oz(hd(avg)),
        toOz: oz(List.last(avg)),
        rows: Enum.take(rows, 4)
      }
    end
  end

  defp biggest_day_row([%{day: day, feeds: feeds, ml: ml} | _]),
    do: [["#{trunc(ml)} ml", "biggest day: #{feeds} bottles on #{fmt_day(day)}"]]

  defp biggest_day_row(_), do: []

  defp peak_hour_row([], _child), do: []

  defp peak_hour_row(hours, child) do
    h = Enum.max_by(hours, & &1.n)

    owner =
      case child.sex do
        :female -> "her"
        :male -> "his"
        _ -> "the"
      end

    [[hour12(h.hour), "#{owner} favorite hour, #{h.n} bottles"]]
  end

  defp breast_row(%{sessions: s, avg_min: avg}) when s > 0,
    do: [[to_string(s), "breastfeeding sessions, #{round_half_up(avg)} min each"]]

  defp breast_row(_), do: []

  defp vitamin_row(%{n: n}) when n > 0, do: [[to_string(n), "vitamin D drops logged"]]
  defp vitamin_row(_), do: []

  # ------------------------------------------------------------------ helpers
  defp week_label(week, birth) do
    birth_week = Date.add(birth, -(Date.day_of_week(birth) - 1))
    "W#{div(Date.diff(week, birth_week), 7) + 1}"
  end

  defp oz(ml) do
    s = fmt(ml / 29.5735, 1)
    if String.ends_with?(s, ".0"), do: String.slice(s, 0..-3//1), else: s
  end

  # JSON round-trip so a fresh build and one loaded from the database have the
  # same shape (string keys, no atoms or tuples).
  defp json(map), do: map |> Jason.encode!() |> Jason.decode!()
end
