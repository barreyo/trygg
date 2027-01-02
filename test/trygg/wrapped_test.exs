defmodule Trygg.WrappedTest do
  use Trygg.DataCase, async: true

  import Ecto.Query
  import Trygg.FamiliesFixtures
  import Trygg.GrowthFixtures

  alias Trygg.Families
  alias Trygg.Repo
  alias Trygg.Wrapped
  alias Trygg.Wrapped.Report

  @birth ~D[2026-09-14]

  # Raw inserts: months of entries through `Log.create_entry/4` would be slow
  # and none of this is about logging.
  defp seed_entries(child, from, to, opts \\ []) do
    per_day = Keyword.get(opts, :per_day, 8)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    rows =
      for date <- Date.range(from, to), i <- 0..(per_day - 1) do
        at = DateTime.new!(date, Time.new!(6 + i * 2, 0, 0), "Etc/UTC")
        kind = if(i == 3, do: "poo", else: "pee")

        night = DateTime.new!(date, ~T[20:00:00], "Etc/UTC")
        night_mins = 240 + min(Date.diff(date, from), 240)

        [
          %{type: "diaper", data: %{"kind" => kind}, started_at: at},
          %{
            type: "feeding",
            data: %{"amount_ml" => 60 + Date.diff(date, from), "bottle_contents" => "formula"},
            started_at: at,
            ended_at: at
          }
        ] ++
          if(i == 0,
            do: [
              %{
                type: "sleep",
                data: %{},
                started_at: night,
                ended_at: DateTime.add(night, night_mins * 60, :second)
              }
            ],
            else: []
          )
      end

    rows =
      rows
      |> List.flatten()
      |> Enum.map(&Map.merge(&1, %{child_id: child.id, inserted_at: now, updated_at: now}))

    rows
    |> Enum.chunk_every(1000)
    |> Enum.each(&Repo.insert_all("log_entries", &1))
  end

  defp weigh(scope, child, date, grams),
    do: measurement_fixture(scope, child, %{"measured_on" => date, "weight_g" => grams})

  defp setup_child(attrs \\ %{}) do
    %{owner_scope: scope, child: child, member: member} = shared_child_fixture(:caregiver)
    {:ok, child} = Families.update_child(scope, child, Map.merge(%{birth_date: @birth}, attrs))

    seed_entries(child, @birth, ~D[2026-12-22])
    weigh(scope, child, @birth, 3100.0)
    weigh(scope, child, ~D[2026-10-14], 3965.0)
    weigh(scope, child, ~D[2026-11-14], 5185.0)
    weigh(scope, child, ~D[2026-12-09], 5920.0)

    %{scope: scope, child: child, member: member}
  end

  describe "due_month/2" do
    test "is the latest birthday that has passed, once it is past 09:00 local" do
      child = %Families.Child{birth_date: @birth, timezone: "Etc/UTC"}

      assert Wrapped.due_month(child, ~U[2026-10-13 23:00:00Z]) == 0
      assert Wrapped.due_month(child, ~U[2026-10-14 08:59:00Z]) == 0
      assert Wrapped.due_month(child, ~U[2026-10-14 09:00:00Z]) == 1
      assert Wrapped.due_month(child, ~U[2026-12-22 12:00:00Z]) == 3
      assert Wrapped.due_month(child, ~U[2026-12-14 08:00:00Z]) == 2
    end

    test "uses the child's own time zone" do
      child = %Families.Child{birth_date: @birth, timezone: "America/Los_Angeles"}

      # 16:30Z is 08:30 PST: not ready yet. 17:30Z is 09:30 PST.
      assert Wrapped.due_month(child, ~U[2026-12-14 16:30:00Z]) == 2
      assert Wrapped.due_month(child, ~U[2026-12-14 17:30:00Z]) == 3
    end

    test "clamps a month-end birthday to the last day of a shorter month" do
      child = %Families.Child{birth_date: ~D[2027-01-31], timezone: "Etc/UTC"}

      assert Wrapped.due_month(child, ~U[2027-02-27 12:00:00Z]) == 0
      assert Wrapped.due_month(child, ~U[2027-02-28 12:00:00Z]) == 1
    end

    test "stops after the last monthly recap" do
      child = %Families.Child{birth_date: @birth, timezone: "Etc/UTC"}
      assert Wrapped.due_month(child, ~U[2031-01-01 12:00:00Z]) == 24
    end
  end

  describe "ensure_reports/2" do
    test "backfills earlier months silently and announces the one that is due" do
      %{child: child} = setup_child()

      reports = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      assert Enum.map(reports, & &1.months) == [1, 2, 3]
      assert Enum.map(reports, & &1.silent) == [true, true, false]

      assert Enum.map(reports, & &1.local_date) == [
               ~D[2026-10-14],
               ~D[2026-11-14],
               ~D[2026-12-14]
             ]
    end

    test "is idempotent" do
      %{child: child} = setup_child()
      now = ~U[2026-12-14 15:00:00Z]

      assert length(Wrapped.ensure_reports(child, now)) == 3
      assert Wrapped.ensure_reports(child, now) == []
      assert Repo.aggregate(Report, :count) == 3
    end

    test "a late first run does not announce a stale recap" do
      %{child: child} = setup_child()

      reports = Wrapped.ensure_reports(child, ~U[2026-12-22 15:00:00Z])

      # The 3-month birthday was 8 days ago: kept as history, not announced.
      assert Enum.all?(reports, & &1.silent)
    end

    test "counts only what was logged by the birthday, however late the job runs" do
      %{child: child} = setup_child()

      [one | _] = Wrapped.ensure_reports(child, ~U[2026-12-22 15:00:00Z])

      # 30 days of 8 diapers/day (Sep 14 - Oct 13 + the day itself).
      assert one.data["diapers"]["total"] == 31 * 8
      assert one.data["ageTitle"] == "1 month"
      assert one.data["eyebrow"] =~ "ONE MONTH OLD"
    end

    test "scores last month's projections against what happened" do
      %{child: child} = setup_child()

      [one, two, three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      refute one.data["diapers"]["report"]

      card = three.data["diapers"]["report"]
      assert [milestone, pace, year] = card["rows"]
      assert hd(milestone) =~ "TH DIAPER"
      assert hd(pace) == "DAILY PACE"
      assert hd(year) == "FIRST YEAR"
      assert "report" in three.data["order"]

      # Each report carries the snapshot the next one is graded against.
      assert two.state["total"] == two.data["diapers"]["total"]
      assert three.state["months"] == 3
      assert is_map(two.state["milestone"])
    end

    test "builds the weight and feeding scenes from the logs" do
      %{child: child} = setup_child()

      three = child |> Wrapped.ensure_reports(~U[2026-12-14 15:00:00Z]) |> List.last()

      assert three.data["weight"]["now"] == "5.92"
      assert three.data["weight"]["start"] == "3.10"
      assert three.data["weight"]["gain"] == "+2.82 kg (+91%)"
      assert three.data["feeding"]["bottles"] > 100

      assert hd(three.data["order"]) == "intro"
      assert List.last(three.data["order"]) == "outro"
      assert "report" in three.data["order"]
    end

    test "leaves out scenes that have no data" do
      %{owner_scope: scope, child: child} = shared_child_fixture(:caregiver)
      {:ok, child} = Families.update_child(scope, child, %{birth_date: @birth})
      seed_entries(child, @birth, ~D[2026-10-14])

      [one] = Wrapped.ensure_reports(child, ~U[2026-10-14 15:00:00Z])

      refute one.silent
      assert one.data["weight"] == nil
      assert hd(one.data["order"]) == "intro"
      assert List.last(one.data["order"]) == "outro"
      refute Enum.any?(one.data["order"], &String.starts_with?(&1, "weight"))
    end

    test "a child with almost nothing logged gets a silent placeholder, once" do
      %{owner_scope: scope, child: child} = shared_child_fixture(:caregiver)
      {:ok, child} = Families.update_child(scope, child, %{birth_date: @birth})
      seed_entries(child, @birth, @birth, per_day: 2)

      assert [%{silent: true, data: data}] =
               Wrapped.ensure_reports(child, ~U[2026-10-14 15:00:00Z])

      assert data == %{}
      assert Wrapped.ensure_reports(child, ~U[2026-10-14 16:00:00Z]) == []
    end

    test "does nothing for a child that has no birth date" do
      assert Wrapped.ensure_reports(%Families.Child{birth_date: nil}, DateTime.utc_now()) == []
    end
  end

  describe "run/1" do
    setup do
      ctx = setup_child()
      # Sign-up/invite emails from the fixtures are not what these tests check.
      drain_emails()
      ctx
    end

    defp drain_emails(acc \\ []) do
      receive do
        {:email, email} -> drain_emails([email | acc])
      after
        0 -> Enum.reverse(acc)
      end
    end

    test "emails each owner and caregiver once, with a link to the video", %{
      child: child,
      scope: scope,
      member: member
    } do
      viewer = Trygg.AccountsFixtures.user_fixture()
      membership_fixture(child, viewer, :viewer)
      drain_emails()

      assert Wrapped.run(~U[2026-12-14 15:00:00Z]) >= 3

      emails = drain_emails()
      recipients = emails |> Enum.flat_map(& &1.to) |> Enum.map(&elem(&1, 1)) |> Enum.sort()

      assert recipients == Enum.sort([scope.user.email, member.email])
      refute viewer.email in recipients

      report = Repo.get_by!(Report, child_id: child.id, months: 3)
      assert [email | _] = emails
      assert email.subject =~ "3 months wrapped is ready"
      assert email.text_body =~ "/c/#{child.id}/wrapped/#{report.id}"
      assert Enum.sort(report.notified_user_ids) == Enum.sort([scope.user.id, member.id])

      # A second tick sends nothing more.
      assert Wrapped.run(~U[2026-12-14 16:00:00Z]) == 0
      assert drain_emails() == []
    end

    test "never emails for backfilled history" do
      assert Wrapped.run(~U[2026-12-22 15:00:00Z]) >= 1
      assert drain_emails() == []
    end
  end

  # The day after the reports below are announced, inside the card's window: the wall clock moves on.
  @card_now ~U[2026-12-15 12:00:00Z]

  describe "home_card/3 and dismiss/3" do
    test "shows the announced recap until the caregiver dismisses it" do
      %{scope: scope, child: child} = setup_child()
      [_, _, three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      assert %Report{id: id} = Wrapped.home_card(scope, child, @card_now)
      assert id == three.id

      :ok = Wrapped.dismiss(scope, child, three)
      assert Wrapped.home_card(scope, child, @card_now) == nil
    end

    test "dismissing is personal to the caregiver" do
      %{scope: scope, child: child, member: member} = setup_child()
      [_, _, three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      :ok = Wrapped.dismiss(scope, child, three)

      member_scope = Trygg.AccountsFixtures.user_scope_fixture(member)
      assert %Report{} = Wrapped.home_card(member_scope, child, @card_now)
    end

    test "never shows backfilled history, and stops after two weeks" do
      %{scope: scope, child: child} = setup_child()
      Wrapped.ensure_reports(child, ~U[2026-12-22 15:00:00Z])
      assert Wrapped.home_card(scope, child, @card_now) == nil

      Repo.delete_all(Report)
      Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])
      assert Wrapped.home_card(scope, child, ~U[2026-12-30 12:00:00Z]) == nil
    end
  end

  describe "achievements, comparison, voice" do
    test "achievements carry over: each month celebrates only what is new" do
      %{child: child} = setup_child()
      [one, two, three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      ids = fn r -> Enum.map(r.data["scenes"]["trophies"]["items"], & &1["id"]) end

      assert "diapers_100" in ids.(one)
      assert two.data["scenes"]["trophies"]
      assert MapSet.disjoint?(MapSet.new(ids.(one)), MapSet.new(ids.(two)))

      assert map_size(three.state["achievements"]) >= map_size(two.state["achievements"])
      assert map_size(two.state["achievements"]) > map_size(one.state["achievements"])
      assert "trophies" in two.data["order"]
    end

    test "later months compare against the one before; the first has nothing to compare" do
      %{child: child} = setup_child()
      [one, two, _three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      refute Map.has_key?(one.data["scenes"], "compare")
      assert %{"rows" => [_, _ | _]} = two.data["scenes"]["compare"]
      assert "compare" in two.data["order"]
    end

    test "the narrator rotates and fills in captions, season and sign-off" do
      %{child: child} = setup_child()
      [one, two, three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      assert Enum.map([one, two, three], & &1.data["voice"]) == ~w(plain sports nature)
      assert two.data["captions"]["diapers"] == "LIVE: THE DIAPER COUNT"
      assert one.data["captions"] == %{}
      assert three.data["signoff"] == "A whole season done"
      assert one.data["season"]["id"] == "autumn"
    end
  end

  describe "existing children" do
    test "missing?/2 and run_for/2 fill in recaps a child should already have" do
      %{child: child} = setup_child()
      now = ~U[2026-12-22 15:00:00Z]

      assert Wrapped.missing?(child, now)
      assert Wrapped.run_for(child.id, now) == 3
      refute Wrapped.missing?(child, now)
      assert Wrapped.run_for(child.id, now) == 0
    end

    test "list_reports/2 includes the silent earlier months but not placeholders" do
      %{scope: scope, child: child} = setup_child()
      Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      assert Enum.map(Wrapped.list_reports(scope, child), & &1.months) == [3, 2, 1]

      assert %Report{months: 1, silent: true} =
               Wrapped.get_report!(
                 scope,
                 child,
                 hd(Repo.all(from r in Report, where: r.months == 1, select: r.id))
               )
    end

    test "a child without a birth date is never missing anything" do
      refute Wrapped.missing?(%Families.Child{birth_date: nil}, ~U[2026-12-22 15:00:00Z])
    end
  end

  describe "variety" do
    test "each month plays a different set of scenes, in a different theme" do
      %{child: child} = setup_child()
      [one, two, three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      middle = fn r -> r.data["order"] -- ~w(intro outro) end
      assert middle.(one) != middle.(two)
      assert middle.(two) != middle.(three)
      assert Enum.uniq([one, two, three] |> Enum.map(& &1.data["theme"])) |> length() == 3

      # a month avoids repeating what the one before it showed, when it can
      shared = MapSet.intersection(MapSet.new(middle.(two)), MapSet.new(middle.(three)))
      assert MapSet.size(shared) < length(middle.(three))
    end

    test "is deterministic: rebuilding gives the same recap" do
      %{child: child} = setup_child()
      [_, _, three] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      Repo.delete_all(Report)
      [_, _, again] = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      assert again.data["order"] == three.data["order"]
      assert again.data["scenes"] == three.data["scenes"]
    end

    test "every scene in the playlist has its data" do
      %{child: child} = setup_child()
      reports = Wrapped.ensure_reports(child, ~U[2026-12-14 15:00:00Z])

      spotlight = ~w(diaperTower busiestDay butter milkBath clock24 sleepStretch awards ageUnits)

      for r <- reports, id <- r.data["order"], id in spotlight do
        assert is_map(r.data["scenes"][id]), "#{id} missing in month #{r.months}"
      end

      assert Enum.any?(reports, fn r -> Enum.any?(r.data["order"], &(&1 in spotlight)) end)
    end
  end

  describe "the birthday edition" do
    setup do
      %{owner_scope: scope, child: child} = shared_child_fixture(:caregiver)
      birth = ~D[2025-12-01]
      {:ok, child} = Families.update_child(scope, child, %{birth_date: birth})
      seed_entries(child, birth, ~D[2026-12-22], per_day: 6)
      weigh(scope, child, birth, 3200.0)
      weigh(scope, child, ~D[2026-03-01], 6000.0)
      weigh(scope, child, ~D[2026-06-01], 8000.0)
      weigh(scope, child, ~D[2026-12-01], 10_000.0)

      reports = Wrapped.ensure_reports(child, ~U[2026-12-05 15:00:00Z])
      %{scope: scope, child: child, reports: reports}
    end

    test "the 12th month is a year in review built from every earlier recap", %{
      reports: reports
    } do
      assert Enum.map(reports, & &1.months) == Enum.to_list(1..12)
      year = List.last(reports)
      scenes = year.data["scenes"]

      assert year.data["edition"] == "year"
      assert year.data["ageTitle"] == "1 year"
      assert year.data["transition"] == "mix"
      assert year.data["theme"] == 6
      assert hd(year.data["order"]) == "yearIntro"
      assert List.last(year.data["order"]) == "yearOutro"
      refute year.silent

      months = scenes["yearMonths"]
      assert length(months["columns"]) == 12
      assert Enum.all?(months["columns"], & &1["diapers"])

      assert Enum.sum(Enum.map(months["columns"], & &1["diapers"])) ==
               year.data["diapers"]["total"]

      assert scenes["yearGrowth"]["times"] == "3.1"
      assert scenes["yearGrowth"]["doubled"]
      assert length(scenes["yearChapters"]["cards"]) == 12

      # weight is read off the weigh-ins around each birthday, not repeated
      kgs = months["columns"] |> Enum.map(& &1["kg"]) |> Enum.reject(&is_nil/1)
      assert length(kgs) >= 8
      assert kgs == Enum.sort(Enum.uniq(kgs))

      refute Enum.at(reports, 5).data["edition"] == "year"
    end

    test "a recap near a holiday carries it, dated by the birthday itself", %{
      reports: [one | _] = reports
    } do
      # one month after Dec 1 is Jan 1
      assert one.local_date == ~D[2026-01-01]
      assert one.data["holiday"]["id"] == "newyear"
      assert one.data["eyebrow"] =~ "JAN 1, 2026"
      assert List.last(reports).data["holiday"] == nil
    end

    test "the year edition stays on Home longer than a normal month", %{
      scope: scope,
      child: child
    } do
      # 19 days after the birthday: a normal recap would be gone after 14.
      assert %Report{months: 12} = Wrapped.home_card(scope, child, ~U[2026-12-20 12:00:00Z])
      assert is_nil(Wrapped.home_card(scope, child, ~U[2027-01-05 12:00:00Z]))
    end
  end
end
