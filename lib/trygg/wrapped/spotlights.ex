defmodule Trygg.Wrapped.Spotlights do
  @moduledoc """
  The fun part of a wrapped recap: creative spins on the month's numbers, and
  the rotation that keeps every month different.

  Each *spotlight* is a scene with its own data and a playful angle: the
  month's diapers stacked against a landmark, milk poured into coffee cups,
  weight in sticks of butter, a 24-hour feeding clock, the longest sleep
  stretch, an awards ceremony, age in heartbeats and Bluey episodes. They are
  built here from `Trygg.Wrapped.Stats`; `compose/5` then picks which scenes
  make this month's video.

  Picking is deterministic (a hash of child, month and scene), so a report
  rebuilt later is the same video, but it changes month to month, and scenes
  shown last month are pushed to the back of the line so the same stats don't
  come round twice in a row.
  """
  import Trygg.Wrapped.Format

  alias Trygg.Families.Child

  # Scenes by category, in the order they play within it. `{category, count}`
  # says how many of a category's available scenes make the cut.
  @categories [
    diapers: {~w(diapers diaperTower shift busiestDay), 1},
    weight: {~w(weightHero weightChart butter), 2},
    feeding: {~w(feedHero feedChart feedFun milkBath clock24), 2},
    sleep: {~w(sleepStretch), 1},
    fun: {~w(ageUnits awards logDay quietNight howWeLog), 2}
  ]

  # Played whenever they have something to say (a comparison needs last
  # month, trophies need a new achievement), between the middle and the fun.
  @forced ~w(compare trophies)

  # A flat-packed newborn diaper is about 2 cm thick.
  @diaper_cm 2.0
  @landmarks [
    {"a toddler", 0.9},
    {"a double-decker bus", 4.4},
    {"a giraffe", 5.5},
    {"a three-story house", 9.0},
    {"a T. rex", 12.0},
    {"a 10-story building", 30.0},
    {"the Leaning Tower of Pisa", 56.0},
    {"the Statue of Liberty", 93.0},
    {"the Washington Monument", 169.0},
    {"the Eiffel Tower", 330.0},
    {"the Empire State Building", 443.0}
  ]

  # {what, liters each, emoji}
  @milk_units [
    {"cups of coffee", 0.24, "☕"},
    {"soda cans", 0.355, "🥤"},
    {"wine bottles", 0.75, "🍷"},
    {"ice-cream tubs", 1.4, "🍨"},
    {"fish tanks", 75.0, "🐠"},
    {"bathtubs", 150.0, "🛁"}
  ]

  @butter_stick_kg 0.113
  @bluey_minutes 7
  # An infant's resting heart rate, about.
  @heart_bpm 135

  @doc "The scene ids that can appear, by category."
  def categories, do: Keyword.new(@categories, fn {k, {ids, _n}} -> {k, ids} end)

  @doc """
  Builds the data for every new spotlight that has enough to show.
  `ctx` carries what the builder already computed: `:today`, `:birth`,
  `:diapers`, `:weight` and `:feeding`.
  """
  @spec scenes(map(), Child.t(), map(), non_neg_integer()) :: %{String.t() => map()}
  def scenes(stats, %Child{} = child, ctx, m) do
    %{
      "diaperTower" => diaper_tower(ctx),
      "busiestDay" => busiest_day(stats),
      "butter" => butter(ctx),
      "milkBath" => milk_bath(ctx, child, m),
      "clock24" => clock24(stats),
      "sleepStretch" => sleep_stretch(stats, ctx),
      "awards" => awards(stats, ctx, child, m),
      "ageUnits" => age_units(ctx),
      "logDay" => log_day(stats),
      "quietNight" => quiet_night(stats),
      "howWeLog" => how_we_log(stats)
    }
    |> Enum.reject(fn {_id, data} -> is_nil(data) end)
    |> Map.new()
  end

  @doc """
  Picks and orders this month's scenes (without the intro and outro).

  `available` is the set of scene ids that have data. `prev_ids` are the scenes
  shown last month. `report?` puts the report card after the diaper scene.
  """
  @spec compose(MapSet.t(), Child.t(), non_neg_integer(), [String.t()], boolean()) :: [String.t()]
  def compose(available, %Child{id: child_id}, m, prev_ids, report?) do
    forced = Enum.filter(@forced, &MapSet.member?(available, &1))

    picked =
      Map.new(@categories, fn {cat, {ids, n}} ->
        # comparison and trophy scenes take fun slots, so a video stays about a minute
        n = if cat == :fun, do: max(1, n - length(forced)), else: n

        chosen =
          ids
          |> Enum.filter(&MapSet.member?(available, &1))
          |> Enum.sort_by(&{&1 in prev_ids, :erlang.phash2({child_id, m, &1})})
          |> Enum.take(n)
          |> Enum.sort_by(&Enum.find_index(ids, fn id -> id == &1 end))

        {cat, chosen}
      end)

    diapers = picked.diapers ++ if(report? and picked.diapers != [], do: ["report"], else: [])
    diapers = if picked.diapers == [] and report?, do: ["report"], else: diapers

    middle =
      [
        {:diapers, diapers},
        {:weight, picked.weight},
        {:feeding, picked.feeding},
        {:sleep, picked.sleep}
      ]
      |> Enum.sort_by(fn {cat, _} -> :erlang.phash2({child_id, m, cat}) end)
      |> Enum.flat_map(&elem(&1, 1))

    middle ++ forced ++ picked.fun
  end

  # ----------------------------------------------------------------- diapers
  defp diaper_tower(%{diapers: %{total: total}}) when total >= 50 do
    height = total * @diaper_cm / 100

    {name, mark} =
      @landmarks |> Enum.filter(fn {_, h} -> h <= height end) |> List.last() || hd(@landmarks)

    %{
      count: total,
      heightM: fmt(height, 1),
      heightValue: height,
      landmark: name,
      landmarkM: mark,
      times: fmt(height / mark, 1)
    }
  end

  defp diaper_tower(_), do: nil

  defp busiest_day(%{diaper_busiest_days: [_, _, _ | _] = days, diaper_by_weekday: weekdays}) do
    counts = Enum.map(1..7, fn dow -> Enum.find_value(weekdays, 0, &(&1.dow == dow && &1.n)) end)
    {top, top_i} = counts |> Enum.with_index() |> Enum.max_by(&elem(&1, 0))

    %{
      days: Enum.map(days, &[fmt_weekday_day(&1.day), &1.n]),
      weekdays: counts,
      busiestWeekday: weekday_name(top_i + 1),
      busiestWeekdayCount: top
    }
  end

  defp busiest_day(_), do: nil

  # ------------------------------------------------------------------ weight
  defp butter(%{weight: %{nowValue: now, startValue: start}}) do
    sticks = round_half_up(now / @butter_stick_kg)
    start_sticks = round_half_up(start / @butter_stick_kg)
    if sticks >= 10, do: %{sticks: sticks, startSticks: start_sticks, kg: fmt(now, 2)}
  end

  defp butter(_), do: nil

  # ----------------------------------------------------------------- feeding
  defp milk_bath(%{feeding: %{litersValue: liters}}, %Child{id: id}, m) when liters >= 5 do
    case Enum.filter(@milk_units, fn {_, each, _} ->
           liters / each >= 3 and liters / each <= 900
         end) do
      [] ->
        nil

      units ->
        {name, each, emoji} = Enum.at(units, :erlang.phash2({id, m, :milk}, length(units)))

        %{
          liters: fmt(liters, 1),
          litersValue: liters,
          unit: name,
          perUnit: each,
          count: round_half_up(liters / each),
          emoji: emoji
        }
    end
  end

  defp milk_bath(_, _, _), do: nil

  defp clock24(%{bottle_by_hour: hours}) when hours != [] do
    counts = Enum.map(0..23, fn h -> Enum.find_value(hours, 0, &(&1.hour == h && &1.n)) end)
    total = Enum.sum(counts)

    if total >= 40 do
      {peak_n, peak} = counts |> Enum.with_index() |> Enum.max_by(&elem(&1, 0))
      {quiet_n, quiet} = counts |> Enum.with_index() |> Enum.min_by(&elem(&1, 0))
      night = Enum.sum(for h <- [22, 23, 0, 1, 2, 3, 4, 5], do: Enum.at(counts, h))

      %{
        hours: counts,
        peak: hour12(peak),
        peakN: peak_n,
        quiet: hour12(quiet),
        quietN: quiet_n,
        nightPct: round_half_up(night / total * 100),
        bottles: total
      }
    end
  end

  defp clock24(_), do: nil

  # ------------------------------------------------------------------- sleep
  defp sleep_stretch(%{sleep_totals: %{sessions: n} = totals, sleep_by_week: weeks} = stats, ctx)
       when n >= 15 do
    today = ctx.today

    full =
      Enum.filter(weeks, fn w ->
        not Date.after?(Date.add(w.week, 7), today) and w.sessions >= 3
      end)

    if length(full) >= 3 do
      shown = Enum.take(full, -10)
      hours = Enum.map(shown, &round_to(&1.max_min / 60, 1))
      birth_week = Date.add(ctx.birth, -(Date.day_of_week(ctx.birth) - 1))
      longest = List.first(stats.sleep_longest)

      %{
        weekly: hours,
        weeklyLabels: Enum.map(shown, &"W#{div(Date.diff(&1.week, birth_week), 7) + 1}"),
        from: fmt(hd(hours), 1),
        to: fmt(List.last(hours), 1),
        totalDays: fmt(totals.total_min / 1440, 1),
        totalHours: round_half_up(totals.total_min / 60),
        longest: duration(totals.max_min),
        longestOn: longest && fmt_weekday_day(longest.day)
      }
    end
  end

  defp sleep_stretch(_, _), do: nil

  # --------------------------------------------------- shared moments
  # About the family's month, never about who did what.

  # The day with the most things logged.
  defp log_day(%{window_busiest_day: %{day: day, n: n}, window: %{entries: total}})
       when n >= 15 do
    %{
      count: n,
      day: fmt_weekday_day(day),
      average: round_half_up(total / 30),
      weekday: weekday(day)
    }
  end

  defp log_day(_stats), do: nil

  # The longest night-time stretch with nothing to log.
  defp quiet_night(%{window_quiet_night: %{from_local: from, to_local: to, mins: mins}})
       when mins >= 240 do
    %{
      duration: duration(mins),
      hours: round_to(mins / 60, 1),
      from: clock(from),
      to: clock(to),
      fromH: from.hour + from.minute / 60,
      toH: to.hour + to.minute / 60,
      night: fmt_day(NaiveDateTime.to_date(from))
    }
  end

  defp quiet_night(_stats), do: nil

  # A button, a voice assistant, an integration: whatever logged the most.
  defp how_we_log(%{window_via: [%{name: name, n: n} | _], window: %{entries: total}})
       when n >= 5 and total > 0 do
    %{
      name: pretty_name(name),
      count: n,
      pct: round_half_up(n / total * 100),
      total: total
    }
  end

  defp how_we_log(_stats), do: nil

  defp clock(%NaiveDateTime{hour: h, minute: min}) do
    "#{if(rem(h, 12) == 0, do: 12, else: rem(h, 12))}:#{String.pad_leading("#{min}", 2, "0")} #{if h < 12, do: "AM", else: "PM"}"
  end

  defp pretty_name(name) do
    name |> String.replace(["-", "_"], " ") |> String.trim() |> String.capitalize()
  end

  # ------------------------------------------------------------------ awards
  defp awards(stats, ctx, %Child{id: id}, m) do
    candidates =
      [
        award_bottle(stats),
        award_busiest(stats),
        award_sleep(stats),
        award_grower(ctx),
        award_vitamin(stats)
      ]
      |> Enum.reject(&is_nil/1)

    if length(candidates) >= 2 do
      picked =
        candidates
        |> Enum.sort_by(&:erlang.phash2({id, m, &1.title}))
        |> Enum.take(3)

      %{awards: picked}
    end
  end

  defp award_bottle(%{bottle_max: [%{ml: ml, day: day} | _]}) when ml >= 30,
    do: %{
      emoji: "🍼",
      title: "Biggest bottle",
      big: "#{round_half_up(ml)} ml",
      caption: "on #{fmt_day(day)}"
    }

  defp award_bottle(_), do: nil

  defp award_busiest(%{diaper_busiest_days: [%{day: day, n: n} | _]}) when n >= 8,
    do: %{
      emoji: "🧷",
      title: "Busiest day",
      big: "#{n} diapers",
      caption: "on #{fmt_weekday_day(day)}"
    }

  defp award_busiest(_), do: nil

  defp award_sleep(%{sleep_longest: [%{day: day, mins: mins} | _]}) when mins >= 120,
    do: %{emoji: "😴", title: "Longest snooze", big: duration(mins), caption: "on #{fmt_day(day)}"}

  defp award_sleep(_), do: nil

  defp award_grower(%{weight: %{recent: %{delta: delta}}}),
    do: %{emoji: "📈", title: "Fastest grower", big: delta, caption: "in the last month"}

  defp award_grower(_), do: nil

  defp award_vitamin(%{vitamin_d_drops: %{n: n}}) when n >= 10,
    do: %{emoji: "☀️", title: "Vitamin D champ", big: "#{n} drops", caption: "and counting"}

  defp award_vitamin(_), do: nil

  # --------------------------------------------------------------------- age
  defp age_units(%{today: today, birth: birth}) do
    days = Date.diff(today, birth)

    if days >= 7 do
      minutes = days * 1440

      %{
        days: days,
        hours: days * 24,
        minutes: minutes,
        heartbeatsM: fmt(minutes * @heart_bpm / 1_000_000, 1),
        blueyEpisodes: round_half_up(minutes / @bluey_minutes)
      }
    end
  end

  defp age_units(_), do: nil
end
