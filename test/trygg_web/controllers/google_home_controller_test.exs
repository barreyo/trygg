defmodule TryggWeb.GoogleHomeControllerTest do
  use TryggWeb.ConnCase, async: true

  import Trygg.FamiliesFixtures

  alias Trygg.{GoogleHome, Log}

  @redirect_uri "https://oauth-redirect.googleusercontent.com/r/trygg-test"
  @request %{
    "client_id" => "google-test-client",
    "redirect_uri" => @redirect_uri,
    "state" => "opaque+state/=",
    "response_type" => "code"
  }
  @client %{"client_id" => "google-test-client", "client_secret" => "google-test-secret"}

  defp callback_params(conn) do
    url = redirected_to(conn)
    assert String.starts_with?(url, @redirect_uri <> "?")
    url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
  end

  defp exchange(params),
    do: post(build_conn(), ~p"/google-home/token", Map.merge(@client, params))

  defp link(scope) do
    code = GoogleHome.authorize(scope, @redirect_uri)

    exchange(%{
      "grant_type" => "authorization_code",
      "code" => code,
      "redirect_uri" => @redirect_uri
    })
    |> json_response(200)
  end

  defp intent(access_token, intent, payload \\ %{}) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> access_token)
    |> put_req_header("content-type", "application/json")
    |> post(
      ~p"/google-home/fulfillment",
      Jason.encode!(%{
        requestId: "req-1",
        inputs: [%{intent: "action.devices." <> intent, payload: payload}]
      })
    )
  end

  describe "authorize, signed out" do
    test "asks to sign in and comes back to the same request", %{conn: conn} do
      conn = get(conn, ~p"/google-home/authorize?#{@request}")
      assert redirected_to(conn) == ~p"/users/log-in"

      return_to = URI.parse(get_session(conn, :user_return_to))
      assert return_to.path == "/google-home/authorize"
      assert URI.decode_query(return_to.query) == @request
    end
  end

  describe "authorize, signed in" do
    setup :register_and_log_in_user

    test "asks for consent, allowing the form to end at Google", %{conn: conn} do
      conn = get(conn, ~p"/google-home/authorize?#{@request}")
      document = conn |> html_response(200) |> LazyHTML.from_document()

      assert [_] = document |> LazyHTML.query("#google-home-link-form") |> Enum.to_list()

      assert [cancel] =
               document |> LazyHTML.query("#google-home-cancel") |> LazyHTML.attribute("href")

      assert %{"error" => "access_denied", "state" => "opaque+state/="} =
               URI.decode_query(URI.parse(cancel).query)

      [csp] = get_resp_header(conn, "content-security-policy")
      assert csp =~ "form-action 'self' https://oauth-redirect.googleusercontent.com"
    end

    test "approving returns a working code and the state", %{conn: conn, user: user} do
      assert %{"code" => code, "state" => "opaque+state/="} =
               conn |> post(~p"/google-home/authorize", @request) |> callback_params()

      assert {:ok, %{user_id: user_id}, _} = GoogleHome.exchange_code(code, @redirect_uri)
      assert user_id == user.id
    end

    test "never redirects to an address that isn't ours", %{conn: conn} do
      for bad <- [
            %{"redirect_uri" => "https://evil.example/"},
            %{"client_id" => "someone-else"},
            %{"response_type" => "token"}
          ] do
        params = Map.merge(@request, bad)
        assert conn |> get(~p"/google-home/authorize", params) |> html_response(400)
        assert conn |> post(~p"/google-home/authorize", params) |> html_response(400)
      end
    end
  end

  describe "token" do
    setup :register_and_log_in_user

    test "refreshes access tokens", %{scope: scope} do
      assert %{"refresh_token" => refresh, "token_type" => "Bearer", "expires_in" => 3600} =
               link(scope)

      assert %{"access_token" => access} =
               exchange(%{"grant_type" => "refresh_token", "refresh_token" => refresh})
               |> json_response(200)

      assert access |> intent("SYNC") |> json_response(200)
    end

    test "is invalid_grant for a wrong secret, code or grant type", %{scope: scope} do
      code = GoogleHome.authorize(scope, @redirect_uri)

      good = %{
        "grant_type" => "authorization_code",
        "code" => code,
        "redirect_uri" => @redirect_uri
      }

      for bad <- [
            %{"client_secret" => "wrong"},
            %{"code" => "wrong"},
            %{"grant_type" => "password"},
            %{"grant_type" => "refresh_token", "refresh_token" => "wrong"}
          ] do
        assert %{"error" => "invalid_grant"} =
                 good |> Map.merge(bad) |> exchange() |> json_response(400)
      end
    end
  end

  describe "fulfillment" do
    setup :register_and_log_in_user

    test "logs a bottle end to end", %{scope: scope} do
      child = child_fixture(scope, %{name: "Astrid"})
      %{"access_token" => access} = link(scope)

      assert %{"requestId" => "req-1", "payload" => %{"agentUserId" => _, "devices" => devices}} =
               access |> intent("SYNC") |> json_response(200)

      bottle = Enum.find(devices, &(&1["name"]["name"] == "Astrid's bottle"))

      assert %{"payload" => %{"commands" => [%{"status" => "SUCCESS"}]}} =
               access
               |> intent("EXECUTE", %{
                 commands: [
                   %{
                     devices: [%{id: bottle["id"]}],
                     execution: [
                       %{
                         command: "action.devices.commands.Dispense",
                         params: %{amount: 150, unit: "MILLILITERS", item: "milk"}
                       }
                     ]
                   }
                 ]
               })
               |> json_response(200)

      assert [%{type: :feeding}] = Log.list_entries(scope, child)
    end

    test "is a 401 without a valid token, and after unlinking", %{scope: scope} do
      assert "nonsense" |> intent("SYNC") |> json_response(401)

      %{"access_token" => access, "refresh_token" => refresh} = link(scope)
      assert access |> intent("DISCONNECT") |> json_response(200) == %{}
      assert access |> intent("SYNC") |> json_response(401)

      assert exchange(%{"grant_type" => "refresh_token", "refresh_token" => refresh})
             |> json_response(400)
    end

    test "is a 400 for a malformed request", %{scope: scope} do
      %{"access_token" => access} = link(scope)

      assert build_conn()
             |> put_req_header("authorization", "Bearer " <> access)
             |> post(~p"/google-home/fulfillment", %{})
             |> json_response(400)
    end
  end
end
