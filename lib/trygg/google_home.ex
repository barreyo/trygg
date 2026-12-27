defmodule Trygg.GoogleHome do
  @moduledoc """
  Account linking for the Google Home integration: which Google client may
  connect, and the codes and refresh tokens behind each `Trygg.GoogleHome.Link`.
  What Google can then ask for is in `Trygg.GoogleHome.Fulfillment`.

  This is the OAuth 2.0 authorization code flow Google requires. A signed-in
  caregiver approves (`authorize/2`), Google swaps the code for a refresh token
  (`exchange_code/2`), and uses that to get short-lived access tokens, which the
  web layer signs. An access token only names a link, so deleting the link cuts
  Google off at once.

  Off unless `:client_id`, `:client_secret` and `:project_id` are all configured.
  """

  import Ecto.Query, warn: false

  alias Trygg.Accounts.{Scope, User}
  alias Trygg.GoogleHome.Link
  alias Trygg.Repo

  # What entries are credited to (`logged_via`): a speaker doesn't say who spoke.
  @integration_name "Google Home"

  @code_ttl_seconds 600

  # Google sends people back to one of these, followed by the project id.
  @redirect_hosts [
    "https://oauth-redirect.googleusercontent.com",
    "https://oauth-redirect-sandbox.googleusercontent.com"
  ]

  @doc "The origins an approval may redirect to."
  def redirect_hosts, do: @redirect_hosts

  @doc "Whether the integration has been set up on this server."
  def enabled?, do: Enum.all?([:client_id, :client_secret, :project_id], &(config(&1) != nil))

  @doc "Whether an authorization request comes from our Google project."
  def valid_client?(client_id, redirect_uri) do
    enabled?() and client_id == config(:client_id) and
      redirect_uri in Enum.map(@redirect_hosts, &"#{&1}/r/#{config(:project_id)}")
  end

  @doc "Checks the credentials Google sends to the token endpoint."
  def authenticate_client(client_id, client_secret)
      when is_binary(client_id) and is_binary(client_secret) do
    if enabled?() and Plug.Crypto.secure_compare(client_id, config(:client_id)) and
         Plug.Crypto.secure_compare(client_secret, config(:client_secret)),
       do: :ok,
       else: :error
  end

  def authenticate_client(_, _), do: :error

  @doc """
  Records that the user approved linking and returns the one-time code to send
  back to Google. Codes the user was given earlier but never used are dropped.
  """
  def authorize(%Scope{user: %User{id: user_id}}, redirect_uri) do
    code = random_token()

    Repo.delete_all(from l in Link, where: l.user_id == ^user_id and is_nil(l.refresh_token_hash))

    Repo.insert!(%Link{
      user_id: user_id,
      redirect_uri: redirect_uri,
      code_hash: hash(code),
      code_expires_at: DateTime.add(now(), @code_ttl_seconds)
    })

    code
  end

  @doc """
  Exchanges a one-time code for a refresh token. `:error` if the code is
  unknown, used, expired or was issued for another `redirect_uri`.
  """
  def exchange_code(code, redirect_uri) when is_binary(code) and is_binary(redirect_uri) do
    refresh_token = random_token()
    now = now()

    # One statement, so a code can't be used twice by concurrent requests.
    {_count, links} =
      Repo.update_all(
        from(l in Link,
          where:
            l.code_hash == ^hash(code) and l.redirect_uri == ^redirect_uri and
              l.code_expires_at > ^now,
          select: l
        ),
        set: [
          code_hash: nil,
          code_expires_at: nil,
          refresh_token_hash: hash(refresh_token),
          updated_at: now
        ]
      )

    case links do
      [link] -> {:ok, link, refresh_token}
      [] -> :error
    end
  end

  def exchange_code(_, _), do: :error

  @doc "Finds the link a refresh token belongs to."
  def fetch_by_refresh_token(token) when is_binary(token) do
    case Repo.get_by(Link, refresh_token_hash: hash(token)) do
      nil -> :error
      link -> {:ok, link}
    end
  end

  def fetch_by_refresh_token(_), do: :error

  @doc """
  The active link with this id and the scope it grants: the linked user, with
  whatever access they have right now, credited to the integration.
  """
  def fetch_link(id) do
    query =
      from l in Link,
        where: l.id == ^id and not is_nil(l.refresh_token_hash),
        preload: :user

    case Repo.one(query) do
      nil -> :error
      link -> {:ok, link, Scope.for_integration(link.user, @integration_name)}
    end
  end

  @doc "Unlinks the account; Google's tokens for it stop working."
  def unlink(%Link{id: id}) do
    Repo.delete_all(from l in Link, where: l.id == ^id)
    :ok
  end

  defp config(key) do
    case Application.get_env(:trygg, __MODULE__, [])[key] do
      "" -> nil
      value -> value
    end
  end

  defp random_token, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  defp hash(token), do: :crypto.hash(:sha256, token)
  defp now, do: DateTime.utc_now(:second)
end
