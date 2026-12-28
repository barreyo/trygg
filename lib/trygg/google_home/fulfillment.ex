defmodule Trygg.GoogleHome.Fulfillment do
  @moduledoc """
  Answers Google's smart home intents for a linked account.

  Google Home has no way to hand us a free-form sentence, so each child appears
  as a few devices Google already knows how to talk about:

    * "Astrid's sleep" can be started and stopped (`StartStop`), which runs the
      sleep timer
    * "Astrid's bottle" can dispense an amount (`Dispense`), which logs a bottle.
      "Milk" leaves the contents unset, since it doesn't say which; "formula"
      records formula
    * "Astrid's wet diaper", "Astrid's mixed diaper" and "Astrid's poo diaper" are
      scenes (`Scene`); activating one logs that diaper

  Only children the user can log for are offered, and only what the child tracks.
  The list is worked out again on every request, so a change of role takes
  effect immediately.
  """

  alias Trygg.Families
  alias Trygg.Families.Child
  alias Trygg.Log
  alias Trygg.Units

  @start_stop "action.devices.commands.StartStop"
  @dispense "action.devices.commands.Dispense"
  @activate_scene "action.devices.commands.ActivateScene"

  # Google's name for each thing a bottle can hold => our `bottle_contents`.
  @items %{"milk" => nil, "formula" => "formula"}

  # What people call each diaper => our diaper `kind`.
  @diapers %{"wet" => "pee", "mixed" => "mixed", "poo" => "poo"}

  # Google makes us declare a default amount for "dispense milk" with no number.
  # We'd rather log nothing than a made-up amount, so it is below the minimum
  # and gets refused.
  @default_ml 1
  @min_ml 2
  @max_ml 500

  @doc "Handles `inputs` from a fulfillment request and returns the response payload."
  def handle(scope, request_id, intent, payload)

  def handle(scope, _request_id, "action.devices.SYNC", _payload) do
    %{
      agentUserId: to_string(scope.user.id),
      devices: for({kind, child} <- devices(scope), do: describe(kind, child))
    }
  end

  def handle(scope, _request_id, "action.devices.QUERY", payload) do
    devices = devices_by_id(scope)

    states =
      for %{"id" => id} <- list(payload["devices"]), into: %{} do
        case devices do
          %{^id => {kind, child}} ->
            {id, Map.put(state(scope, kind, child), :status, "SUCCESS")}

          _ ->
            {id, %{online: false, status: "ERROR", errorCode: "deviceNotFound"}}
        end
      end

    %{devices: states}
  end

  def handle(scope, request_id, "action.devices.EXECUTE", payload) do
    devices = devices_by_id(scope)

    results =
      for {command, index} <- Enum.with_index(list(payload["commands"])),
          %{"id" => id} <- list(command["devices"]) do
        key = {request_id, index, id}
        Map.put(run(scope, devices[id], list(command["execution"]), key), :ids, [id])
      end

    %{commands: results}
  end

  def handle(_scope, _request_id, _intent, _payload), do: %{errorCode: "notSupported"}

  ## Devices ----------------------------------------------------------------

  defp devices(scope) do
    for child <- Families.list_children(scope),
        child.role != :viewer,
        {kind, type} <- kinds(),
        Child.tracks?(child, type),
        do: {kind, child}
  end

  # Every kind of device, with the entry type it logs.
  defp kinds do
    [sleep: :sleep, bottle: :feeding] ++
      for(name <- Map.keys(@diapers), do: {{:diaper, name}, :diaper})
  end

  defp devices_by_id(scope), do: Map.new(devices(scope), &{device_id(&1), &1})

  defp device_id({{:diaper, name}, child}), do: "child-#{child.id}-diaper-#{name}"
  defp device_id({kind, child}), do: "child-#{child.id}-#{kind}"

  defp describe(kind, child) do
    Map.merge(
      %{
        id: device_id({kind, child}),
        name: name(kind, child),
        # Google asks (QUERY) when it wants to know; we don't push changes.
        willReportState: false,
        deviceInfo: %{manufacturer: "Trygg", model: model(kind)}
      },
      capabilities(kind)
    )
  end

  # The nickname is the sentence people actually want to say, in case Google
  # matches it without "activate" in front.
  defp name({:diaper, name}, child) do
    %{
      name: "#{child.name}'s #{name} diaper",
      nicknames: ["#{child.name} #{name} diaper", "Record a #{name} diaper for #{child.name}"]
    }
  end

  defp name(kind, child),
    do: %{name: "#{child.name}'s #{kind}", nicknames: ["#{child.name} #{kind}"]}

  defp model({:diaper, _name}), do: "diaper"
  defp model(kind), do: to_string(kind)

  # Deliberately no `OnOff`: "turn everything off" must not end a sleep.
  defp capabilities(:sleep) do
    %{
      type: "action.devices.types.SWITCH",
      traits: ["action.devices.traits.StartStop"],
      attributes: %{pausable: false}
    }
  end

  defp capabilities(:bottle) do
    %{
      type: "action.devices.types.FAUCET",
      traits: ["action.devices.traits.Dispense"],
      attributes: %{
        supportedDispenseItems:
          for name <- Map.keys(@items) do
            %{
              item_name: name,
              item_name_synonyms: [%{lang: "en", synonyms: [name]}],
              supported_units: ["MILLILITERS", "FLUID_OUNCES", "OUNCES"],
              default_portion: %{amount: @default_ml, unit: "MILLILITERS"}
            }
          end
      }
    }
  end

  defp capabilities({:diaper, _name}) do
    %{
      type: "action.devices.types.SCENE",
      traits: ["action.devices.traits.Scene"],
      # A logged diaper is undone in Trygg, not by voice.
      attributes: %{sceneReversible: false}
    }
  end

  defp state(scope, :sleep, child),
    do: %{online: true, isRunning: running_sleep(scope, child) != nil}

  defp state(_scope, :bottle, _child) do
    %{
      online: true,
      dispenseItems:
        for(name <- Map.keys(@items), do: %{itemName: name, isCurrentlyDispensing: false})
    }
  end

  # A scene has no state of its own.
  defp state(_scope, {:diaper, _name}, _child), do: %{online: true}

  defp running_sleep(scope, child),
    do: scope |> Log.running_timers(child) |> Enum.find(&(&1.type == :sleep))

  ## Commands ---------------------------------------------------------------

  defp run(_scope, nil, _executions, _key), do: error("deviceNotFound")

  defp run(scope, {kind, child}, executions, key) do
    executions
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {execution, index}, :ok ->
      params = execution["params"] || %{}

      case execute(scope, {kind, execution["command"]}, child, params, {key, index}) do
        {:ok, _entry} -> {:cont, :ok}
        {:error, code} -> {:halt, {:error, code}}
      end
    end)
    |> case do
      :ok -> %{status: "SUCCESS", states: state(scope, kind, child)}
      {:error, code} -> error(code)
    end
  end

  defp execute(scope, {:sleep, @start_stop}, child, %{"start" => true}, _key) do
    if running_sleep(scope, child),
      do: {:error, "alreadyStarted"},
      else: scope |> Log.start_timer(child, :sleep) |> logged()
  end

  defp execute(scope, {:sleep, @start_stop}, child, %{"start" => false}, _key) do
    case running_sleep(scope, child) do
      nil -> {:error, "alreadyStopped"}
      entry -> scope |> Log.stop_timer(entry) |> logged()
    end
  end

  defp execute(scope, {:bottle, @dispense}, child, %{"amount" => amount} = params, key)
       when is_number(amount) do
    with {:ok, contents} <- contents(params["item"]),
         {:ok, ml} <- to_ml(amount, params["unit"]),
         :ok <- check_amount(ml) do
      data = %{"amount_ml" => ml, "bottle_contents" => contents}

      scope
      |> Log.create_entry_once(child, :feeding, entry_uuid(key), %{"data" => data})
      |> logged()
    end
  end

  defp execute(_scope, {:bottle, @dispense}, _child, _params, _key),
    do: {:error, "genericDispenseNotSupported"}

  defp execute(_scope, {{:diaper, _}, @activate_scene}, _child, %{"deactivate" => true}, _key),
    do: {:error, "functionNotSupported"}

  defp execute(scope, {{:diaper, name}, @activate_scene}, child, _params, key) do
    data = %{"kind" => Map.fetch!(@diapers, name)}

    scope
    |> Log.create_entry_once(child, :diaper, entry_uuid(key), %{"data" => data})
    |> logged()
  end

  defp execute(_scope, _command, _child, _params, _key), do: {:error, "functionNotSupported"}

  defp logged({:ok, entry}), do: {:ok, entry}
  defp logged({:error, _changeset}), do: {:error, "hardError"}

  # Leaving the item out ("dispense 150 ml from ...") is as unspecific as "milk".
  defp contents(nil), do: {:ok, nil}

  defp contents(item) do
    case Map.fetch(@items, item) do
      {:ok, contents} -> {:ok, contents}
      :error -> {:error, "functionNotSupported"}
    end
  end

  defp to_ml(amount, "MILLILITERS"), do: {:ok, amount}

  # People say "4 ounces of milk" and mean fluid ounces.
  defp to_ml(amount, unit) when unit in ["FLUID_OUNCES", "OUNCES"],
    do: {:ok, Units.from_display(amount, :volume, :imperial)}

  defp to_ml(_amount, _unit), do: {:error, "dispenseUnitNotSupported"}

  defp check_amount(ml) when ml < @min_ml, do: {:error, "dispenseAmountBelowLimit"}
  defp check_amount(ml) when ml > @max_ml, do: {:error, "dispenseAmountAboveLimit"}
  defp check_amount(_ml), do: :ok

  # The same command in the same request always gets the same id, so a request
  # that Google delivers again doesn't log a second bottle.
  defp entry_uuid(key) do
    <<uuid::binary-size(16), _::binary>> = :crypto.hash(:sha256, :erlang.term_to_binary(key))
    Ecto.UUID.load!(uuid)
  end

  defp error(code), do: %{status: "ERROR", errorCode: code}

  defp list(value) when is_list(value), do: value
  defp list(_), do: []
end
