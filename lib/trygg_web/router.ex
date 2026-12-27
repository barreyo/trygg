defmodule TryggWeb.Router do
  use TryggWeb, :router

  import Oban.Web.Router
  import TryggWeb.UserAuth

  @secure_browser_headers %{
    "content-security-policy" =>
      "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; connect-src 'self' wss: ws:; font-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'",
    "permissions-policy" => "camera=(), microphone=(), geolocation=()",
    "referrer-policy" => "strict-origin-when-cross-origin"
  }

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {TryggWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, @secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  # Dev-only (mailbox preview): relax `frame-ancestors 'none'` to 'self'.
  def allow_same_origin_frames(conn, _opts) do
    csp =
      String.replace(
        @secure_browser_headers["content-security-policy"],
        "frame-ancestors 'none'",
        "frame-ancestors 'self'"
      )

    Plug.Conn.put_resp_header(conn, "content-security-policy", csp)
  end

  pipeline :same_origin_frames do
    plug :allow_same_origin_frames
  end

  # Same as :browser, but also accepts "pdf": the reports export route's URL
  # ends in .pdf, which Plug resolves to that format, so it needs its own
  # entry pipeline rather than loosening :accepts for every browser route.
  pipeline :browser_pdf do
    plug :accepts, ["html", "pdf"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {TryggWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, @secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  # The REST API. Authenticated by a family API token (`Trygg.ApiTokens`), not
  # a browser session — so no session, CSRF or secure-browser-headers plugs.
  pipeline :api do
    plug :accepts, ["json"]
    plug TryggWeb.ApiAuth
  end

  # Google Home's voice commands. Authenticated by the access token of a linked
  # account (`TryggWeb.GoogleHomeAuth`), never a browser session.
  pipeline :google_home do
    plug TryggWeb.GoogleHomeAuth
  end

  # Approving the link is a form post that redirects to Google, which browsers
  # block under `form-action 'self'`.
  def allow_google_form_redirect(conn, _opts) do
    csp =
      String.replace(
        @secure_browser_headers["content-security-policy"],
        "form-action 'self'",
        Enum.join(["form-action 'self'" | Trygg.GoogleHome.redirect_hosts()], " ")
      )

    Plug.Conn.put_resp_header(conn, "content-security-policy", csp)
  end

  pipeline :google_form_redirect do
    plug :allow_google_form_redirect
  end

  scope "/api/v1", TryggWeb.Api do
    pipe_through :api

    get "/children", ChildController, :index
    get "/children/:id", ChildController, :show

    get "/children/:child_id/entries", EntryController, :index
    post "/children/:child_id/entries", EntryController, :create
    post "/children/:child_id/entries/:id/stop", EntryController, :stop
    delete "/children/:child_id/entries/:id", EntryController, :delete

    get "/devices", DeviceController, :index
    post "/devices/:hardware_id/readings", DeviceController, :create

    get "/firmware/button", FirmwareController, :show
    get "/firmware/button/image", FirmwareController, :image
  end

  # Called by Google's servers, so no session or CSRF. The token endpoint checks
  # Google's client secret itself: it is where access tokens come from.
  scope "/google-home", TryggWeb do
    post "/token", GoogleHomeController, :token
  end

  scope "/google-home", TryggWeb do
    pipe_through :google_home

    post "/fulfillment", GoogleHomeController, :fulfillment
  end

  # Oban Web dashboard. Open in dev (like LiveDashboard); in production it is
  # behind HTTP Basic Auth and only mounted when OBAN_DASHBOARD_USER /
  # OBAN_DASHBOARD_PASSWORD are set — see `TryggWeb.ObanDashboardAuth`.
  scope "/" do
    pipe_through [:browser, TryggWeb.ObanDashboardAuth]

    oban_dashboard("/oban")
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:trygg, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: TryggWeb.Telemetry

      get "/emails", TryggWeb.EmailPreviewController, :index
      get "/emails/:name", TryggWeb.EmailPreviewController, :show
    end

    # The mailbox preview embeds each email in a same-origin iframe, which the
    # browser pipeline's `frame-ancestors 'none'` would block.
    scope "/dev" do
      pipe_through [:browser, :same_origin_frames]

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", TryggWeb do
    pipe_through [:browser_pdf, :require_authenticated_user]

    # Plain controller (not a LiveView): streams the Reports tab as a PDF.
    # Same session auth as the LiveViews; the child is membership-scoped.
    get "/c/:id/reports.pdf", ReportPdfController, :show
  end

  # Where Google sends a caregiver to link their account. Plain controller: it
  # ends in a redirect to Google. `:require_authenticated_user` signs them in
  # first and brings them back here.
  scope "/google-home", TryggWeb do
    pipe_through [:browser, :require_authenticated_user, :google_form_redirect]

    get "/authorize", GoogleHomeController, :new
    post "/authorize", GoogleHomeController, :create
  end

  scope "/", TryggWeb do
    pipe_through [:browser, :require_authenticated_user]

    # Streams a log entry's attached photo. Membership-scoped like the log itself.
    get "/c/:id/log/:entry_id/photo", PhotoController, :show

    # Web Push subscription registration for the installed PWA. Not a LiveView
    # event: the service-worker/PushManager flow that calls these isn't bound
    # to a live socket.
    post "/push/subscriptions", PushSubscriptionController, :create
    delete "/push/subscriptions", PushSubscriptionController, :delete

    # Batch-sync log entries captured while the PWA was offline. Plain JSON,
    # not a LiveView event: the offline queue is flushed with a bare `fetch`
    # once the device reconnects. Membership-scoped like the log itself.
    post "/c/:id/log/entries", LogSyncController, :create

    live_session :require_authenticated_user,
      on_mount: [
        {TryggWeb.UserAuth, :require_authenticated},
        {TryggWeb.ChildScope, :assign_child}
      ] do
      live "/", DashboardLive, :index
      live "/children", ChildLive.Index, :index
      live "/children/new", ChildLive.Index, :new
      live "/children/:id/edit", ChildLive.Index, :edit

      live "/c/:id", DashboardLive, :show
      live "/c/:id/log", TimelineLive, :index
      live "/c/:id/sleep", SleepLive, :index
      live "/c/:id/sleep/toolkit", SleepToolkitLive, :index
      live "/c/:id/sleep/schedule", SleepScheduleLive, :index
      live "/c/:id/sleep/plan", SleepPlanLive, :index
      live "/c/:id/sleep/playbooks", SleepPlaybooksLive, :index
      live "/c/:id/sleep/night", SleepNightLive, :index
      live "/c/:id/vitals", VitalsLive, :index
      live "/c/:id/reports", ReportsLive, :index
      live "/c/:id/wrapped", WrappedLive, :index
      live "/c/:id/wrapped/:report_id", WrappedLive, :show
      live "/c/:id/caregivers", CaregiverLive, :index
      live "/c/:id/devices", DevicesLive, :index
      live "/c/:id/devices/:device_id", DeviceLive, :show

      live "/invites/:token", InviteLive, :show
      live "/preferences", PreferencesLive, :edit

      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
    end
  end

  scope "/", TryggWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{TryggWeb.UserAuth, :mount_current_scope}] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete
  end
end
