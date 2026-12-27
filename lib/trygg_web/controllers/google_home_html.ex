defmodule TryggWeb.GoogleHomeHTML do
  @moduledoc "The page where a caregiver agrees to link Trygg to Google."
  use TryggWeb, :html

  def new(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} title="Link to Google">
      <div class="text-center py-10">
        <.icon name="hero-microphone" class="size-12 mx-auto text-primary" />
        <h1 class="text-2xl font-semibold tracking-tight mt-4">Link Trygg to Google</h1>
        <p class="opacity-70 mt-2">
          Log bottles and sleep by voice. You're signed in as <span class="font-medium">{@current_scope.user.email}</span>.
        </p>
        <ul class="text-left text-sm opacity-80 mt-6 space-y-2 list-disc pl-5">
          <li>Google sees the names of the children you can log for, and whether they are asleep.</li>
          <li>Anyone who can talk to your speakers can log for them.</li>
          <li>You can unlink at any time in the Google Home app.</li>
        </ul>
        <p class="text-sm opacity-70 mt-6">
          By linking, you are authorizing Google to control your devices. See <.link
            href="https://policies.google.com/privacy"
            target="_blank"
            rel="noopener"
            class="link"
          >Google's Privacy Policy</.link>.
        </p>
        <.form for={@form} id="google-home-link-form" action={~p"/google-home/authorize"} class="mt-8">
          <input
            :for={field <- [:client_id, :redirect_uri, :state, :response_type]}
            type="hidden"
            name={@form[field].name}
            value={@form[field].value}
          />
          <.button id="google-home-approve" type="submit" variant="primary" class="px-8">
            Agree and link
          </.button>
          <.button id="google-home-cancel" variant="ghost" href={@cancel_url}>Cancel</.button>
        </.form>
      </div>
    </Layouts.app>
    """
  end

  def invalid(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} title="Link to Google" back={~p"/"}>
      <div id="google-home-invalid" class="text-center py-10">
        <.icon name="hero-x-circle" class="size-12 mx-auto opacity-40" />
        <h1 class="text-xl font-semibold mt-4">This link doesn't work</h1>
        <p class="opacity-70 mt-2">Start again from the Google Home app.</p>
      </div>
    </Layouts.app>
    """
  end
end
