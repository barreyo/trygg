defmodule TryggWeb.WrappedLiveTest do
  use TryggWeb.ConnCase
  use Oban.Testing, repo: Trygg.Repo

  import Phoenix.LiveViewTest
  import Trygg.FamiliesFixtures

  alias Trygg.Families
  alias Trygg.Repo
  alias Trygg.Wrapped
  alias Trygg.Wrapped.Report

  # A recap built straight from `data`: the page only draws what is in it.
  defp report_fixture(child, months, attrs \\ []) do
    %Report{
      child_id: child.id,
      months: months,
      as_of: ~U[2026-12-14 12:00:00Z],
      local_date: Keyword.get(attrs, :local_date, Date.utc_today()),
      silent: Keyword.get(attrs, :silent, false),
      data:
        Keyword.get(attrs, :data, %{
          "child" => child.name,
          "months" => months,
          "ageTitle" => "#{months} months",
          "order" => ["intro", "outro"],
          "diapers" => %{"total" => 10}
        })
    }
    |> Repo.insert!()
  end

  describe "the wrapped page" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "an empty state says when the first one arrives", %{conn: conn, child: child} do
      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}/wrapped")

      assert has_element?(view, "#wrapped-empty")
      refute has_element?(view, "#wrapped-page")
    end

    test "opens the latest recap with a player carrying its data", %{conn: conn, child: child} do
      report_fixture(child, 2)
      latest = report_fixture(child, 3)

      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}/wrapped")

      assert has_element?(view, "#wrapped-player-#{latest.id}[phx-hook=WrappedPlayer]")
      assert has_element?(view, "#wrapped-player-#{latest.id}[data-autoplay=true]")
      assert has_element?(view, "#wrapped-player-#{latest.id} [data-wrapped-save]")
      assert has_element?(view, "#wrapped-player-#{latest.id}-sound[data-wrapped-sound]")

      assert has_element?(
               view,
               "#wrapped-player-#{latest.id}-fullscreen[data-wrapped-fullscreen]"
             )

      assert has_element?(view, "#wrapped-player-#{latest.id} [data-wrapped-box]")
      assert has_element?(view, "#wrapped-history-#{latest.id}")
    end

    test "the email link opens that specific month", %{conn: conn, child: child} do
      one = report_fixture(child, 1)
      report_fixture(child, 2)

      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}/wrapped/#{one.id}")

      assert has_element?(view, "#wrapped-player-#{one.id}")
    end

    test "backfilled months are listed and play too", %{conn: conn, child: child} do
      old = report_fixture(child, 1, silent: true)
      latest = report_fixture(child, 2)

      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}/wrapped")

      assert has_element?(view, "#wrapped-history-#{old.id}")
      assert has_element?(view, "#wrapped-history-#{latest.id}")

      view |> element("#wrapped-history-#{old.id}") |> render_click()

      assert has_element?(view, "#wrapped-player-#{old.id}")
      refute has_element?(view, "#wrapped-player-#{latest.id}")
    end

    test "an empty placeholder is neither listed nor reachable", %{conn: conn, child: child} do
      placeholder = report_fixture(child, 1, data: %{})

      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}/wrapped")
      refute has_element?(view, "#wrapped-history-#{placeholder.id}")

      assert_raise Ecto.NoResultsError, fn ->
        live(conn, ~p"/c/#{child}/wrapped/#{placeholder.id}")
      end
    end

    test "the child menu links to it", %{conn: conn, child: child} do
      {:ok, lv, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(lv, "#app-menu-wrapped[href='#{~p"/c/#{child}/wrapped"}']")
    end

    test "a child with no recaps yet gets them generated when the page opens", %{
      conn: conn,
      scope: scope,
      child: child
    } do
      {:ok, child} =
        Families.update_child(scope, child, %{birth_date: Date.add(Date.utc_today(), -75)})

      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}/wrapped")

      assert has_element?(view, "#wrapped-empty")
      assert_enqueued(worker: Trygg.Wrapped.Worker, args: %{child_id: child.id})
    end

    test "another family's recap is not reachable", %{conn: conn, child: child} do
      other = child_fixture()
      theirs = report_fixture(other, 1)

      assert_raise Ecto.NoResultsError, fn ->
        live(conn, ~p"/c/#{child}/wrapped/#{theirs.id}")
      end
    end
  end

  describe "the Home card" do
    setup %{conn: conn} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      %{conn: conn, scope: scope, child: child_fixture(scope)}
    end

    test "shows when a recap is ready and goes away when dismissed", %{
      conn: conn,
      child: child,
      scope: scope
    } do
      report = report_fixture(child, 3)

      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}")

      assert has_element?(view, "#wrapped-card")
      assert has_element?(view, "#wrapped-card-player-#{report.id}[phx-hook=WrappedPlayer]")

      # tapping the notice opens the recap full screen, on its own player
      assert has_element?(view, "#wrapped-card-play")
      assert has_element?(view, "#wrapped-card-player-#{report.id}[data-open-fullscreen=true]")
      assert has_element?(view, "#wrapped-card-player-#{report.id}-fullscreen")

      assert has_element?(
               view,
               ~s|#wrapped-card-open[href="/c/#{child.id}/wrapped/#{report.id}"]|
             )

      view |> element("#wrapped-card-dismiss") |> render_click()
      refute has_element?(view, "#wrapped-card")

      # Dismissed for good, also on the next visit.
      assert Wrapped.home_card(scope, child) == nil
      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}")
      refute has_element?(view, "#wrapped-card")
    end

    test "is absent when there is nothing new", %{conn: conn, child: child} do
      report_fixture(child, 1, silent: true)
      report_fixture(child, 2, local_date: Date.add(Date.utc_today(), -40))

      {:ok, view, _html} = live_loaded(conn, ~p"/c/#{child}")

      refute has_element?(view, "#wrapped-card")
    end
  end
end
