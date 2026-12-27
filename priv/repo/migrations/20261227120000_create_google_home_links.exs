defmodule Trygg.Repo.Migrations.CreateGoogleHomeLinks do
  use Ecto.Migration

  def change do
    create table(:google_home_links) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      # Where Google asked for the code to be sent; the exchange must repeat it.
      add :redirect_uri, :string, null: false
      # SHA-256 of the one-time code. Cleared once it has been exchanged.
      add :code_hash, :binary
      add :code_expires_at, :utc_datetime
      # SHA-256 of the refresh token. Set by the exchange; until then the link
      # is pending.
      add :refresh_token_hash, :binary

      timestamps(type: :utc_datetime)
    end

    create unique_index(:google_home_links, [:code_hash])
    create unique_index(:google_home_links, [:refresh_token_hash])
    create index(:google_home_links, [:user_id])
  end
end
