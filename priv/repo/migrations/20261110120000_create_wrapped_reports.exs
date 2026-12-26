defmodule Trygg.Repo.Migrations.CreateWrappedReports do
  use Ecto.Migration

  def change do
    # One "wrapped" recap per child per month of age. `data` is everything the
    # in-app player draws; `state` is the compact snapshot (totals, pace,
    # projections) the *next* month's report card is scored against, so each
    # report only ever needs the one before it.
    create table(:wrapped_reports) do
      add :child_id, references(:children, on_delete: :delete_all), null: false
      add :months, :integer, null: false
      add :as_of, :utc_datetime, null: false
      add :local_date, :date, null: false
      add :data, :map, null: false, default: %{}
      add :state, :map, null: false, default: %{}
      # Backfilled history: kept for context but never announced.
      add :silent, :boolean, null: false, default: false
      # Caregivers (user ids) already emailed, so a retried job never repeats.
      add :notified_user_ids, {:array, :integer}, null: false, default: []

      timestamps(type: :utc_datetime)
    end

    create unique_index(:wrapped_reports, [:child_id, :months])
  end
end
