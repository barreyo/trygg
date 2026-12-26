defmodule TryggWeb.SimpleModeLiveTest do
  use TryggWeb.ConnCase

  import Phoenix.LiveViewTest
  import Trygg.AccountsFixtures
  import Trygg.FamiliesFixtures
  import Trygg.LogFixtures

  alias Trygg.{Families, Log}
  alias Trygg.Families.Child

  setup do
    %{owner_scope: owner, child: child, member: member, member_scope: scope} =
      shared_child_fixture(:simple)

    %{conn: log_in_user(build_conn(), member), owner: owner, child: child, scope: scope}
  end

  describe "Today in simple mode" do
    test "shows only the bottle, the diaper and sleep, with no tab bar or extras", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-feed")
      assert has_element?(lv, "#glance-diaper")
      assert has_element?(lv, "#glance-sleep")
      assert has_element?(lv, "#entries")

      for id <-
            ~w(#glance-breastfeeding #customize-home #bottom-nav #side-nav #today-devices #home-notices) do
        refute has_element?(lv, id)
      end

      refute render(lv) =~ "Log from earlier"
      refute render(lv) =~ "Full log"
    end

    test "the feed card only says when the last feed was", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert lv |> element("#glance-feed") |> render() =~ "No feeds yet"

      # Enough feeds in a short while to trip the cluster call-out for everyone else.
      for _ <- 1..4 do
        {:ok, _} = Log.create_entry(owner, child, :feeding, %{"data" => %{"amount_ml" => 90}})
      end

      html = lv |> element("#glance-feed") |> render()
      assert html =~ "just now"

      for text <- ["cluster", "feeds in 2h", "Next", "today", "Bottle ·"] do
        refute html =~ text
      end

      refute has_element?(lv, "#glance-feed .glance-pill")
    end

    test "the bottle and the diaper stay even when the child's Today is arranged without them",
         %{conn: conn, owner: owner, child: child} do
      {:ok, _} = Families.update_child(owner, child, %{tracked_types: [:sleep]})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-feed")
      assert has_element?(lv, "#glance-diaper")
      assert has_element?(lv, "#glance-sleep")
    end

    test "the cards have no visible titles, the emoji and the buttons say what they are", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      for id <- ~w(#glance-sleep #glance-feed #glance-diaper) do
        # Still there for screen readers, just not on screen.
        assert has_element?(lv, "#{id} .glance-label.sr-only")
      end

      {:ok, lv, _html} = live_loaded(log_in_user(build_conn(), owner.user), ~p"/c/#{child}")

      refute has_element?(lv, ".glance-label.sr-only")
    end

    test "sleep is the first card, ahead of the bottle and the diaper", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      ids =
        lv
        |> element("#glance-cards")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#glance-cards > div")
        |> Enum.map(&(&1 |> LazyHTML.attribute("id") |> List.first()))

      assert ids == ["glance-sleep", "glance-feed", "glance-diaper"]
    end

    test "times are in words, not abbreviations", %{conn: conn, owner: owner, child: child} do
      ago = fn minutes -> DateTime.add(DateTime.utc_now(), -minutes * 60, :second) end

      {:ok, _} =
        Log.create_entry(owner, child, :feeding, %{
          "started_at" => ago.(125),
          "data" => %{"amount_ml" => 90}
        })

      {:ok, _} =
        Log.create_entry(owner, child, :diaper, %{
          "started_at" => ago.(1),
          "data" => %{"kind" => "pee"}
        })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert lv |> element("#glance-feed") |> render() =~ "2 hours and 5 minutes ago"
      assert lv |> element("#glance-diaper") |> render() =~ "1 minute ago"

      {:ok, _} = Log.start_timer(owner, child, :sleep, %{"started_at" => ago.(60)})
      assert lv |> element("#glance-sleep") |> render() =~ "for 1 hour"
    end

    test "sleep only shows when the child's Today tracks it", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, _} = Families.update_child(owner, child, %{tracked_types: [:feeding, :diaper]})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-feed")
      refute has_element?(lv, "#glance-sleep")
    end

    test "the sleep card says awake or asleep, and enables only the button that applies", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      html = lv |> element("#glance-sleep") |> render()
      assert html =~ "Awake"
      refute html =~ "Asleep"
      assert has_element?(lv, "#glance-sleep [data-tone=base]")
      assert has_element?(lv, "#glance-sleep #log-sleep:not([disabled])", "Fell asleep")
      assert has_element?(lv, "#glance-sleep #stop-sleep[disabled]", "Woke up")

      {:ok, _} = Log.start_timer(owner, child, :sleep)

      html = lv |> element("#glance-sleep") |> render()
      assert html =~ "Asleep"
      assert html =~ "just now"
      refute html =~ "Awake"
      assert has_element?(lv, "#glance-sleep [data-tone=success]")
      assert has_element?(lv, "#glance-sleep #stop-sleep:not([disabled])", "Woke up")
      assert has_element?(lv, "#glance-sleep #log-sleep[disabled]", "Fell asleep")
    end

    test "the sleep card has no clock time, totals or editing", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      long_ago = DateTime.add(DateTime.utc_now(), -90 * 60, :second)
      {:ok, nap} = Log.start_timer(owner, child, :sleep, %{"started_at" => long_ago})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      html = lv |> element("#glance-sleep") |> render()
      assert html =~ "for 1 hour and 30 minutes"
      refute html =~ Child.local_clock(child, nap.started_at)
      refute html =~ "slept today"
      refute html =~ ~r/Nap|usual|since/
      refute has_element?(lv, "#glance-sleep .glance-pill")
      refute has_element?(lv, "#sleep-nudges")
      refute has_element?(lv, "#glance-sleep [phx-value-kind=sleep_start]")
      refute has_element?(lv, "#glance-sleep [phx-hook=Timer]")

      {:ok, _} = Log.stop_timer(owner, nap)
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      html = lv |> element("#glance-sleep") |> render()
      assert html =~ "Awake"
      assert html =~ "just now"
      refute html =~ "woke at"
    end

    test "the sleep card says when the next nap is likely, in words, while they're awake", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      child = woke_minutes_ago(owner, child, 20)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(
               lv,
               "#glance-sleep .glance-next",
               ~r/Next nap in (\d+ hours?( and \d+ minutes?)?|\d+ minutes?)\s*$/
             )

      refute has_element?(lv, "#glance-sleep .glance-pill")

      # Once they're asleep it is about waking up instead.
      {:ok, _} = Log.start_timer(owner, child, :sleep)
      assert has_element?(lv, "#glance-sleep #stop-sleep:not([disabled])")
      refute has_element?(lv, "#glance-sleep .glance-next", "Next nap")
      assert has_element?(lv, "#glance-sleep .glance-next", "Likely to wake up")
    end

    test "while asleep the card says roughly when they'll wake, in words", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      child = woke_minutes_ago(owner, child, 3 * 60)
      ago = fn minutes -> DateTime.add(DateTime.utc_now(:second), -minutes * 60, :second) end

      {:ok, nap} = Log.start_timer(owner, child, :sleep, %{"started_at" => ago.(20)})
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(
               lv,
               "#glance-sleep .glance-next",
               ~r/Likely to wake up in 10 minutes to 2 hours\s*$/
             )

      refute has_element?(lv, "#glance-sleep .glance-pill")

      # Longer than usual is never said: it could wake up any time.
      {:ok, _} = Log.stop_timer(owner, nap)
      {:ok, _} = Log.start_timer(owner, child, :sleep, %{"started_at" => ago.(130)})
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep .glance-next", "Likely to wake up any time now")
    end

    test "a nap that is due is any time now, never late", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      child = woke_minutes_ago(owner, child, 4 * 60)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-sleep .glance-next", "Next nap any time now")
      assert has_element?(lv, "#glance-sleep [data-tone=base]")
      refute has_element?(lv, "#glance-sleep .glance-pill")
    end

    test "there is no next nap before any sleep is logged", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-sleep")
      refute has_element?(lv, ".glance-next")
    end

    test "falling asleep and waking up are one tap each, as it happens", %{
      conn: conn,
      child: child,
      scope: scope
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#log-sleep") |> render_click()
      assert_push_event(lv, "log-splash", %{kind: "sleep_start", label: "Fell asleep"})

      assert [%{type: :sleep, ended_at: nil} = nap] = Log.running_timers(scope, child)
      assert DateTime.diff(DateTime.utc_now(), nap.started_at) < 5
      assert has_element?(lv, "#stop-sleep:not([disabled])")

      lv |> element("#stop-sleep") |> render_click()
      assert_push_event(lv, "log-splash", %{kind: "sleep_stop", label: "Woke up"})

      assert Log.running_timers(scope, child) == []
      assert [%{type: :sleep, ended_at: %DateTime{} = woke}] = Log.recent_entries(scope, child)
      assert DateTime.diff(DateTime.utc_now(), woke) < 5
      assert has_element?(lv, "#log-sleep:not([disabled])")
      refute has_element?(lv, "#sheet, #quick-sheet")
      refute has_element?(lv, "#take-back")
    end

    test "waking up when nobody is asleep does nothing", %{conn: conn, child: child, scope: scope} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      render_click(lv, "stop_sleep", %{})

      assert Log.recent_entries(scope, child) == []
      refute has_element?(lv, "#simple-error")
    end

    test "a sleep another caregiver starts or ends shows up live", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      {:ok, nap} = Log.start_timer(owner, child, :sleep)
      assert has_element?(lv, "#glance-sleep #stop-sleep:not([disabled])")

      {:ok, _} = Log.stop_timer(owner, nap)
      assert has_element?(lv, "#glance-sleep #log-sleep:not([disabled])")
    end

    test "the menu is down to the person's own pages", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#app-menu-preferences")
      assert has_element?(lv, "#app-menu-log-out")
      refute has_element?(lv, "#app-menu-sharing")
      refute has_element?(lv, "#app-menu-devices")
      refute has_element?(lv, "#app-menu-children")
    end

    test "the diaper card says when the last diaper was and what it was, nothing more", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert lv |> element("#glance-diaper") |> render() =~ "none yet"

      # A pee with no poo before it: everyone else gets "no poo yet" and the day's counts.
      {:ok, _} = Log.create_entry(owner, child, :diaper, %{"data" => %{"kind" => "pee"}})

      html = lv |> element("#glance-diaper") |> render()
      assert html =~ "just now"
      assert html =~ "Pee"
      refute html =~ "no poo yet"
      refute html =~ ~r/\d+ diapers?/

      # A pee after an earlier poo: no "poo Nh ago" either.
      {:ok, _} = Log.create_entry(owner, child, :diaper, %{"data" => %{"kind" => "poo"}})
      {:ok, _} = Log.create_entry(owner, child, :diaper, %{"data" => %{"kind" => "pee"}})

      html = lv |> element("#glance-diaper") |> render()
      refute html =~ ~r/\bago\b/
      refute html =~ ~r/\d+ diapers?/
      refute html =~ "none today"
    end

    test "nothing alerts: no health call-outs, banners, prompts or toasts", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      # Long enough without a wet diaper that everyone else gets a warning on the card.
      long_ago = DateTime.add(DateTime.utc_now(), -8 * 3600, :second)

      {:ok, _} =
        Log.create_entry(owner, child, :diaper, %{
          "started_at" => long_ago,
          "data" => %{"kind" => "poo"}
        })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      refute has_element?(lv, ".glance-pill")
      refute has_element?(lv, "#glance-diaper [data-tone=warning]")
      refute has_element?(lv, "#install-prompt")
      refute has_element?(lv, "#push-prompt")
      refute has_element?(lv, "#home-notices")

      # Logging is confirmed by the celebration, not a toast; a failure still says so.
      render_click(lv, "quick", %{"kind" => "diaper_pee"})
      refute has_element?(lv, "#flash-info")

      lv |> element("#log-bottle") |> render_click()
      lv |> form("#simple-bottle-form", entry: %{amount: "0"}) |> render_submit()
      assert has_element?(lv, "#simple-error")
    end

    test "a failure takes over the screen until it is acknowledged", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#simple-error")

      lv |> element("#log-bottle") |> render_click()
      lv |> form("#simple-bottle-form", entry: %{amount: "0"}) |> render_submit()

      # Not the fading toast everyone else gets: a dialog that waits for "OK".
      refute has_element?(lv, "#flash-error")
      assert has_element?(lv, "#simple-error[role=alertdialog] #simple-error-message")
      assert has_element?(lv, "#simple-error-ok")

      lv |> element("#simple-error-ok") |> render_click()
      refute has_element?(lv, "#simple-error")
    end

    test "the diaper logger is just pee and poo", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#log-diaper button[phx-value-kind=diaper_pee]")
      assert has_element?(lv, "#log-diaper button[phx-value-kind=diaper_poo]")
      refute has_element?(lv, "#log-diaper button[phx-value-kind=diaper_mixed]")
    end

    test "the page is marked for larger type, and others aren't", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "[data-simple-mode]")

      {:ok, lv, _html} = live_loaded(log_in_user(build_conn(), owner.user), ~p"/c/#{child}")
      refute has_element?(lv, "[data-simple-mode]")
      assert has_element?(lv, "#log-diaper button[phx-value-kind=diaper_mixed]")
    end

    test "a diaper logs with one tap, as it happens", %{conn: conn, child: child, scope: scope} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      render_click(lv, "quick", %{"kind" => "diaper_poo"})

      assert [%{type: :diaper, data: %{"kind" => "poo"}} = entry] =
               Log.recent_entries(scope, child)

      assert DateTime.diff(DateTime.utc_now(), entry.started_at) < 5
    end

    test "the cards only give a relative time, never a clock time", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      {:ok, entry} = Log.create_entry(owner, child, :feeding, %{"data" => %{"amount_ml" => 90}})
      {:ok, diaper} = Log.create_entry(owner, child, :diaper, %{"data" => %{"kind" => "pee"}})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      for {id, at} <- [{"#glance-feed", entry.started_at}, {"#glance-diaper", diaper.started_at}] do
        html = lv |> element(id) |> render()
        assert html =~ "just now"
        refute html =~ Child.local_clock(child, at)
      end
    end

    test "logging says what was logged in plain words, with no Undo", %{
      conn: conn,
      child: child,
      scope: scope
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#log-diaper button[phx-value-kind=diaper_poo]") |> render_click()
      assert_push_event(lv, "log-splash", %{kind: "diaper_poo", label: "Poo logged"})

      lv |> element("#log-bottle") |> render_click()
      lv |> form("#simple-bottle-form", entry: %{amount: "90"}) |> render_submit()
      assert_push_event(lv, "log-splash", %{kind: "bottle", label: "Bottle logged"})

      assert length(Log.recent_entries(scope, child)) == 2
      refute has_element?(lv, "#take-back")
      refute has_element?(lv, "#take-back-label")
    end

    test "others get the playful celebration", %{child: child, owner: owner} do
      {:ok, lv, _html} = live_loaded(log_in_user(build_conn(), owner.user), ~p"/c/#{child}")

      render_click(lv, "quick", %{"kind" => "diaper_pee"})

      assert_push_event(lv, "log-splash", payload)
      refute Map.has_key?(payload, :label)
      refute has_element?(lv, "#take-back")
    end

    test "the bottle sheet is just an amount, and saves it now", %{
      conn: conn,
      child: child,
      scope: scope
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#log-bottle") |> render_click()

      assert has_element?(lv, "#simple-bottle-form #bottle-amount[readonly]")
      assert has_element?(lv, "#simple-bottle-form button[data-bump^='-']")
      assert has_element?(lv, "#simple-bottle-form button[data-bump]:not([data-bump^='-'])")

      # Only the two ± buttons: no quick amounts, no reset.
      assert lv
             |> element("#simple-bottle-form")
             |> render()
             |> String.split("data-bump=")
             |> length() == 3

      refute has_element?(lv, "#simple-bottle-form #bottle-reset")
      refute has_element?(lv, "#simple-bottle-form input[type=datetime-local]")
      refute has_element?(lv, "#simple-bottle-form input[name='entry[note]']")
      refute has_element?(lv, "#simple-bottle-form select")
      refute has_element?(lv, "#simple-bottle-form input[type=file]")

      lv |> form("#simple-bottle-form", entry: %{amount: "90"}) |> render_submit()

      refute has_element?(lv, "#simple-bottle-form")
      assert [%{type: :feeding, data: data} = entry] = Log.recent_entries(scope, child)
      assert data["amount_ml"] == 90.0
      assert DateTime.diff(DateTime.utc_now(), entry.started_at) < 5
    end

    test "a bottle without an amount isn't saved", %{conn: conn, child: child, scope: scope} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#log-bottle") |> render_click()
      lv |> form("#simple-bottle-form", entry: %{amount: "0"}) |> render_submit()

      assert Log.recent_entries(scope, child) == []
    end

    test "the next bottle starts from the last one's amount and contents", %{
      conn: conn,
      owner: owner,
      child: child,
      scope: scope
    } do
      {:ok, _} =
        Log.create_entry(owner, child, :feeding, %{
          "data" => %{"amount_ml" => 120, "bottle_contents" => "expressed"}
        })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("#log-bottle") |> render_click()
      lv |> form("#simple-bottle-form") |> render_submit()

      assert [%{data: data}, _] = Log.recent_entries(scope, child)
      assert data["amount_ml"] == 120.0
      assert data["bottle_contents"] == "expressed"
    end

    test "recent is just the last few bottles: amount and time, nothing else", %{
      conn: conn,
      owner: owner,
      child: child
    } do
      for _ <- 1..4, do: Log.create_entry(owner, child, :diaper, %{"data" => %{"kind" => "pee"}})

      for ml <- [50, 60, 70, 80, 90, 100] do
        {:ok, _} = Log.create_entry(owner, child, :feeding, %{"data" => %{"amount_ml" => ml}})
      end

      {:ok, _} = Log.start_timer(owner, child, :sleep)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      rows =
        lv
        |> element("#entries")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[id^=entries-]")

      assert Enum.count(rows) == 5
      assert rows |> Enum.map(&LazyHTML.text/1) |> Enum.join(" ") =~ ~r/\b100 ml\b/
      refute render(lv) =~ "Pee diaper"
      refute has_element?(lv, "#entries [role=button]")
      refute has_element?(lv, "#entries img")

      # The time reads as large as the amount: no small, faded type.
      assert has_element?(lv, "#entries [id^=entries-] span.text-lg", ~r/\d:\d\d/)
      refute has_element?(lv, "#entries .text-sm, #entries .opacity-70")
    end

    test "a change by another caregiver shows up live", %{conn: conn, owner: owner, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      {:ok, _} = Log.create_entry(owner, child, :feeding, %{"data" => %{"amount_ml" => 75}})

      assert has_element?(lv, "#entries [id^=entries-]")
    end
  end

  describe "everything else is closed" do
    test "child pages other than Today send them back to it", %{conn: conn, child: child} do
      for path <- ~w(sleep log vitals reports caregivers devices sleep/plan) do
        assert {:error, {:redirect, %{to: to}}} = live(conn, "/c/#{child.id}/#{path}")
        assert to == ~p"/c/#{child}"
      end

      assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/children/#{child}/edit")
      assert to == ~p"/c/#{child}"
    end

    test "the reports PDF is forbidden", %{conn: conn, child: child} do
      conn = get(conn, ~p"/c/#{child}/reports.pdf")
      assert response(conn, 403)
    end
  end

  describe "changing role" do
    test "an owner moving a caregiver into simple mode switches their open screen", %{
      owner: owner,
      child: child
    } do
      caregiver = user_fixture()
      membership = membership_fixture(child, caregiver, :caregiver)
      conn = log_in_user(build_conn(), caregiver)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep")

      {:ok, _} = Families.update_member_role(owner, child, membership, :simple)

      assert_redirect(lv, ~p"/c/#{child}")
    end

    test "an owner can't be put in simple mode as the last owner", %{owner: owner, child: child} do
      [owner_membership] =
        owner |> Families.list_members(child) |> Enum.filter(&(&1.role == :owner))

      assert {:error, :last_owner} =
               Families.update_member_role(owner, child, owner_membership, :simple)
    end
  end

  # A two-month-old who woke from the night `minutes` ago, with their local clock
  # pinned to midday so it counts as this morning's wake-up at any time of day.
  defp woke_minutes_ago(owner, child, minutes) do
    {:ok, child} =
      Families.update_child(owner, child, %{
        birth_date: Date.add(Date.utc_today(), -60),
        timezone: midday_timezone()
      })

    woke = DateTime.add(DateTime.utc_now(:second), -minutes * 60, :second)

    entry_fixture(owner, child, %{
      :type => :sleep,
      "started_at" => DateTime.add(woke, -8 * 3600, :second),
      "ended_at" => woke
    })

    child
  end
end
