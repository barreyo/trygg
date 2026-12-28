defmodule TryggWeb.DashboardLiveTest do
  use TryggWeb.ConnCase

  import Phoenix.LiveViewTest
  import Trygg.AccountsFixtures
  import Trygg.FamiliesFixtures

  alias Trygg.{Families, Log}

  describe "auth boundary" do
    test "GET / redirects anonymous users to log in", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live_loaded(conn, ~p"/")
    end

    test "a non-member is bounced from a child dashboard", %{conn: conn} do
      child = child_fixture()
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      assert {:error, {:redirect, %{to: "/", flash: %{"error" => msg}}}} =
               live(conn, ~p"/c/#{child}")

      assert msg =~ "hasn't been shared with you"
    end
  end

  describe "onboarding" do
    setup :register_and_log_in_user

    test "/ sends a user with no children to add one", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/children/new"}}} = live_loaded(conn, ~p"/")
    end

    test "/ opens the first child for a user who has one", %{conn: conn, scope: scope} do
      child = child_fixture(scope)
      assert {:error, {:live_redirect, %{to: path}}} = live_loaded(conn, ~p"/")
      assert path == ~p"/c/#{child}"
    end

    test "/ reopens the child the caregiver was last looking at", %{conn: conn, scope: scope} do
      ada = child_fixture(scope, %{name: "Ada"})
      ollie = child_fixture(scope, %{name: "Ollie"})

      for pick <- [ollie, ada, ollie] do
        {:ok, _lv, _html} = live_loaded(conn, ~p"/c/#{pick}")
        assert {:error, {:live_redirect, %{to: path}}} = live_loaded(conn, ~p"/")
        assert path == ~p"/c/#{pick}"
      end
    end

    test "/ falls back to the newest child when the remembered one is gone", %{
      conn: conn,
      scope: scope
    } do
      gone = child_fixture(scope, %{name: "Gone"})
      keeper = child_fixture(scope, %{name: "Keeper"})

      {:ok, _lv, _html} = live_loaded(conn, ~p"/c/#{gone}")
      {:ok, _} = Families.delete_child(scope, gone)

      assert {:error, {:live_redirect, %{to: path}}} = live_loaded(conn, ~p"/")
      assert path == ~p"/c/#{keeper}"
    end
  end

  describe "header menu" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "opens children management from the dashboard", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#app-menu")
      assert has_element?(lv, "#app-menu-children", "Children")
      assert has_element?(lv, "#app-menu-preferences", "Preferences")

      {:ok, children_lv, _html} =
        lv
        |> element("#app-menu-children")
        |> render_click()
        |> follow_redirect(conn, ~p"/children")

      assert await_load(children_lv) =~ child.name
    end

    test "opens preferences from the dashboard", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      {:ok, _prefs_lv, html} =
        lv
        |> element("#app-menu-preferences")
        |> render_click()
        |> follow_redirect(conn, ~p"/preferences")

      assert html =~ "Measurement units"
    end

    test "carries the account-level actions", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#app-menu-account[href='/users/settings']", "Account")
      assert has_element?(lv, "#app-menu-log-out[data-method=delete]", "Log out")
    end

    test "lets an owner edit the child and manage sharing", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#app-menu-sharing[href='#{~p"/c/#{child}/caregivers"}']")

      {:ok, _edit_lv, html} =
        lv
        |> element("#app-menu-edit-child")
        |> render_click()
        |> follow_redirect(conn, ~p"/children/#{child}/edit")

      assert html =~ "Edit #{child.name}"
    end

    test "hides editing from non-owners", %{conn: conn} do
      %{child: child, member: member} = shared_child_fixture(:caregiver)
      conn = log_in_user(conn, member)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#app-menu-sharing")
      refute has_element?(lv, "#app-menu-edit-child")
    end
  end

  describe "bottom tab bar" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "shows the child's tabs on child pages", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#bottom-nav a[href='#{~p"/c/#{child}"}']", "Today")
      assert has_element?(lv, "#bottom-nav a[href='#{~p"/c/#{child}/sleep"}']", "Sleep")
      refute has_element?(lv, "#bottom-nav a[href='#{~p"/c/#{child}/log"}']")
      assert has_element?(lv, "#bottom-nav a[href='#{~p"/c/#{child}/vitals"}']", "Vitals")
      assert has_element?(lv, "#bottom-nav a[href='#{~p"/c/#{child}/reports"}']", "Reports")
    end

    test "the full log is reached from Today, not from a tab", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "a[href='#{~p"/c/#{child}/log"}']", "Full log")

      {:ok, log, _html} = live_loaded(conn, ~p"/c/#{child}/log")

      assert has_element?(
               log,
               "#bottom-nav a[aria-current=page][href='#{~p"/c/#{child}"}']",
               "Today"
             )

      assert has_element?(log, "header a[aria-label=Back][href='#{~p"/c/#{child}"}']")
    end

    test "has a desktop sidebar with the same tabs, marking the current one", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}/vitals")

      assert has_element?(lv, "#side-nav a[href='#{~p"/c/#{child}"}']", "Today")
      refute has_element?(lv, "#side-nav a[href='#{~p"/c/#{child}/log"}']")
      assert has_element?(lv, "#side-nav a[href='#{~p"/c/#{child}/reports"}']", "Reports")

      assert has_element?(
               lv,
               "#side-nav a[aria-current=page][href='#{~p"/c/#{child}/vitals"}']",
               "Vitals"
             )
    end

    test "is replaced by a back arrow on account-level pages", %{conn: conn} do
      for path <- [~p"/preferences", ~p"/children", ~p"/users/settings"] do
        {:ok, lv, _html} = live_loaded(conn, path)

        refute has_element?(lv, "#bottom-nav")
        refute has_element?(lv, "#side-nav")
        assert has_element?(lv, "header a[aria-label=Back][href='/']")
        assert has_element?(lv, "#app-menu")
      end
    end
  end

  describe "child switcher" do
    setup :register_and_log_in_user

    test "is hidden when the user has only one child", %{conn: conn, scope: scope} do
      child = child_fixture(scope)
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      refute has_element?(lv, "#child-switcher")
      assert has_element?(lv, "header", child.name)
    end

    test "names every child, marks the current one, and switches", %{conn: conn, scope: scope} do
      ada = child_fixture(scope, %{name: "Ada"})
      ollie = child_fixture(scope, %{name: "Ollie"})
      {:ok, lv, html} = live_loaded(conn, ~p"/c/#{ada}")

      assert has_element?(lv, "#child-switcher-trigger", "Ada")
      assert html =~ "Switch child, currently Ada"
      assert has_element?(lv, "#child-switcher-#{ada.id}[aria-current=page]", "Ada")
      assert has_element?(lv, "#child-switcher-#{ollie.id}", "Ollie")
      refute has_element?(lv, "#child-switcher-#{ollie.id}[aria-current=page]")

      {:ok, switched, switched_html} =
        lv
        |> element("#child-switcher-#{ollie.id}")
        |> render_click()
        |> follow_redirect(conn, ~p"/c/#{ollie}")

      assert has_element?(switched, "#child-switcher-trigger", "Ollie")
      assert switched_html =~ "Switch child, currently Ollie"
      assert has_element?(switched, "#child-switcher-#{ollie.id}[aria-current=page]")
    end
  end

  describe "logging" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "a one-tap diaper button records an entry", %{conn: conn, scope: scope, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element(~s(button[phx-value-kind="diaper_pee"])) |> render_click()

      assert render(lv) =~ "Pee diaper"
      assert [%{type: :diaper}] = Log.list_entries(scope, child)
    end

    test "the diaper card shows how long ago the last poo was", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      ago = fn hours -> DateTime.add(DateTime.utc_now(), -hours * 3600, :second) end

      for {kind, hours} <- [{"poo", 5}, {"pee", 1}] do
        Trygg.LogFixtures.entry_fixture(scope, child, %{
          "started_at" => ago.(hours),
          "data" => %{"kind" => kind}
        })
      end

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert lv |> element("#glance-diaper") |> render() =~ "💩 5h ago"
    end

    test "the diaper card says so when there has been no poo yet", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      Trygg.LogFixtures.entry_fixture(scope, child, %{"data" => %{"kind" => "pee"}})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert lv |> element("#glance-diaper") |> render() =~ "no poo yet"
    end

    test "a past diaper can be logged through the sheet", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log from earlier") |> render_click()
      lv |> element(~s(button[phx-value-kind="diaper_past"])) |> render_click()

      earlier =
        DateTime.utc_now()
        |> DateTime.add(-2 * 3600, :second)
        |> Calendar.strftime("%Y-%m-%dT%H:%M")

      lv
      |> form("#diaper-form", entry: %{kind: "poo", started_at: earlier, note: "at grandma's"})
      |> render_submit()

      assert [%{type: :diaper, data: %{"kind" => "poo"}, note: "at grandma's"} = entry] =
               Log.list_entries(scope, child)

      assert DateTime.diff(DateTime.utc_now(), entry.started_at, :second) > 3600
      assert render(lv) =~ "Poo diaper"
    end

    test "the past diaper sheet has quick time chips that run without the server", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log from earlier") |> render_click()
      lv |> element(~s(button[phx-value-kind="diaper_past"])) |> render_click()

      assert has_element?(lv, ~s(#diaper-form[phx-hook="SheetControls"][data-timezone]))

      assert has_element?(
               lv,
               ~s|#diaper-form button[data-nudge-field="started_at"][data-nudge-by="-15"]:not([phx-click])|
             )
    end

    test "a future diaper time is rejected", %{conn: conn, scope: scope, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log from earlier") |> render_click()
      lv |> element(~s(button[phx-value-kind="diaper_past"])) |> render_click()

      later =
        DateTime.utc_now()
        |> DateTime.add(3600, :second)
        |> Calendar.strftime("%Y-%m-%dT%H:%M")

      html =
        lv
        |> form("#diaper-form", entry: %{kind: "pee", started_at: later, note: ""})
        |> render_submit()

      assert html =~ "in the future"
      assert Log.list_entries(scope, child) == []
    end

    test "logging a bottle through the sheet records a feed", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log a bottle") |> render_click()

      lv
      |> form("#bottle-form", entry: %{amount: "90", bottle_contents: "formula"})
      |> render_submit()

      assert [
               %{type: :feeding, data: %{"amount_ml" => 90.0, "bottle_contents" => "formula"}} =
                 feed
             ] =
               Log.list_entries(scope, child)

      assert feed.ended_at == feed.started_at
      assert render(lv) =~ "Bottle"
      assert render(lv) =~ "90 ml"
    end

    test "an exact small amount can be typed directly into the bottle sheet", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log a bottle") |> render_click()

      lv
      |> form("#bottle-form", entry: %{amount: "28", bottle_contents: "formula"})
      |> render_submit()

      assert [%{type: :feeding, data: %{"amount_ml" => 28.0, "bottle_contents" => "formula"}}] =
               Log.list_entries(scope, child)
    end

    test "the bottle steppers and presets adjust the amount without the server", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log a bottle") |> render_click()

      assert has_element?(lv, ~s(#bottle-form[phx-hook="SheetControls"]))
      assert has_element?(lv, ~s|#bottle-form button[data-bump="5"]:not([phx-click])|)
      assert has_element?(lv, ~s|#bottle-form button[data-bump="-5"]:not([phx-click])|)
      assert has_element?(lv, ~s|#bottle-form button[data-bump="60"]:not([phx-click])|)
      assert has_element?(lv, "#bottle-reset[data-amount-reset]:not([phx-click])")
      assert has_element?(lv, "input#bottle-amount[data-client-owned]")
    end

    test "a bottle can be back-dated through the sheet", %{conn: conn, scope: scope, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log a bottle") |> render_click()

      earlier =
        DateTime.utc_now()
        |> DateTime.add(-90 * 60, :second)
        |> Calendar.strftime("%Y-%m-%dT%H:%M")

      lv
      |> form("#bottle-form",
        entry: %{bottle_contents: "formula", at: earlier, note: "sleepy feed"}
      )
      |> render_submit()

      assert [%{type: :feeding, note: "sleepy feed"} = feed] = Log.list_entries(scope, child)
      assert feed.ended_at == feed.started_at
      assert DateTime.diff(DateTime.utc_now(), feed.started_at, :second) > 3600
    end

    test "a future bottle time is rejected", %{conn: conn, scope: scope, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log a bottle") |> render_click()

      later =
        DateTime.utc_now()
        |> DateTime.add(3600, :second)
        |> Calendar.strftime("%Y-%m-%dT%H:%M")

      html =
        lv
        |> form("#bottle-form", entry: %{bottle_contents: "formula", at: later})
        |> render_submit()

      assert html =~ "in the future"
      assert Log.list_entries(scope, child) == []
    end

    test "the bottle sheet pre-fills the last feed's amount", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      Trygg.LogFixtures.entry_fixture(scope, child, %{
        :type => :feeding,
        "data" => %{"bottle_contents" => "expressed", "amount_ml" => 120}
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      html = lv |> element("button", "Log a bottle") |> render_click()
      assert html =~ "120"

      # saving without touching the amount reuses it
      lv |> form("#bottle-form", entry: %{}) |> render_submit()

      assert [%{data: %{"amount_ml" => 120.0}}, _older] = Log.list_entries(scope, child)
    end

    test "the feed card and bottle sheet say how big the next bottle is likely to be", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      Trygg.LogFixtures.feed_days(scope, child, 3, every_hours: 3, last_hours_ago: 2, ml: 118)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-feed", "about 120 ml")

      lv |> element("button", "Log a bottle") |> render_click()
      assert has_element?(lv, "#feed-size-hint[data-source=usual] #feed-size-amount", "120 ml")
      assert has_element?(lv, ~s|#feed-size-use[data-amount-set="120"]:not([phx-click])|)
      assert has_element?(lv, "#feed-size-day", "so far today")

      # It is only offered: the amount still starts from the last bottle.
      assert has_element?(lv, ~s|#bottle-amount[value="118"]|)
    end

    test "no bottle size hint while they've just eaten or with nothing to go on", %{
      conn: conn,
      scope: scope
    } do
      child = child_fixture(scope, %{birth_date: nil})
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("button", "Log a bottle") |> render_click()
      refute has_element?(lv, "#feed-size-hint")

      Trygg.LogFixtures.feed_days(scope, child, 3, every_hours: 3, last_hours_ago: 0.2)
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("button", "Log a bottle") |> render_click()
      refute has_element?(lv, "#feed-size-hint")
    end

    test "one tap starts a sleep timer; Stop asks for an end time and note", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Start sleep") |> render_click()
      assert [%{type: :sleep, ended_at: nil}] = Log.running_timers(scope, child)
      assert render(lv) =~ "Sleeping"

      lv |> element("button", "Stop") |> render_click()
      html = render(lv)
      assert html =~ "How did they sleep?"
      assert html =~ "Woke up at"

      lv
      |> form("#sleep-form", sleep: %{note: "slept great"})
      |> render_submit()

      assert [%{type: :sleep, ended_at: %DateTime{}, note: "slept great"}] =
               Log.list_entries(scope, child)

      assert Log.running_timers(scope, child) == []
    end

    test "breastfeeding starts and stops with a selected pattern", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, child} = Families.update_tracked_types(scope, child, [:breastfeeding])
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#start-breastfeeding") |> render_click()
      assert_push_event(lv, "log-splash", %{kind: "breastfeeding_start"})
      assert [%{type: :breastfeeding, ended_at: nil}] = Log.running_timers(scope, child)
      assert has_element?(lv, "#stop-breastfeeding")

      lv |> element("#stop-breastfeeding") |> render_click()
      assert has_element?(lv, "#breastfeeding-form")
      assert_push_event(lv, "offline:snapshot", _snapshot)

      lv
      |> form("#breastfeeding-form", breastfeeding: %{pattern: "barely"})
      |> render_submit()

      assert_push_event(lv, "log-splash", %{kind: "breastfeeding_stop"})

      assert [%{type: :breastfeeding, data: %{"pattern" => "barely"}, ended_at: %DateTime{}}] =
               Log.list_entries(scope, child)

      assert Log.running_timers(scope, child) == []
    end

    test "the recent list shows a gentle \"Sleeping\" state while a nap is running", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("button", "Start sleep") |> render_click()

      html = render(lv)
      assert html =~ "Sleeping"
      assert html =~ ~s(class="snooze")
      refute html =~ "Sleep · running"

      lv |> element("button", "Stop") |> render_click()
      lv |> form("#sleep-form", sleep: %{}) |> render_submit()

      refute render(lv) =~ ~s(class="snooze")
      assert render(lv) =~ "Slept"
    end

    test "nudging the start moves a running timer's start time back", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("button", "Start sleep") |> render_click()

      [nap] = Log.running_timers(scope, child)
      lv |> element(~s(button[phx-value-by="-15"])) |> render_click()

      [moved] = Log.running_timers(scope, child)
      assert DateTime.diff(nap.started_at, moved.started_at, :second) in 895..905
      assert moved.ended_at == nil
    end

    test "Edit start lets you set a past start time for a running timer", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("button", "Start sleep") |> render_click()

      past = DateTime.utc_now() |> DateTime.add(-2, :hour) |> Calendar.strftime("%Y-%m-%dT%H:%M")

      lv |> element("#sleep-nudges button[aria-label=\"Edit start time\"]") |> render_click()
      lv |> form("#sleep-form", sleep: %{started_at: past}) |> render_submit()

      [nap] = Log.running_timers(scope, child)
      assert DateTime.diff(DateTime.utc_now(), nap.started_at, :second) in 7000..7300
    end

    test "Log a past sleep records a completed range retroactively", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      now = DateTime.utc_now()
      started = now |> DateTime.add(-90, :minute) |> Calendar.strftime("%Y-%m-%dT%H:%M")
      ended = now |> DateTime.add(-15, :minute) |> Calendar.strftime("%Y-%m-%dT%H:%M")

      lv |> element("button", "Log from earlier") |> render_click()
      lv |> element(~s(button[phx-value-kind="sleep_past"])) |> render_click()

      lv
      |> form("#sleep-form",
        sleep: %{started_at: started, ended_at: ended, note: "in the carrier"}
      )
      |> render_submit()

      assert [%{type: :sleep, ended_at: %DateTime{}, note: "in the carrier"} = nap] =
               Log.list_entries(scope, child)

      assert DateTime.diff(nap.ended_at, nap.started_at, :second) in 4400..4600
      assert Log.running_timers(scope, child) == []
    end

    test "the past sleep sheet has quick time chips for start and end", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log from earlier") |> render_click()
      lv |> element(~s(button[phx-value-kind="sleep_past"])) |> render_click()

      assert has_element?(lv, ~s(#sleep-form[phx-hook="SheetControls"][data-timezone]))

      for {field, by} <- [{"started_at", "-30"}, {"ended_at", "-5"}] do
        assert has_element?(
                 lv,
                 ~s|#sleep-form button[data-nudge-field="#{field}"][data-nudge-by="#{by}"]:not([phx-click])|
               )
      end
    end

    test "a past sleep with the end before the start is rejected", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      now = DateTime.utc_now()
      started = now |> Calendar.strftime("%Y-%m-%dT%H:%M")
      ended = now |> DateTime.add(-30, :minute) |> Calendar.strftime("%Y-%m-%dT%H:%M")

      lv |> element("button", "Log from earlier") |> render_click()
      lv |> element(~s(button[phx-value-kind="sleep_past"])) |> render_click()

      html =
        lv
        |> form("#sleep-form", sleep: %{started_at: started, ended_at: ended})
        |> render_submit()

      assert html =~ "Finish time must be after the start time."
    end

    test "a running sleep timer is visible to another caregiver and survives a reconnect", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      # caregiver A (the connected LV) starts a nap
      {:ok, lv_a, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv_a |> element("button", "Start sleep") |> render_click()

      # caregiver B opens the dashboard fresh (as if returning after closing the app)
      other = user_fixture()
      membership_fixture(child, other, :caregiver)
      conn_b = log_in_user(Phoenix.ConnTest.build_conn(), other)

      {:ok, lv_b, html_b} = live_loaded(conn_b, ~p"/c/#{child}")
      assert html_b =~ "Asleep"
      assert html_b =~ ~s(phx-hook="Timer")

      # while asleep the sleep card gets its drifting Zzz and the success tone
      assert has_element?(lv_b, "#glance-sleep .glance-card[data-tone='success'] .glance-snooze")

      # and it's the same server-side timer, not a new one
      assert [%{type: :sleep, ended_at: nil}] = Log.running_timers(scope, child)
    end

    test "tapping a recent entry opens it for editing", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      entry = Trygg.LogFixtures.entry_fixture(scope, child, type: :diaper)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()

      assert has_element?(lv, "#edit-entry-form")

      lv
      |> form("#edit-entry-form", entry: %{note: "leaked"})
      |> render_submit()

      assert Log.get_entry!(scope, entry.id).note == "leaked"
      refute has_element?(lv, "#edit-entry-form")
    end

    test "deleting from recent removes the entry", %{conn: conn, scope: scope, child: child} do
      entry = Trygg.LogFixtures.entry_fixture(scope, child, type: :diaper)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()
      lv |> element("#edit-entry-delete") |> render_click()

      assert Log.list_entries(scope, child) == []
      refute has_element?(lv, "#edit-entry-form")
    end

    test "a deleted entry can be undone from the toast", %{conn: conn, scope: scope, child: child} do
      entry = Trygg.LogFixtures.entry_fixture(scope, child, type: :diaper)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()
      lv |> element("#edit-entry-delete") |> render_click()
      assert has_element?(lv, "#undo-delete")

      lv |> element("#undo-delete") |> render_click()

      assert [%{id: id}] = Log.list_entries(scope, child)
      assert id == entry.id
      assert has_element?(lv, ~s([id$="#{entry.id}"]))
    end

    test "an entry logged by another caregiver appears live", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      other = user_fixture()
      membership_fixture(child, other, :caregiver)
      other_scope = Trygg.Accounts.Scope.for_user(other)

      {:ok, _} =
        Log.create_entry(other_scope, child, :feeding, %{
          "data" => %{"amount_ml" => 90, "bottle_contents" => "formula"}
        })

      html = render(lv)
      assert html =~ "Bottle"
      assert html =~ "90 ml"
    end
  end

  describe "log splash" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "each one-tap diaper button plays its own splash", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      for kind <- ~w(pee poo mixed) do
        lv |> element(~s(button[phx-value-kind="diaper_#{kind}"])) |> render_click()
        assert_push_event(lv, "log-splash", %{kind: "diaper_" <> ^kind})
      end
    end

    test "the one-tap buttons lock the screen before the server answers", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, ~s(button[phx-value-kind="diaper_pee"][data-splash-lock]))
      assert has_element?(lv, "#log-sleep[data-splash-lock]")
    end

    test "starting and ending a sleep play the moon and the sunrise", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Start sleep") |> render_click()
      assert_push_event(lv, "log-splash", %{kind: "sleep_start"})

      lv |> element("button", "Stop") |> render_click()
      lv |> form("#sleep-form", sleep: %{}) |> render_submit()
      assert_push_event(lv, "log-splash", %{kind: "sleep_stop"})
    end

    test "a bottle saved through the sheet plays the bottle splash", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log a bottle") |> render_click()
      lv |> form("#bottle-form", entry: %{bottle_contents: "formula"}) |> render_submit()

      assert_push_event(lv, "log-splash", %{kind: "bottle"})
    end

    test "a past diaper saved through the sheet plays that kind's splash", %{
      conn: conn,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log from earlier") |> render_click()
      lv |> element(~s(button[phx-value-kind="diaper_past"])) |> render_click()
      lv |> form("#diaper-form", entry: %{kind: "poo", note: ""}) |> render_submit()

      assert_push_event(lv, "log-splash", %{kind: "diaper_poo"})
    end

    test "a save that fails plays nothing", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      later =
        DateTime.utc_now()
        |> DateTime.add(2 * 3600, :second)
        |> Calendar.strftime("%Y-%m-%dT%H:%M")

      lv |> element("button", "Log a bottle") |> render_click()

      html =
        lv
        |> form("#bottle-form", entry: %{bottle_contents: "formula", at: later})
        |> render_submit()

      assert html =~ "in the future"
      refute_push_event(lv, "log-splash", _, 50)
    end
  end

  describe "remote update pulse" do
    import Trygg.LogFixtures

    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "an entry logged elsewhere pulses its glance card and row", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      # The test process stands in for another device: it isn't the LiveView.
      entry = entry_fixture(scope, child, type: :diaper)

      # Wait for the page to handle the update before looking for its pulse.
      render(lv)
      assert_push_event(lv, "remote-flash", %{targets: targets})
      assert targets == ["#glance-diaper .glance-card", "#entries-#{entry.id}"]
    end

    test "a deleted entry pulses only its card", %{conn: conn, scope: scope, child: child} do
      entry = entry_fixture(scope, child, type: :feeding)
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      {:ok, _} = Log.delete_entry(scope, entry)

      # Wait for the page to handle the update before looking for its pulse.
      render(lv)
      assert_push_event(lv, "remote-flash", %{targets: ["#glance-feed .glance-card"]})
    end

    test "the caregiver's own tap doesn't pulse", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element(~s(button[phx-value-kind="diaper_pee"])) |> render_click()

      assert render(lv) =~ "Pee diaper"
      refute_push_event(lv, "remote-flash", _)
    end
  end

  describe "vitamin D drop" do
    import Trygg.LogFixtures

    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      child = child_fixture(scope)
      {:ok, child} = Families.update_child(scope, child, %{vitamin_d_reminder: true})
      %{conn: conn, scope: scope, child: child}
    end

    defp open_bottle_sheet(lv) do
      lv |> element("button", "Log a bottle") |> render_click()
    end

    test "can be logged with a bottle and shows on the feed", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      open_bottle_sheet(lv)

      assert has_element?(lv, "#vitamin-d-field")

      lv |> form("#bottle-form", entry: %{vitamin_d: "true"}) |> render_submit()

      assert [%{data: %{"vitamin_d" => true}}] = Log.list_entries(scope, child)
      assert has_element?(lv, "[data-vitamin-d]")
    end

    test "a bottle without the tick doesn't record it", %{conn: conn, scope: scope, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      open_bottle_sheet(lv)
      lv |> form("#bottle-form") |> render_submit()

      assert [%{data: data}] = Log.list_entries(scope, child)
      refute Map.has_key?(data, "vitamin_d")
      refute has_element?(lv, "[data-vitamin-d]")
    end

    test "the option disappears once today's drop is logged", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      open_bottle_sheet(lv)
      lv |> form("#bottle-form", entry: %{vitamin_d: "true"}) |> render_submit()

      lv |> element("button", "Log a bottle") |> render_click()
      refute has_element?(lv, "#vitamin-d-field")
    end

    test "is hidden when the reminder is off", %{conn: conn, scope: scope, child: child} do
      {:ok, child} = Families.update_child(scope, child, %{vitamin_d_reminder: false})
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      open_bottle_sheet(lv)

      refute has_element?(lv, "#vitamin-d-field")
    end

    test "can be added to an already logged bottle", %{conn: conn, scope: scope, child: child} do
      entry = entry_fixture(scope, child, %{:type => :feeding})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()
      assert has_element?(lv, "#edit-vitamin-d")

      lv |> form("#edit-entry-form", entry: %{vitamin_d: "true"}) |> render_submit()

      assert %{data: %{"vitamin_d" => true}} = Log.get_entry!(scope, entry.id)
      assert has_element?(lv, "[data-vitamin-d]")
    end

    test "isn't offered on other bottles once today's drop is logged", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      entry_fixture(scope, child, %{
        :type => :feeding,
        "data" => %{"amount_ml" => 90, "vitamin_d" => true}
      })

      other = entry_fixture(scope, child, %{:type => :feeding})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{other.id}"])) |> render_click()

      assert has_element?(lv, "#edit-entry-form")
      refute has_element?(lv, "#edit-vitamin-d")
    end

    test "isn't offered when the reminder is off", %{conn: conn, scope: scope, child: child} do
      {:ok, child} = Families.update_child(scope, child, %{vitamin_d_reminder: false})
      entry = entry_fixture(scope, child, %{:type => :feeding})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()

      refute has_element?(lv, "#edit-vitamin-d")
    end

    test "can be unticked from the edit sheet", %{conn: conn, scope: scope, child: child} do
      entry =
        entry_fixture(scope, child, %{
          :type => :feeding,
          "data" => %{"amount_ml" => 90, "vitamin_d" => true}
        })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()
      assert has_element?(lv, "#edit-vitamin-d")

      lv |> form("#edit-entry-form", entry: %{vitamin_d: "false"}) |> render_submit()

      assert %{data: data} = Log.get_entry!(scope, entry.id)
      refute Map.has_key?(data, "vitamin_d")
      assert data["amount_ml"] == 90.0
    end
  end

  describe "pull to refresh" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "the refresh gesture re-syncs entries the socket didn't hear about", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      # Land an entry (this broadcasts, so the socket shows it), then remove it
      # straight from the repo so no broadcast tells the LiveView it's gone.
      entry = Trygg.LogFixtures.entry_fixture(scope, child, type: :diaper)
      assert render(lv) =~ "Pee diaper"
      Trygg.Repo.delete!(entry)
      assert render(lv) =~ "Pee diaper"

      # The pull-to-refresh gesture pushes "refresh"; the stream is rebuilt.
      html = render_hook(lv, "refresh", %{})
      refute html =~ "Pee diaper"
    end
  end

  describe "time format" do
    setup %{conn: conn} do
      %{conn: conn, user: user, scope: scope} = register_and_log_in_user(%{conn: conn})
      child = child_fixture(scope)

      # Early afternoon in the child's zone, an hour ago, so the entry is on
      # today's list and its clock is distinguishable between formats.
      noon =
        Trygg.Families.Child.at_local(
          child,
          Trygg.Families.Child.local_today(child),
          ~T[13:07:00]
        )

      started =
        if DateTime.compare(noon, DateTime.utc_now()) == :gt,
          do: DateTime.add(noon, -86_400),
          else: noon

      {:ok, _} =
        Log.create_entry(scope, child, :diaper, %{
          "started_at" => started,
          "data" => %{"kind" => "pee"}
        })

      %{conn: conn, user: user, child: child}
    end

    test "24-hour by default", %{conn: conn, child: child} do
      {:ok, _lv, html} = live_loaded(conn, ~p"/c/#{child}")

      assert html =~ "13:07"
      refute html =~ "1:07 PM"
    end

    test "12-hour when the user prefers it", %{conn: conn, user: user, child: child} do
      {:ok, _} = Trygg.Accounts.update_user_settings(user, %{time_format: :h12})

      {:ok, _lv, html} = live_loaded(conn, ~p"/c/#{child}")

      assert html =~ "1:07 PM"
      refute html =~ "13:07"
    end
  end

  describe "units" do
    setup %{conn: conn} do
      %{conn: conn, user: user, scope: scope} = register_and_log_in_user(%{conn: conn})
      {:ok, user} = Trygg.Accounts.update_user_settings(user, %{unit_system: :imperial})
      %{conn: conn, scope: Trygg.Accounts.Scope.for_user(user), child: child_fixture(scope)}
    end

    test "imperial viewer sees ounces while storage stays millilitres", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, _} =
        Log.create_entry(scope, child, :feeding, %{
          "data" => %{"amount_ml" => 90, "bottle_contents" => "formula"}
        })

      {:ok, _lv, html} = live_loaded(conn, ~p"/c/#{child}")
      assert html =~ "oz"
      refute html =~ "90 ml"

      assert [%{data: %{"amount_ml" => 90.0}}] = Log.list_entries(scope, child)
    end

    test "the bottle sheet starts from the last amount and offers a local reset", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      # 74 ml displays as 2.5 oz. Resetting happens in the browser
      # (assets/js/hooks/sheet_controls.js), so here we only check the seed and
      # that the button is wired for it.
      Trygg.LogFixtures.entry_fixture(scope, child, %{
        :type => :feeding,
        "data" => %{"bottle_contents" => "formula", "amount_ml" => 74}
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("button", "Log a bottle") |> render_click()

      assert has_element?(lv, "input#bottle-amount[value='2.5']")
      assert has_element?(lv, "#bottle-reset[data-amount-reset]:not([phx-click])")
    end
  end

  describe "configurable layout" do
    import Trygg.LogFixtures

    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      child = child_fixture(scope, %{timezone: "Etc/UTC"})
      %{conn: conn, scope: scope, child: child}
    end

    test "everything shows by default", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      for id <- ~w(glance-feed glance-diaper glance-sleep log-sleep log-bottle log-diaper) do
        assert has_element?(lv, "##{id}"), id
      end

      refute has_element?(lv, "#glance-breastfeeding")
    end

    test "a bottles-only child gets bottle cards and buttons only", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, child} = Families.update_child(scope, child, %{tracked_types: [:feeding]})
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-feed")
      assert has_element?(lv, "#log-bottle")
      refute has_element?(lv, "#glance-diaper")
      refute has_element?(lv, "#glance-sleep")
      refute has_element?(lv, "#log-sleep")
      refute has_element?(lv, "#log-diaper")

      lv |> element("button[phx-value-kind='earlier']") |> render_click()
      assert has_element?(lv, "#quick-sheet button[phx-value-kind='bottle']")
      refute has_element?(lv, "#quick-sheet button[phx-value-kind='sleep_past']")
      refute has_element?(lv, "#quick-sheet button[phx-value-kind='diaper_past']")
    end

    test "recent entries of untracked types are left out", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      feed = entry_fixture(scope, child, %{:type => :feeding})
      diaper = entry_fixture(scope, child, %{:type => :diaper})
      {:ok, child} = Families.update_child(scope, child, %{tracked_types: [:feeding]})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#entries-#{feed.id}")
      refute has_element?(lv, "#entries-#{diaper.id}")
    end

    test "diaper alerts are dropped when diapers aren't tracked", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      now = DateTime.utc_now()

      entry_fixture(scope, child, %{
        :type => :diaper,
        "started_at" => DateTime.add(now, -7 * 3600, :second)
      })

      entry_fixture(scope, child, %{
        :type => :feeding,
        "started_at" => DateTime.add(now, -30 * 60, :second)
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#home-alerts-no-wet-diaper")

      {:ok, child} = Families.update_child(scope, child, %{tracked_types: [:feeding]})
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#home-alerts-no-wet-diaper")
    end

    test "a caregiver can customize Home and the owner sees it live", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      member = user_fixture()
      membership_fixture(child, member, :caregiver)

      {:ok, owner_lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(owner_lv, "#glance-sleep")

      member_conn = log_in_user(Phoenix.ConnTest.build_conn(), member)
      {:ok, lv, _html} = live_loaded(member_conn, ~p"/c/#{child}")

      lv |> element("#customize-home") |> render_click()
      assert has_element?(lv, "#layout-form #layout-sleep[checked]")

      lv
      |> form("#layout-form", layout: %{tracked_types: ["", "feeding", "diaper"]})
      |> render_submit()

      refute has_element?(lv, "#quick-sheet")
      refute has_element?(lv, "#glance-sleep")
      assert Families.get_child!(scope, child.id).tracked_types == [:feeding, :diaper]

      refute has_element?(owner_lv, "#glance-sleep")
    end

    defp card_order(lv) do
      lv
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#glance-cards > div")
      |> Enum.map(fn el -> el |> LazyHTML.attribute("id") |> hd() end)
    end

    test "the cards follow the child's order", %{conn: conn, scope: scope, child: child} do
      {:ok, child} = Families.update_tracked_types(scope, child, [:sleep, :feeding, :diaper])
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert card_order(lv) == ["glance-sleep", "glance-feed", "glance-diaper"]
    end

    test "caregivers can reorder Home and it sticks for everyone", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      member = user_fixture()
      membership_fixture(child, member, :caregiver)

      {:ok, owner_lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert card_order(owner_lv) == ["glance-feed", "glance-diaper", "glance-sleep"]

      member_conn = log_in_user(Phoenix.ConnTest.build_conn(), member)
      {:ok, lv, _html} = live_loaded(member_conn, ~p"/c/#{child}")

      lv |> element("#customize-home") |> render_click()
      assert has_element?(lv, "#layout-up-feeding[disabled]")
      assert has_element?(lv, "#layout-down-breastfeeding[disabled]")

      # Moving a row happens in the browser (LayoutReorder); the form then
      # submits the rows in their new order.
      assert has_element?(lv, "#layout-down-feeding[data-move=down]:not([phx-click])")
      assert has_element?(lv, "#layout-up-sleep[data-move=up]:not([phx-click])")

      lv
      |> form("#layout-form",
        layout: %{order: ["diaper", "sleep", "feeding", "breastfeeding"]}
      )
      |> render_submit()

      assert Families.get_child!(scope, child.id).tracked_types == [:diaper, :sleep, :feeding]
      assert card_order(lv) == ["glance-diaper", "glance-sleep", "glance-feed"]
      assert card_order(owner_lv) == ["glance-diaper", "glance-sleep", "glance-feed"]
    end

    test "the submitted row order becomes the whole order and keeps the ticks", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("#customize-home") |> render_click()

      lv
      |> form("#layout-form", layout: %{order: ["sleep", "feeding", "diaper", "breastfeeding"]})
      |> render_submit()

      assert Families.get_child!(scope, child.id).tracked_types == [:sleep, :feeding, :diaper]
    end

    test "reordering and unticking in one go saves both", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#customize-home") |> render_click()

      lv
      |> form("#layout-form",
        layout: %{
          tracked_types: ["", "feeding", "sleep"],
          order: ["diaper", "feeding", "sleep", "breastfeeding"]
        }
      )
      |> render_submit()

      assert Families.get_child!(scope, child.id).tracked_types == [:feeding, :sleep]
    end

    test "each card keeps its own color whatever the order", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      orders = [
        [:feeding, :diaper, :sleep],
        [:feeding, :sleep, :diaper],
        [:diaper, :feeding, :sleep],
        [:diaper, :sleep, :feeding],
        [:sleep, :feeding, :diaper],
        [:sleep, :diaper, :feeding]
      ]

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      for order <- orders do
        {:ok, _} = Families.update_tracked_types(scope, child, order)

        # The category class drives the tint (see `.glance-*` in app.css), so
        # it has to travel with the card, never stay behind at a position.
        assert has_element?(lv, "#glance-feed .glance-card.glance-feed")
        assert has_element?(lv, "#glance-diaper .glance-card.glance-diaper")
        assert has_element?(lv, "#glance-sleep .glance-card.glance-sleep")
      end
    end

    test "an open Customize sheet catches up when another device rearranges Home", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("#customize-home") |> render_click()
      assert has_element?(lv, "#layout-up-feeding[disabled]")

      {:ok, _} = Families.update_tracked_types(scope, child, [:sleep, :feeding])

      assert has_element?(lv, "#layout-up-sleep[disabled]")
      refute has_element?(lv, "#layout-diaper[checked]")
      assert card_order(lv) == ["glance-sleep", "glance-feed"]
    end

    test "customizing can't leave nothing tracked", %{conn: conn, scope: scope, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#customize-home") |> render_click()
      lv |> form("#layout-form", layout: %{tracked_types: [""]}) |> render_submit()

      assert has_element?(lv, "#layout-error")
      assert Families.get_child!(scope, child.id).tracked_types == [:feeding, :diaper, :sleep]
    end

    test "viewers can't customize Home" do
      %{child: child, member: member} = shared_child_fixture(:viewer)
      conn = log_in_user(build_conn(), member)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      refute has_element?(lv, "#customize-home")
    end

    test "the layout changes live when an owner edits it elsewhere", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep")

      {:ok, _} = Families.update_child(scope, child, %{tracked_types: [:feeding, :diaper]})

      refute has_element?(lv, "#glance-sleep")
      assert has_element?(lv, "#glance-diaper")
    end
  end

  describe "realtime child rename" do
    setup :register_and_log_in_user

    test "the title updates when another caregiver renames the child", %{conn: conn, scope: scope} do
      child = child_fixture(scope)
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      {:ok, _} = Families.update_child(scope, child, %{name: "Wobble"})
      assert render(lv) =~ "Wobble"
    end
  end

  describe "realtime children list" do
    setup :register_and_log_in_user

    test "a child added from another session appears without a reload", %{
      conn: conn,
      scope: scope
    } do
      child = child_fixture(scope)
      {:ok, lv, html} = live_loaded(conn, ~p"/c/#{child}")
      refute html =~ "Sibling"

      {:ok, _} = Families.create_child(scope, %{name: "Sibling", timezone: "Etc/UTC"})

      assert render(lv) =~ "Sibling"
    end

    test "a rename by another caregiver updates the switcher", %{conn: conn, scope: scope} do
      child = child_fixture(scope)
      _other = child_fixture(scope, %{name: "Keeper"})
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      {:ok, _} = Families.update_child(scope, child, %{name: "Renamed"})

      assert render(lv) =~ "Renamed"
      refute render(lv) =~ child.name
    end
  end

  describe "realtime access changes" do
    test "a caregiver is bounced home the moment their access is revoked", %{conn: conn} do
      owner_scope = user_scope_fixture()
      child = child_fixture(owner_scope)

      caregiver = user_fixture()
      membership = membership_fixture(child, caregiver, :caregiver)
      conn = log_in_user(conn, caregiver)

      {:ok, lv, html} = live_loaded(conn, ~p"/c/#{child}")
      assert html =~ "Start sleep"

      {:ok, _} = Families.remove_member(owner_scope, child, membership)

      assert_redirect(lv, ~p"/")
    end

    test "losing write access hides the logging controls live", %{conn: conn} do
      owner_scope = user_scope_fixture()
      child = child_fixture(owner_scope)

      caregiver = user_fixture()
      membership = membership_fixture(child, caregiver, :caregiver)
      conn = log_in_user(conn, caregiver)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert render(lv) =~ "Start sleep"

      {:ok, _} = Families.update_member_role(owner_scope, child, membership, :viewer)

      refute render(lv) =~ "Start sleep"
    end

    test "a child deleted elsewhere bounces open dashboards home", %{conn: conn} do
      owner_scope = user_scope_fixture()
      child = child_fixture(owner_scope)

      caregiver = user_fixture()
      membership_fixture(child, caregiver, :caregiver)
      conn = log_in_user(conn, caregiver)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      {:ok, _} = Families.delete_child(owner_scope, child)

      assert_redirect(lv, ~p"/")
    end
  end

  describe "outlook" do
    import Trygg.LogFixtures

    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      child = child_fixture(scope, %{timezone: "Etc/UTC"})
      %{conn: conn, scope: scope, child: child}
    end

    test "a quiet log shows plain glance cards and no alerts", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-feed", "No feeds yet")
      assert has_element?(lv, "#glance-feed", "none today")
      assert has_element?(lv, "#glance-diaper")
      assert has_element?(lv, "#glance-diaper", "none today")
      assert has_element?(lv, "#glance-sleep")
      refute has_element?(lv, "#home-alerts")

      # The big friendly Home cards, one per category, in their resting tone.
      assert has_element?(lv, "#glance-feed .glance-card.glance-feed[data-tone='base']")
      assert has_element?(lv, "#glance-diaper .glance-card.glance-diaper[data-tone='base']")
      assert has_element?(lv, "#glance-sleep .glance-card.glance-sleep[data-tone='base']")
      refute has_element?(lv, "#glance-sleep .glance-snooze")
    end

    test "today's totals show inside the glance cards, not a separate row", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      entry_fixture(scope, child, %{"data" => %{"amount_ml" => 90}, :type => :feeding})
      entry_fixture(scope, child, %{"data" => %{"kind" => "pee"}, :type => :diaper})
      entry_fixture(scope, child, %{"data" => %{"kind" => "poo"}, :type => :diaper})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#glance-feed", "1 feed · 90 ml today")
      assert has_element?(lv, "#glance-diaper", "2 diapers")
      assert has_element?(lv, "#glance-diaper", "💧 1")
      assert has_element?(lv, "#glance-diaper", "💩 1")
      assert has_element?(lv, "#glance-sleep", "slept today")
    end

    test "regular bottles produce a next-feed estimate on the feed card", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      feed_days(scope, child, 3, every_hours: 3, last_hours_ago: 1)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-feed", "Next ~")
      refute has_element?(lv, "#glance-feed", "later than usual")
    end

    test "a feed well past its usual time is framed against their rhythm, not a schedule", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      feed_days(scope, child, 3, every_hours: 3, last_hours_ago: 5)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-feed", "later than usual")
      refute has_element?(lv, "#glance-feed", "overdue")
    end

    test "six dry hours with recent activity raises a hydration alert", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      entry_fixture(scope, child, %{
        :type => :diaper,
        "started_at" => DateTime.add(now, -7 * 3600, :second)
      })

      entry_fixture(scope, child, %{
        :type => :feeding,
        "started_at" => DateTime.add(now, -30 * 60, :second)
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#home-alerts")
      assert has_element?(lv, "#home-alerts-no-wet-diaper", "No wet diaper")
      assert has_element?(lv, "#glance-diaper", "no wet diaper")
      assert has_element?(lv, "#home-alerts", "Not medical advice")
    end

    test "an alert can be dismissed", %{conn: conn, scope: scope, child: child} do
      now = DateTime.utc_now()

      entry_fixture(scope, child, %{
        :type => :diaper,
        "started_at" => DateTime.add(now, -7 * 3600, :second)
      })

      entry_fixture(scope, child, %{
        :type => :feeding,
        "started_at" => DateTime.add(now, -30 * 60, :second)
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#home-alerts-no-wet-diaper")

      lv |> element("#home-alerts-no-wet-diaper-dismiss") |> render_click()

      # Only this alert is dismissed. Other time-of-day dependent alerts (e.g.
      # "low wet diapers today" shortly after midnight) may legitimately remain,
      # so don't assert the whole alerts box is gone.
      refute has_element?(lv, "#home-alerts-no-wet-diaper")
      refute has_element?(lv, "#home-alerts-no-wet-diaper-dismiss")
    end

    test "a known age gives a next-nap estimate from the age prior", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      # Pin the child's local clock to around midday so "woke 20 minutes ago"
      # is unambiguously this morning's wake-up whatever the wall clock says.
      {:ok, child} =
        Families.update_child(scope, child, %{
          birth_date: Date.add(Date.utc_today(), -60),
          timezone: midday_timezone()
        })

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      entry_fixture(scope, child, %{
        :type => :sleep,
        "started_at" => DateTime.add(now, -9 * 3600, :second),
        "ended_at" => DateTime.add(now, -20 * 60, :second)
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep", "Nap ·")
      assert has_element?(lv, "#glance-sleep .glance-gap", "20m since last sleep")
    end

    test "estimates from the first load follow the caregiver's 12-hour choice", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, _} = Trygg.Accounts.update_user_settings(scope.user, %{time_format: :h12})

      {:ok, child} =
        Families.update_child(scope, child, %{
          birth_date: Date.add(Date.utc_today(), -60),
          timezone: midday_timezone()
        })

      started = DateTime.add(DateTime.utc_now(:second), -20, :minute)
      {:ok, _} = Log.start_timer(scope, child, :sleep, %{"started_at" => started})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep .glance-sub", ~r/wakes ~\d+:\d\d [AP]M/)
    end

    test "while asleep the sleep card says how long they were awake before", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      now = DateTime.utc_now(:second)

      entry_fixture(scope, child, %{
        :type => :sleep,
        "started_at" => DateTime.add(now, -240, :minute),
        "ended_at" => DateTime.add(now, -150, :minute)
      })

      started = DateTime.add(now, -20, :minute)
      {:ok, _} = Log.start_timer(scope, child, :sleep, %{"started_at" => started})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep .glance-gap", "Awake 2h 10m before this")
    end

    test "no awake time before the first sleep, or across a hole in the log", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      now = DateTime.utc_now(:second)
      {:ok, _} = Log.start_timer(scope, child, :sleep)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#glance-sleep .glance-gap")

      entry_fixture(scope, child, %{
        :type => :sleep,
        "started_at" => DateTime.add(now, -50, :hour),
        "ended_at" => DateTime.add(now, -49, :hour)
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#glance-sleep .glance-gap")
    end

    test "a sleep in the recent list shows when it started and ended", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      sleep =
        entry_fixture(scope, child, %{
          :type => :sleep,
          "started_at" => ~U[2026-01-05 13:05:00Z],
          "ended_at" => ~U[2026-01-05 14:17:00Z]
        })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#entries-#{sleep.id}", "Slept 1h 12m")
      assert has_element?(lv, "#entries-#{sleep.id}", "13:05–14:17")
    end

    test "while asleep the sleep card says how long it will likely be, with a range", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, child} =
        Families.update_child(scope, child, %{
          birth_date: Date.add(Date.utc_today(), -60),
          timezone: midday_timezone()
        })

      started = DateTime.add(DateTime.utc_now(:second), -20 * 60, :second)
      {:ok, nap} = Log.start_timer(scope, child, :sleep, %{"started_at" => started})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep .glance-next", "Likely sleeps ~1h (30m–2h)")
      assert has_element?(lv, "#glance-sleep .glance-sub", "· wakes ~")

      {:ok, _} = Log.stop_timer(scope, nap)
      assert has_element?(lv, "#log-sleep")
      refute has_element?(lv, "#glance-sleep .glance-next")
    end

    test "a sleep past anything usual says so instead of a time", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, child} =
        Families.update_child(scope, child, %{
          birth_date: Date.add(Date.utc_today(), -60),
          timezone: midday_timezone()
        })

      started = DateTime.add(DateTime.utc_now(:second), -150 * 60, :second)
      {:ok, _} = Log.start_timer(scope, child, :sleep, %{"started_at" => started})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#glance-sleep .glance-next", "Sleeping longer than usual")
      refute has_element?(lv, "#glance-sleep .glance-sub", "wakes")
    end

    # The rhythm dial is commented out of the Home screen for now (see
    # TryggWeb.DashboardLive's render/1) — re-enable these once it's back.
    @tag :skip
    test "the rhythm dial calls out the next nap while the child is awake", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, child} =
        Families.update_child(scope, child, %{
          birth_date: Date.add(Date.utc_today(), -60),
          timezone: midday_timezone()
        })

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      entry_fixture(scope, child, %{
        :type => :sleep,
        "started_at" => DateTime.add(now, -9 * 3600, :second),
        "ended_at" => DateTime.add(now, -20 * 60, :second)
      })

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#rhythm-dial", "Next nap")
    end

    @tag :skip
    test "the rhythm dial shows the running sleep in its centre", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      Trygg.Log.start_timer(scope, child, :sleep)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#rhythm-dial", "Asleep")
      assert has_element?(lv, "#rhythm-dial-elapsed")
    end
  end

  describe "weight-check reminder" do
    import Trygg.GrowthFixtures

    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      # 400 days old -> a 90-day check interval applies.
      child =
        child_fixture(scope, %{timezone: "Etc/UTC", birth_date: Date.add(Date.utc_today(), -400)})

      %{conn: conn, scope: scope, child: child}
    end

    test "banners when the last weight is stale", %{conn: conn, scope: scope, child: child} do
      measurement_fixture(scope, child, %{"measured_on" => Date.add(Date.utc_today(), -120)})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#weight-check-reminder", "Time for a weight check")
      assert has_element?(lv, "#weight-check-reminder a", "Log it in Vitals")
    end

    test "the banner can be dismissed", %{conn: conn, scope: scope, child: child} do
      measurement_fixture(scope, child, %{"measured_on" => Date.add(Date.utc_today(), -120)})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#weight-check-reminder-dismiss") |> render_click()

      refute has_element?(lv, "#weight-check-reminder")
    end

    test "a dismissed banner stays hidden after a reload", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      measurement_fixture(scope, child, %{"measured_on" => Date.add(Date.utc_today(), -120)})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element("#weight-check-reminder-dismiss") |> render_click()

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#weight-check-reminder")
    end

    test "no banner when a recent weight is on file", %{conn: conn, scope: scope, child: child} do
      measurement_fixture(scope, child, %{"measured_on" => Date.utc_today()})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      refute has_element?(lv, "#weight-check-reminder")
    end

    test "banners when no weight has ever been logged", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#weight-check-reminder", "No weight logged yet")
    end

    test "respects a shorter custom cadence", %{conn: conn, scope: scope, child: child} do
      measurement_fixture(scope, child, %{"measured_on" => Date.add(Date.utc_today(), -20)})

      # 20 days stale is under the 90-day CDC interval — no banner yet.
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#weight-check-reminder")

      {:ok, _} = Trygg.Accounts.update_user_settings(scope.user, %{"weight_reminder_days" => 7})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#weight-check-reminder", "You asked to be reminded every 7 days")
    end

    test "no banner when the caregiver turned reminders off", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      measurement_fixture(scope, child, %{"measured_on" => Date.add(Date.utc_today(), -300)})
      {:ok, _} = Trygg.Accounts.update_user_settings(scope.user, %{"weight_reminder_days" => 0})

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      refute has_element?(lv, "#weight-check-reminder")
    end
  end

  describe "room sensors" do
    setup :register_and_log_in_user

    setup %{scope: scope} do
      child = child_fixture(scope)

      {:ok, %{device: device}} =
        Trygg.Devices.record_reading(scope, child.family_id, "AA:BB", %{
          "temperature_c" => 18.5,
          "humidity_pct" => 45.0,
          "pressure_hpa" => 1012.0
        })

      {:ok, device} = Trygg.Devices.set_on_today(scope, device, true)
      %{child: child, device: device}
    end

    test "a pinned device shows as a widget that updates when a reading arrives", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#today-device-#{device.id}-temperature", "18.5 °C")
      assert has_element?(lv, "#today-device-#{device.id}-humidity", "45 %")
      assert has_element?(lv, "#today-device-#{device.id}-status", "Just right")

      {:ok, _} =
        Trygg.Devices.record_reading(scope, child.family_id, "AA:BB", %{
          "temperature_c" => 26.0,
          "humidity_pct" => 50.0
        })

      assert has_element?(lv, "#today-device-#{device.id}-temperature", "26.0 °C")
      assert has_element?(lv, "#today-device-#{device.id}-humidity", "50 %")
      assert has_element?(lv, "#today-device-#{device.id}-status", "Quite warm")
    end

    test "the Air tile reads BSEC's index once it is learning, and says so before", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#today-device-#{device.id}-gas", "—")

      {:ok, _} =
        Trygg.Devices.record_reading(scope, child.family_id, "AA:BB", %{
          "temperature_c" => 18.5,
          "iaq" => 25.0,
          "iaq_accuracy" => 0
        })

      assert has_element?(lv, "#today-device-#{device.id}-gas", "Learning")
      refute has_element?(lv, "#today-device-#{device.id}-gas[data-tone]")

      {:ok, _} =
        Trygg.Devices.record_reading(scope, child.family_id, "AA:BB", %{
          "temperature_c" => 18.5,
          "iaq" => 72.0,
          "iaq_accuracy" => 3
        })

      assert has_element?(lv, "#today-device-#{device.id}-gas[data-tone=success]", "Good")

      {:ok, _} =
        Trygg.Devices.record_reading(scope, child.family_id, "AA:BB", %{
          "temperature_c" => 18.5,
          "iaq" => 130.0,
          "iaq_accuracy" => 3
        })

      assert has_element?(lv, "#today-device-#{device.id}-gas[data-tone=warning]", "Fair")

      {:ok, _} =
        Trygg.Devices.record_reading(scope, child.family_id, "AA:BB", %{
          "temperature_c" => 18.5,
          "iaq" => 230.0,
          "iaq_accuracy" => 3
        })

      assert has_element?(lv, "#today-device-#{device.id}-gas[data-tone=error]", "Bad")
    end

    test "the widget warns only when the air is clearly worse than the room's usual", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      now = DateTime.utc_now()

      rows =
        for i <- 1..1_200 do
          at = DateTime.add(now, -(20 + i * 4) * 60, :second)

          %{
            device_id: device.id,
            measured_at: at,
            gas_ohms: 100_000.0,
            inserted_at: DateTime.truncate(at, :second)
          }
        end

      rows
      |> Enum.chunk_every(500)
      |> Enum.each(&Trygg.Repo.insert_all(Trygg.Devices.Reading, &1))

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#today-device-#{device.id}-air-alert")

      for _ <- 1..3 do
        {:ok, _} =
          Trygg.Devices.record_reading(scope, child.family_id, "AA:BB", %{
            "temperature_c" => 18.5,
            "gas_ohms" => 50_000.0
          })
      end

      assert has_element?(lv, "#today-device-#{device.id}-air-alert", "50 % below")
    end

    test "devices that aren't pinned stay off Today", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      {:ok, _} = Trygg.Devices.set_on_today(scope, device, false)
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(lv, "#today-devices")
    end

    test "renaming a pinned device shows up live", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      {:ok, _} = Trygg.Devices.name_device(scope, device, %{"name" => "Nursery"})
      assert has_element?(lv, "#today-device-#{device.id}", "Nursery")
    end

    test "a pin is personal: a partner caring for the same child doesn't see the widget", %{
      conn: conn,
      child: child,
      device: device
    } do
      partner = user_fixture()
      membership_fixture(child, partner, :caregiver)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#today-device-#{device.id}")

      {:ok, partner_lv, _html} =
        live_loaded(log_in_user(build_conn(), partner), ~p"/c/#{child}")

      refute has_element?(partner_lv, "#today-devices")
    end

    test "the partner pinning it doesn't change this Today, and unpinning only affects them", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      partner = user_fixture()
      membership_fixture(child, partner, :caregiver)
      partner_scope = user_scope_fixture(partner)
      {:ok, _} = Trygg.Devices.set_on_today(partner_scope, device, true)
      {:ok, _} = Trygg.Devices.set_on_today(partner_scope, device, false)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#today-device-#{device.id}")
      assert MapSet.member?(Trygg.Devices.pinned_ids(scope, child.family_id), device.id)
    end

    test "a forgotten device leaves Today", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      assert has_element?(lv, "#today-device-#{device.id}")

      {:ok, _} = Trygg.Devices.delete_device(scope, device)
      refute has_element?(lv, "#today-device-#{device.id}")
    end

    test "Customize Today pins a device", %{
      conn: conn,
      scope: scope,
      child: child,
      device: device
    } do
      {:ok, _} = Trygg.Devices.set_on_today(scope, device, false)
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("#customize-home") |> render_click()
      assert has_element?(lv, "#layout-device-#{device.id}")
      refute has_element?(lv, "#layout-device-#{device.id}[checked]")

      lv
      |> form("#layout-form", layout: %{devices: ["", to_string(device.id)]})
      |> render_submit()

      assert MapSet.member?(Trygg.Devices.pinned_ids(scope, child.family_id), device.id)
      assert has_element?(lv, "#today-device-#{device.id}")
    end
  end

  describe "photos" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "a photo attached in the bottle sheet shows in the feed", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      lv |> element("button", "Log a bottle") |> render_click()

      photo =
        file_input(lv, "#bottle-form", :photo, [
          %{name: "baby.png", content: Trygg.LogFixtures.tiny_png(), type: "image/png"}
        ])

      assert render_upload(photo, "baby.png")

      lv |> form("#bottle-form", entry: %{bottle_contents: "formula"}) |> render_submit()

      assert [%{type: :feeding} = feed] = Log.list_entries(scope, child)
      assert feed.photo_key
      assert feed.photo_content_type == "image/png"

      src = ~p"/c/#{child}/log/#{feed.id}/photo"
      assert render(lv) =~ src

      resp = get(conn, src)
      assert resp.status == 200
      assert resp.resp_body == Trygg.LogFixtures.tiny_png()
    end

    test "a photo can be added to an existing entry from the edit modal", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      entry = Trygg.LogFixtures.entry_fixture(scope, child, type: :diaper)

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()

      photo =
        file_input(lv, "#edit-entry-form", :photo, [
          %{name: "d.png", content: Trygg.LogFixtures.tiny_png(), type: "image/png"}
        ])

      render_upload(photo, "d.png")
      lv |> form("#edit-entry-form", entry: %{}) |> render_submit()

      updated = Log.get_entry!(scope, entry.id)
      assert updated.photo_key
      assert render(lv) =~ ~p"/c/#{child}/log/#{entry.id}/photo"
    end

    test "the remove-photo toggle clears an entry's photo", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, attrs} = Log.store_photo(child, Trygg.LogFixtures.tiny_png(), "image/png")

      {:ok, entry} =
        Log.create_entry(scope, child, :diaper, Map.merge(%{"data" => %{"kind" => "pee"}}, attrs))

      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")
      lv |> element(~s([id$="#{entry.id}"])) |> render_click()

      lv
      |> form("#edit-entry-form", entry: %{remove_photo: "true"})
      |> render_submit()

      refute Log.get_entry!(scope, entry.id).photo_key
      assert {:error, _} = Trygg.Storage.get(attrs["photo_key"])
    end
  end

  describe "push notification prompt" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "renders the one-time opt-in nudge, hidden and wired to the hook + VAPID key",
         %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#push-prompt[phx-hook='PushPrompt'][hidden]")

      html = lv |> element("#push-prompt") |> render()
      assert html =~ "data-vapid-key=\"#{Trygg.Push.vapid_public_key()}\""

      assert has_element?(lv, "#push-prompt [data-push-prompt-action='enable']", "Turn on")
      assert has_element?(lv, "#push-prompt [data-push-prompt-action='dismiss']")
    end
  end
end
