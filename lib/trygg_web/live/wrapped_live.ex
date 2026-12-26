defmodule TryggWeb.WrappedLive do
  @moduledoc """
  A child's monthly "wrapped" recaps. `/c/:id/wrapped` opens the latest;
  `/c/:id/wrapped/:report_id` a specific month (the link in the email). The
  list underneath has every recap the child has, earlier months included, and
  each one plays in place.

  A child that predates the feature (or just got a birth date) has none yet.
  Opening the page asks for them to be generated and picks them up as they
  appear.
  """
  use TryggWeb, :live_view

  alias Phoenix.LiveView.JS
  alias Trygg.Wrapped
  alias Trygg.Wrapped.Worker

  @poll_ms 4_000
  @max_polls 15

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    child = socket.assigns.current_child

    generating? = connected?(socket) and Wrapped.missing?(child)

    if generating? do
      Oban.insert(Worker.new(%{child_id: child.id}))
      Process.send_after(self(), {:poll, 1}, @poll_ms)
    end

    {:ok,
     socket
     |> assign(:reports, Wrapped.list_reports(scope, child))
     |> assign(:generating?, generating?)}
  end

  @impl true
  def handle_info({:poll, n}, socket) do
    scope = socket.assigns.current_scope
    child = socket.assigns.current_child
    reports = Wrapped.list_reports(scope, child)
    still? = Wrapped.missing?(child) and n < @max_polls
    if still?, do: Process.send_after(self(), {:poll, n + 1}, @poll_ms)

    {:noreply,
     socket
     |> assign(:reports, reports)
     |> assign(:generating?, still?)
     |> assign_new_report(reports)}
  end

  # Nothing selected yet and the first recaps just showed up: play the newest.
  defp assign_new_report(%{assigns: %{report: nil}} = socket, [latest | _]),
    do: assign(socket, :report, latest)

  defp assign_new_report(socket, _reports), do: socket

  @impl true
  def handle_params(params, _uri, socket) do
    scope = socket.assigns.current_scope
    child = socket.assigns.current_child
    reports = socket.assigns.reports

    report =
      case params do
        %{"report_id" => id} -> Wrapped.get_report!(scope, child, id)
        _ -> List.first(reports)
      end

    {:noreply, assign(socket, :report, report)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      current_child={@current_child}
      children={@children}
      title="Wrapped"
      back={~p"/c/#{@current_child}"}
    >
      <div :if={@report} id="wrapped-page" class="mx-auto w-full max-w-xs pb-8 sm:max-w-sm">
        <.header>
          {@current_child.name}'s {@report.data["ageTitle"]}
          <:subtitle>{Calendar.strftime(@report.local_date, "%B %-d, %Y")}</:subtitle>
        </.header>
        <.wrapped_player
          id={"wrapped-player-#{@report.id}"}
          report={@report}
          child={@current_child}
          autoplay
          class="mt-4"
        />
      </div>

      <div
        :if={is_nil(@report)}
        id="wrapped-empty"
        class="mx-auto mt-8 max-w-sm rounded-box border border-base-300 bg-base-200 p-6 text-center"
      >
        <.icon name="hero-film" class="mx-auto size-8 opacity-60" />
        <%= if @generating? do %>
          <p class="mt-2 font-semibold">Putting {@current_child.name}'s recaps together…</p>
          <p class="mt-1 text-sm opacity-70">
            This takes a minute. They'll show up here as soon as they're ready.
          </p>
        <% else %>
          <p class="mt-2 font-semibold">No recaps yet</p>
          <p class="mt-1 text-sm opacity-70">
            {empty_text(@current_child)}
          </p>
        <% end %>
      </div>

      <p
        :if={@report && @generating?}
        id="wrapped-generating"
        class="mx-auto mt-4 max-w-sm text-center text-sm opacity-70"
      >
        Earlier months are still being put together…
      </p>

      <section :if={@reports != []} id="wrapped-history" class="mx-auto mt-6 max-w-sm pb-8">
        <h3 class="mb-2 text-sm font-semibold opacity-70">All recaps</h3>
        <ul class="divide-y divide-base-300 rounded-box border border-base-300 bg-base-200">
          <li :for={r <- @reports}>
            <.link
              id={"wrapped-history-#{r.id}"}
              patch={~p"/c/#{@current_child}/wrapped/#{r.id}"}
              phx-click={JS.dispatch("wrapped:top")}
              aria-current={@report && r.id == @report.id && "page"}
              class="flex items-center gap-3 p-3 aria-[current=page]:font-semibold"
            >
              <span class="w-6 text-center text-lg" aria-hidden="true">{badge(r)}</span>
              <span class="flex-1">
                {r.data["ageTitle"]}
                <span :if={holiday_name(r)} class="block text-xs font-normal opacity-70">
                  {holiday_name(r)}
                </span>
              </span>
              <span class="text-xs opacity-70">
                {Calendar.strftime(r.local_date, "%b %-d, %Y")}
              </span>
              <.icon
                name={if(@report && r.id == @report.id, do: "hero-play-solid", else: "hero-play")}
                class="size-4 opacity-60"
              />
            </.link>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  defp badge(%{data: %{"edition" => "year"}}), do: "🎂"
  defp badge(%{data: %{"holiday" => %{"emojis" => [emoji | _]}}}), do: emoji
  defp badge(_report), do: "🎬"

  defp holiday_name(%{data: %{"holiday" => %{"greeting" => greeting}}}), do: greeting
  defp holiday_name(_report), do: nil

  defp empty_text(%{birth_date: nil}),
    do: "Add a birth date in the child's details and the monthly recaps start from there."

  defp empty_text(child),
    do:
      "#{child.name}'s first wrapped video arrives on #{next_date(child)}, and a new one each month after that."

  defp next_date(child) do
    k = max(Wrapped.due_month(child, DateTime.utc_now()) + 1, 1)

    child.birth_date
    |> Wrapped.anniversary(k)
    |> Calendar.strftime("%B %-d")
  end
end
