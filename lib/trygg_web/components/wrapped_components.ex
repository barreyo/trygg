defmodule TryggWeb.WrappedComponents do
  @moduledoc """
  The monthly "wrapped" video player and its Home card.

  The video is drawn on a canvas by the `WrappedPlayer` hook
  (`assets/js/hooks/wrapped_player.js`) from the report's data, which is put
  in the page as JSON: nothing is fetched and no video file exists. The hook
  owns everything inside the player, so it is `phx-update="ignore"`.
  """
  use Phoenix.Component
  use TryggWeb, :verified_routes

  import TryggWeb.CoreComponents, only: [icon: 1]

  alias Trygg.Families.Child
  alias Trygg.Wrapped.Report

  attr :id, :string, required: true
  attr :report, Report, required: true
  attr :child, Child, required: true
  attr :autoplay, :boolean, default: false

  attr :controls, :boolean,
    default: true,
    doc: "replay and save buttons under the video (the Home card has its own links)"

  attr :class, :any, default: nil

  def wrapped_player(assigns) do
    assigns = assign(assigns, :filename, filename(assigns.child, assigns.report))

    ~H"""
    <div
      id={@id}
      phx-hook="WrappedPlayer"
      phx-update="ignore"
      data-report={Jason.encode!(@report.data)}
      data-autoplay={to_string(@autoplay)}
      data-filename={@filename}
      data-state="idle"
      data-sound={if(@controls, do: "on", else: "off")}
      data-sound-state={if(@controls, do: "on", else: "off")}
      class={["group", @class]}
    >
      <div class="relative aspect-[9/16] w-full overflow-hidden rounded-box bg-base-300 shadow-md">
        <canvas
          data-wrapped-canvas
          width="1080"
          height="1920"
          class="size-full"
          aria-label={"#{@child.name}'s #{@report.data["ageTitle"]} wrapped, an animated recap"}
        ></canvas>
        <button
          type="button"
          data-wrapped-toggle
          aria-label="Play or pause"
          class="absolute inset-0 grid place-items-center cursor-pointer"
        >
          <span class="grid size-14 place-items-center rounded-full bg-base-100/85 text-base-content shadow transition-opacity group-data-[state=playing]:opacity-0 group-data-[state=recording]:opacity-0">
            <.icon name="hero-play-solid" class="size-7 ml-0.5" />
          </span>
        </button>
        <button
          :if={@controls}
          type="button"
          data-wrapped-sound
          id={"#{@id}-sound"}
          aria-label="Sound on or off"
          class="absolute right-2 top-2 grid size-10 cursor-pointer place-items-center rounded-full bg-black/45 text-white shadow backdrop-blur-sm transition hover:bg-black/60"
        >
          <.icon name="hero-speaker-wave" class="size-5 group-data-[sound-state=off]:hidden" />
          <.icon
            name="hero-speaker-x-mark"
            class="hidden size-5 group-data-[sound-state=off]:inline-block"
          />
        </button>
        <div class="absolute inset-x-0 bottom-0 h-1 bg-black/15">
          <div data-wrapped-bar class="h-full w-0 bg-primary"></div>
        </div>
      </div>
      <div :if={@controls} class="mt-3 flex flex-wrap items-center justify-center gap-2">
        <button type="button" data-wrapped-restart class="btn btn-sm btn-ghost">
          <.icon name="hero-arrow-path" class="size-4" /> Replay
        </button>
        <button
          type="button"
          data-wrapped-save
          class="btn btn-sm btn-primary group-data-[state=recording]:btn-disabled"
        >
          <.icon name="hero-arrow-down-tray" class="size-4" /> Save video
        </button>
      </div>
      <p data-wrapped-note class="mt-2 min-h-4 text-center text-xs opacity-70" role="status"></p>
    </div>
    """
  end

  attr :report, Report, required: true
  attr :child, Child, required: true

  @doc "The Home card: a small player, the headline, a way in and a way out."
  def wrapped_card(assigns) do
    ~H"""
    <div
      id="wrapped-card"
      class="glance-pop mb-4 flex items-center gap-4 rounded-[var(--radius-card)] border-2 border-primary/30 bg-primary/10 p-3"
    >
      <.wrapped_player
        id={"wrapped-card-player-#{@report.id}"}
        report={@report}
        child={@child}
        controls={false}
        class="w-24 shrink-0 sm:w-28"
      />
      <div class="min-w-0 flex-1">
        <p class="text-xs font-semibold uppercase tracking-wide text-primary">
          {card_label(@report)}
        </p>
        <p class="text-base font-bold leading-tight">
          <%= if year?(@report) do %>
            {@child.name} is {@report.data["ageTitle"]} old! The whole year, wrapped
          <% else %>
            {@child.name}'s {@report.data["ageTitle"]} wrapped is ready
          <% end %>
        </p>
        <p class="mt-0.5 text-sm leading-snug opacity-80">
          <%= if year?(@report) do %>
            A full year in one video, month by month.
          <% else %>
            The month in numbers, with a few surprises.
          <% end %>
        </p>
        <.link
          id="wrapped-card-open"
          navigate={~p"/c/#{@child}/wrapped/#{@report.id}"}
          class="mt-1 inline-flex items-center gap-0.5 text-sm text-primary underline underline-offset-2"
        >
          Watch full screen <.icon name="hero-arrow-right" class="size-3" />
        </.link>
      </div>
      <button
        id="wrapped-card-dismiss"
        type="button"
        phx-click="dismiss_wrapped"
        phx-value-id={@report.id}
        class="btn btn-ghost btn-xs btn-circle -mr-1 -mt-1 shrink-0 self-start"
        aria-label="Dismiss"
      >
        <.icon name="hero-x-mark" class="size-4" />
      </button>
    </div>
    """
  end

  defp year?(%Report{data: data}), do: data["edition"] == "year"

  defp card_label(%Report{data: %{"edition" => "year"}}), do: "🎂 Birthday edition"

  defp card_label(%Report{
         data: %{"holiday" => %{"emojis" => [emoji | _], "greeting" => greeting}}
       }),
       do: "#{emoji} #{greeting}"

  defp card_label(_report), do: "New"

  defp filename(%Child{name: name}, %Report{months: months}) do
    slug =
      name
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/u, "-")
      |> String.trim("-")

    "#{if slug == "", do: "wrapped", else: slug}-#{months}-month-wrapped"
  end
end
