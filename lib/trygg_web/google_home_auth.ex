defmodule TryggWeb.GoogleHomeAuth do
  @moduledoc """
  Access tokens for the Google Home integration: signs them, and as a plug
  authenticates Google's fulfillment requests with them.

  A token is a signed `Trygg.GoogleHome.Link` id that lasts an hour. The link is
  looked up on every request, so unlinking takes effect immediately. The plug
  assigns `:current_scope` and `:google_home_link`; anything invalid is a `401`,
  which tells Google to refresh its token.
  """
  import Plug.Conn

  alias Trygg.GoogleHome

  @salt "google home access token"
  @max_age 3600

  @doc "How long an access token is valid, in seconds."
  def max_age, do: @max_age

  @doc "Signs an access token for the link."
  def sign(%GoogleHome.Link{id: id}), do: Phoenix.Token.sign(TryggWeb.Endpoint, @salt, id)

  def init(opts), do: opts

  def call(conn, _opts) do
    with true <- GoogleHome.enabled?(),
         [header] <- get_req_header(conn, "authorization"),
         [scheme, token] <- String.split(header, " ", parts: 2),
         "bearer" <- String.downcase(scheme),
         {:ok, link_id} <-
           Phoenix.Token.verify(TryggWeb.Endpoint, @salt, token, max_age: @max_age),
         {:ok, link, scope} <- GoogleHome.fetch_link(link_id) do
      conn |> assign(:google_home_link, link) |> assign(:current_scope, scope)
    else
      _ ->
        conn
        |> put_resp_header("www-authenticate", ~s(Bearer error="invalid_token"))
        |> put_resp_content_type("application/json")
        |> send_resp(401, Phoenix.json_library().encode!(%{error: "invalid_token"}))
        |> halt()
    end
  end
end
