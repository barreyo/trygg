defmodule TryggWeb.GoogleHomeController do
  @moduledoc """
  The three URLs Google Home is configured with (see `docs/google-home.md`):

    * `GET /google-home/authorize` — the caregiver, signed in to Trygg, is asked
      whether to link; `POST` is their yes, and sends them back to Google with a
      one-time code
    * `POST /google-home/token` — Google trades that code, and later its refresh
      token, for access tokens
    * `POST /google-home/fulfillment` — voice commands, as smart home intents
  """
  use TryggWeb, :controller

  alias Trygg.GoogleHome
  alias Trygg.GoogleHome.Fulfillment
  alias TryggWeb.GoogleHomeAuth

  plug :verify_client when action in [:new, :create]

  def new(conn, params) do
    render(conn, :new,
      page_title: "Link Google Home",
      form:
        Phoenix.Component.to_form(
          Map.take(params, ~w(client_id redirect_uri state response_type))
        ),
      cancel_url: callback_url(params, error: "access_denied")
    )
  end

  def create(conn, params) do
    code = GoogleHome.authorize(conn.assigns.current_scope, params["redirect_uri"])
    redirect(conn, external: callback_url(params, code: code))
  end

  def token(conn, params) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with :ok <- GoogleHome.authenticate_client(params["client_id"], params["client_secret"]),
         {:ok, link, extra} <- grant(params) do
      json(
        conn,
        Map.merge(extra, %{
          token_type: "Bearer",
          access_token: GoogleHomeAuth.sign(link),
          expires_in: GoogleHomeAuth.max_age()
        })
      )
    else
      # Google asks for this one error whatever was wrong.
      :error -> conn |> put_status(:bad_request) |> json(%{error: "invalid_grant"})
    end
  end

  def fulfillment(conn, %{"inputs" => [%{"intent" => "action.devices.DISCONNECT"} | _]}) do
    GoogleHome.unlink(conn.assigns.google_home_link)
    json(conn, %{})
  end

  def fulfillment(conn, %{
        "requestId" => request_id,
        "inputs" => [%{"intent" => intent} = input | _]
      }) do
    payload =
      Fulfillment.handle(conn.assigns.current_scope, request_id, intent, input["payload"] || %{})

    json(conn, %{requestId: request_id, payload: payload})
  end

  def fulfillment(conn, _params),
    do: conn |> put_status(:bad_request) |> json(%{payload: %{errorCode: "protocolError"}})

  defp grant(%{"grant_type" => "authorization_code"} = params) do
    with {:ok, link, refresh_token} <-
           GoogleHome.exchange_code(params["code"], params["redirect_uri"]),
         do: {:ok, link, %{refresh_token: refresh_token}}
  end

  defp grant(%{"grant_type" => "refresh_token"} = params) do
    with {:ok, link} <- GoogleHome.fetch_by_refresh_token(params["refresh_token"]),
         do: {:ok, link, %{}}
  end

  defp grant(_params), do: :error

  # Never redirect to an address we haven't checked: that would hand the code to
  # whoever made up the link.
  defp verify_client(%{params: params} = conn, _opts) do
    if params["response_type"] == "code" and
         GoogleHome.valid_client?(params["client_id"], params["redirect_uri"]) do
      conn
    else
      conn
      |> put_status(:bad_request)
      |> render(:invalid, page_title: "Link Google Home")
      |> halt()
    end
  end

  defp callback_url(params, query) do
    query = if params["state"], do: query ++ [state: params["state"]], else: query
    params["redirect_uri"] <> "?" <> URI.encode_query(query)
  end
end
