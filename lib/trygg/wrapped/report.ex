defmodule Trygg.Wrapped.Report do
  @moduledoc """
  One monthly "wrapped" recap for a child (the 1-month, 2-month, ... video).

    * `data` — everything the in-app player draws (see `Trygg.Wrapped.Builder`).
    * `state` — the snapshot the following month's report card is scored
      against (totals, pace, year projection, next milestone, weight).
    * `local_date` — the child's local date the recap is "as of".
    * `silent` — backfilled history: kept as context, never shown or emailed.
  """
  use Ecto.Schema

  schema "wrapped_reports" do
    field :months, :integer
    field :as_of, :utc_datetime
    field :local_date, :date
    field :data, :map, default: %{}
    field :state, :map, default: %{}
    field :silent, :boolean, default: false
    field :notified_user_ids, {:array, :integer}, default: []

    belongs_to :child, Trygg.Families.Child

    timestamps(type: :utc_datetime)
  end
end
