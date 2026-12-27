defmodule Trygg.GoogleHome.Link do
  @moduledoc """
  A caregiver's Trygg account linked to their Google account.

  It starts out pending, holding only a short-lived one-time code. When Google
  exchanges the code it becomes active: the code is cleared and a refresh token
  takes its place. Only hashes of either are stored. See `Trygg.GoogleHome`.
  """
  use Ecto.Schema

  schema "google_home_links" do
    field :redirect_uri, :string
    field :code_hash, :binary
    field :code_expires_at, :utc_datetime
    field :refresh_token_hash, :binary

    belongs_to :user, Trygg.Accounts.User

    timestamps(type: :utc_datetime)
  end
end
