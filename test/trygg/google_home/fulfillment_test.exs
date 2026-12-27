defmodule Trygg.GoogleHome.FulfillmentTest do
  use Trygg.DataCase, async: true

  import Trygg.AccountsFixtures
  import Trygg.FamiliesFixtures

  alias Trygg.Accounts.Scope
  alias Trygg.{Families, Log}
  alias Trygg.GoogleHome.Fulfillment

  setup do
    owner = user_scope_fixture()
    child = child_fixture(owner, %{name: "Astrid"})
    %{owner: owner, child: child, scope: Scope.for_integration(owner.user, "Google Home")}
  end

  defp sync(scope), do: Fulfillment.handle(scope, "r", "action.devices.SYNC", %{}).devices

  defp execute(scope, device_id, command, params, request_id \\ Ecto.UUID.generate()) do
    payload = %{
      "commands" => [
        %{
          "devices" => [%{"id" => device_id}],
          "execution" => [
            %{"command" => "action.devices.commands." <> command, "params" => params}
          ]
        }
      ]
    }

    assert %{commands: [%{ids: [^device_id]} = result]} =
             Fulfillment.handle(scope, request_id, "action.devices.EXECUTE", payload)

    result
  end

  defp dispense(scope, child, params, request_id \\ Ecto.UUID.generate()),
    do: execute(scope, "child-#{child.id}-bottle", "Dispense", params, request_id)

  defp start_stop(scope, child, start?),
    do: execute(scope, "child-#{child.id}-sleep", "StartStop", %{"start" => start?})

  defp diaper(scope, child, name, params \\ %{}, request_id \\ Ecto.UUID.generate()),
    do: execute(scope, "child-#{child.id}-diaper-#{name}", "ActivateScene", params, request_id)

  defp query(scope, device_id) do
    payload = %{"devices" => [%{"id" => device_id}]}

    Fulfillment.handle(scope, "r", "action.devices.QUERY", payload).devices[device_id]
  end

  describe "SYNC" do
    test "offers sleep, a bottle and each kind of diaper per child", %{scope: scope} do
      devices = sync(scope)

      assert [
               "Astrid's bottle",
               "Astrid's mixed diaper",
               "Astrid's poo diaper",
               "Astrid's sleep",
               "Astrid's wet diaper"
             ] = devices |> Enum.map(& &1.name.name) |> Enum.sort()

      assert devices |> Enum.uniq_by(& &1.id) |> length() == 5
    end

    test "leaves out what the child doesn't track", %{scope: scope, owner: owner, child: child} do
      {:ok, _} = Families.update_tracked_types(owner, child, [:sleep])
      assert ["Astrid's sleep"] = scope |> sync() |> Enum.map(& &1.name.name)
    end

    test "offers nothing to a viewer" do
      %{member: member} = shared_child_fixture(:viewer)
      assert [] = member |> Scope.for_integration("Google Home") |> sync()
    end
  end

  describe "sleep" do
    test "starts and stops the timer", %{scope: scope, owner: owner, child: child} do
      assert %{status: "SUCCESS", states: %{isRunning: true}} = start_stop(scope, child, true)

      assert [%{type: :sleep, logged_via: "Google Home"} = entry] =
               Log.running_timers(owner, child)

      assert entry.logged_by_id == nil
      assert %{isRunning: true, online: true} = query(scope, "child-#{child.id}-sleep")

      assert %{status: "SUCCESS", states: %{isRunning: false}} = start_stop(scope, child, false)
      assert [] = Log.running_timers(owner, child)
      assert Log.get_entry!(owner, entry.id).ended_at
    end

    test "says so when there is nothing to do", %{scope: scope, owner: owner, child: child} do
      assert %{status: "ERROR", errorCode: "alreadyStopped"} = start_stop(scope, child, false)
      start_stop(scope, child, true)
      assert %{status: "ERROR", errorCode: "alreadyStarted"} = start_stop(scope, child, true)
      assert [_] = Log.list_entries(owner, child)
    end
  end

  describe "bottle" do
    test "logs milk without saying what kind", %{scope: scope, owner: owner, child: child} do
      assert %{status: "SUCCESS"} =
               dispense(scope, child, %{
                 "amount" => 150,
                 "unit" => "MILLILITERS",
                 "item" => "milk"
               })

      assert [%{type: :feeding, data: data, logged_via: "Google Home"}] =
               Log.list_entries(owner, child)

      assert data == %{"amount_ml" => 150.0}
    end

    test "records formula, and ounces as ml", %{scope: scope, owner: owner, child: child} do
      dispense(scope, child, %{"amount" => 4, "unit" => "OUNCES", "item" => "formula"})

      assert [%{data: %{"bottle_contents" => "formula", "amount_ml" => ml}}] =
               Log.list_entries(owner, child)

      assert_in_delta ml, 118.3, 0.1
    end

    test "logs a redelivered request once", %{scope: scope, owner: owner, child: child} do
      params = %{"amount" => 150, "unit" => "MILLILITERS", "item" => "milk"}

      assert %{status: "SUCCESS"} = dispense(scope, child, params, "same")
      assert %{status: "SUCCESS"} = dispense(scope, child, params, "same")
      assert [_] = Log.list_entries(owner, child)

      dispense(scope, child, params, "another")
      assert [_, _] = Log.list_entries(owner, child)
    end

    test "refuses the default portion, and other amounts it can't trust", %{
      scope: scope,
      owner: owner,
      child: child
    } do
      %{attributes: %{supportedDispenseItems: items}} =
        scope |> sync() |> Enum.find(&(&1.name.name == "Astrid's bottle"))

      for %{default_portion: default} <- items do
        assert %{errorCode: "dispenseAmountBelowLimit"} =
                 dispense(scope, child, %{"amount" => default.amount, "unit" => default.unit})
      end

      for {params, code} <- [
            {%{"amount" => 1500, "unit" => "MILLILITERS"}, "dispenseAmountAboveLimit"},
            {%{"amount" => 1, "unit" => "CUPS"}, "dispenseUnitNotSupported"},
            {%{}, "genericDispenseNotSupported"}
          ] do
        assert %{status: "ERROR", errorCode: ^code} = dispense(scope, child, params)
      end

      assert [] = Log.list_entries(owner, child)
    end
  end

  describe "diapers" do
    test "logs each kind", %{scope: scope, owner: owner, child: child} do
      for {name, kind} <- [{"wet", "pee"}, {"mixed", "mixed"}, {"poo", "poo"}] do
        before = owner |> Log.list_entries(child) |> MapSet.new(& &1.id)
        assert %{status: "SUCCESS"} = diaper(scope, child, name)

        assert [%{type: :diaper, data: %{"kind" => ^kind}, logged_via: "Google Home"}] =
                 owner |> Log.list_entries(child) |> Enum.reject(&(&1.id in before))
      end

      assert %{online: true, status: "SUCCESS"} = query(scope, "child-#{child.id}-diaper-wet")
    end

    test "logs a redelivered request once", %{scope: scope, owner: owner, child: child} do
      assert %{status: "SUCCESS"} = diaper(scope, child, "wet", %{}, "same")
      assert %{status: "SUCCESS"} = diaper(scope, child, "wet", %{}, "same")
      assert [_] = Log.list_entries(owner, child)
    end

    test "can't be turned off, or be a kind we don't have", %{
      scope: scope,
      owner: owner,
      child: child
    } do
      assert %{errorCode: "functionNotSupported"} =
               diaper(scope, child, "wet", %{"deactivate" => true})

      assert %{errorCode: "deviceNotFound"} = diaper(scope, child, "purple")
      assert [] = Log.list_entries(owner, child)
    end
  end

  describe "access" do
    test "a simple member can log bottles and sleep" do
      %{member: member, child: child, owner_scope: owner} = shared_child_fixture(:simple)
      scope = Scope.for_integration(member, "Google Home")
      params = %{"amount" => 90, "unit" => "MILLILITERS", "item" => "milk"}

      assert %{status: "SUCCESS"} = dispense(scope, child, params, "same")
      assert %{status: "SUCCESS"} = dispense(scope, child, params, "same")
      assert %{status: "SUCCESS"} = start_stop(scope, child, true)
      assert [_, _] = Log.list_entries(owner, child)
    end

    test "a viewer, and someone else's child, are unknown devices", %{scope: scope} do
      %{member: member, child: child, owner_scope: owner} = shared_child_fixture(:viewer)

      for scope <- [scope, Scope.for_integration(member, "Google Home")] do
        assert %{errorCode: "deviceNotFound"} = start_stop(scope, child, true)
        assert %{errorCode: "deviceNotFound"} = diaper(scope, child, "wet")
        assert %{errorCode: "deviceNotFound"} = query(scope, "child-#{child.id}-sleep")
      end

      assert [] = Log.list_entries(owner, child)
    end
  end
end
