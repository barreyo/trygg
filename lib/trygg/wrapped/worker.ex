defmodule Trygg.Wrapped.Worker do
  @moduledoc """
  Oban worker that runs `Trygg.Wrapped.run/0`: generate whatever monthly
  "wrapped" recaps are due and email the caregivers. Enqueued on a cron
  schedule (hourly in production); unique so overlapping ticks collapse. With a
  `child_id` arg it does the same for one child, enqueued when someone opens
  the history page and recaps are missing.
  """
  use Oban.Worker,
    queue: :reminders,
    max_attempts: 3,
    unique: [period: {30, :minutes}, states: [:available, :scheduled, :executing]]

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(5)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"child_id" => child_id}}) do
    Trygg.Wrapped.run_for(child_id)
    :ok
  end

  def perform(_job) do
    Trygg.Wrapped.run()
    :ok
  end
end
