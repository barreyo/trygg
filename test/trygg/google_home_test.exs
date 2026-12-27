defmodule Trygg.GoogleHomeTest do
  use Trygg.DataCase, async: true

  import Trygg.AccountsFixtures

  alias Trygg.GoogleHome
  alias Trygg.GoogleHome.Link

  @redirect_uri "https://oauth-redirect.googleusercontent.com/r/trygg-test"

  setup do
    %{scope: user_scope_fixture()}
  end

  describe "valid_client?/2" do
    test "accepts our client with either of Google's redirect URLs for our project" do
      assert GoogleHome.valid_client?("google-test-client", @redirect_uri)

      assert GoogleHome.valid_client?(
               "google-test-client",
               "https://oauth-redirect-sandbox.googleusercontent.com/r/trygg-test"
             )
    end

    test "rejects other clients, projects and hosts" do
      refute GoogleHome.valid_client?("someone-else", @redirect_uri)
      refute GoogleHome.valid_client?("google-test-client", @redirect_uri <> "-2")
      refute GoogleHome.valid_client?("google-test-client", "https://evil.example/r/trygg-test")
      refute GoogleHome.valid_client?("google-test-client", nil)
    end
  end

  describe "exchange_code/2" do
    test "turns a code into a refresh token, once", %{scope: scope} do
      code = GoogleHome.authorize(scope, @redirect_uri)

      assert {:ok, link, refresh_token} = GoogleHome.exchange_code(code, @redirect_uri)
      assert link.user_id == scope.user.id
      assert {:ok, %{id: id}} = GoogleHome.fetch_by_refresh_token(refresh_token)
      assert id == link.id

      assert :error = GoogleHome.exchange_code(code, @redirect_uri)
    end

    test "refuses an expired code or another redirect URL", %{scope: scope} do
      code = GoogleHome.authorize(scope, @redirect_uri)
      assert :error = GoogleHome.exchange_code(code, "https://evil.example")

      past = DateTime.add(DateTime.utc_now(:second), -1)
      Repo.update_all(Link, set: [code_expires_at: past])
      assert :error = GoogleHome.exchange_code(code, @redirect_uri)
    end
  end

  test "authorizing again drops the unused code but keeps active links", %{scope: scope} do
    {:ok, active, _} =
      scope |> GoogleHome.authorize(@redirect_uri) |> GoogleHome.exchange_code(@redirect_uri)

    unused = GoogleHome.authorize(scope, @redirect_uri)
    _newer = GoogleHome.authorize(scope, @redirect_uri)

    assert :error = GoogleHome.exchange_code(unused, @redirect_uri)
    assert {:ok, _, _} = GoogleHome.fetch_link(active.id)
  end

  test "a pending or unlinked link grants nothing", %{scope: scope} do
    code = GoogleHome.authorize(scope, @redirect_uri)
    assert :error = GoogleHome.fetch_link(Repo.one!(Link).id)

    {:ok, link, refresh_token} = GoogleHome.exchange_code(code, @redirect_uri)
    assert {:ok, _, %{via: "Google Home"}} = GoogleHome.fetch_link(link.id)

    :ok = GoogleHome.unlink(link)
    assert :error = GoogleHome.fetch_link(link.id)
    assert :error = GoogleHome.fetch_by_refresh_token(refresh_token)
  end
end
