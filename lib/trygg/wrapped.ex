defmodule Trygg.Wrapped do
  @moduledoc """
  Monthly "wrapped" recaps: a Spotify-Wrapped style video for each month of a
  child's age (one month old, two months old, ...), generated automatically.

  A recap is stored as a `Trygg.Wrapped.Report`: the data the in-app player
  draws plus a compact `state` snapshot. The next month's report is built from
  its own stats *and* that snapshot, which is what lets it grade last month's
  projections ("1,000th diaper: projected Dec 25, actual Dec 28") without
  reaching back into the whole history. Reports are the memory.

  Timing. Month `k` is due on the child's `k`-month birthday
  (`Date.shift(birth_date, month: k)`) from `@ready_at` local time. It is
  computed as of the end of that day (or now, if earlier), so a job that runs
  late still produces the same recap. The first run for a child also
  backfills earlier months, silently (no banner, no email), so history and
  the report-card chain exist from day one.

  `Trygg.Wrapped.Worker` calls `run/1` on a cron schedule; everything here is
  idempotent.
  """
  import Ecto.Query

  require Logger

  alias Trygg.Accounts.Scope
  alias Trygg.Families
  alias Trygg.Families.Child
  alias Trygg.Notices
  alias Trygg.Repo
  alias Trygg.Wrapped.Builder
  alias Trygg.Wrapped.Notifier
  alias Trygg.Wrapped.Report
  alias Trygg.Wrapped.Stats
  alias Trygg.Wrapped.YearInReview

  # A recap is generated once the birthday is under way, so the day's bottles
  # and diapers are mostly in.
  @ready_at ~T[09:00:00]
  # Monthly recaps stop here; a toddler's diaper stats are not the point.
  @max_months 24
  # Fewer logged diapers + bottles than this and there is nothing to recap.
  @min_entries 20
  # The Home card shows for this long after a recap is announced.
  @card_days 14
  # ...and a birthday edition for longer.
  @birthday_days 14
  @birthday_card_days 30
  # Dismissing the card is permanent in practice.
  @dismiss_days 365 * 5

  def card_days, do: @card_days

  ## Generation

  @doc """
  Generates every recap that is due and missing for every child, then emails
  the caregivers about fresh ones. Returns the number of reports created.
  """
  @spec run(DateTime.t()) :: non_neg_integer()
  def run(now \\ DateTime.utc_now()) do
    from(c in Child, where: not is_nil(c.birth_date), preload: [memberships: :user])
    |> Repo.all()
    |> Enum.reduce(0, fn child, created -> created + run_child(child, now) end)
  end

  @doc """
  `run/1` for one child: used when someone opens the history page and the
  child is missing recaps (a child that existed before this feature, or whose
  birth date was just added).
  """
  @spec run_for(integer(), DateTime.t()) :: non_neg_integer()
  def run_for(child_id, now \\ DateTime.utc_now()) do
    case Repo.get(Child, child_id) do
      %Child{birth_date: %Date{}} = child ->
        child |> Repo.preload(memberships: :user) |> run_child(now)

      _ ->
        0
    end
  end

  defp run_child(child, now) do
    reports = ensure_reports(child, now)
    Enum.each(Repo.all(unannounced(child, now)), &Notifier.deliver(&1, child))
    length(reports)
  end

  @doc """
  Whether `child` is missing recaps it should already have (placeholders
  count as present).
  """
  @spec missing?(Child.t(), DateTime.t()) :: boolean()
  def missing?(child, now \\ DateTime.utc_now())
  def missing?(%Child{birth_date: nil}, _now), do: false

  def missing?(%Child{} = child, now) do
    due = due_month(child, now)
    due > 0 and Repo.aggregate(from(r in Report, where: r.child_id == ^child.id), :count) < due
  end

  # Announced (non-silent) reports whose caregivers haven't all been emailed
  # are retried; `Notifier.deliver/2` skips whoever already got it.
  defp unannounced(child, now) do
    from(r in Report,
      where: r.child_id == ^child.id and not r.silent,
      where: r.local_date >= ^Date.add(DateTime.to_date(now), -@birthday_card_days)
    )
  end

  @doc """
  Creates the missing recaps for `child` up to the latest month that is due at
  `now`. Returns the newly created reports (oldest first).
  """
  @spec ensure_reports(Child.t(), DateTime.t()) :: [Report.t()]
  def ensure_reports(%Child{birth_date: nil}, _now), do: []

  def ensure_reports(%Child{} = child, now) do
    case due_month(child, now) do
      0 ->
        []

      due ->
        have = from(r in Report, where: r.child_id == ^child.id, select: r.months) |> Repo.all()

        for k <- 1..due//1, k not in have, reduce: [] do
          acc ->
            case generate(child, k, now, due) do
              nil -> acc
              report -> acc ++ [report]
            end
        end
    end
  end

  @doc """
  The latest month of age whose recap is due for `child` at `now` (0 if none).
  """
  @spec due_month(Child.t(), DateTime.t()) :: non_neg_integer()
  def due_month(%Child{} = child, now) do
    local = DateTime.shift_zone!(now, child.timezone)
    today = DateTime.to_date(local)
    birth = child.birth_date

    guess = (today.year - birth.year) * 12 + today.month - birth.month

    k =
      guess
      |> Stream.iterate(&(&1 - 1))
      |> Enum.find(&(&1 <= 0 or not Date.after?(anniversary(birth, &1), today)))
      |> max(0)

    k =
      if k > 0 and anniversary(birth, k) == today and
           Time.before?(DateTime.to_time(local), @ready_at),
         do: k - 1,
         else: k

    min(k, @max_months)
  end

  @doc "The child's `k`-month birthday."
  def anniversary(birth_date, k), do: Date.shift(birth_date, month: k)

  # Builds and stores the recap for month `k`. `due` is the latest due month:
  # only that one (and only while the birthday is recent) is announced.
  defp generate(child, k, now, due) do
    birthday = anniversary(child.birth_date, k)
    as_of = as_of(child, birthday, now)
    prev = previous_state(child, k)
    history = history_states(child, k)
    prev_milestone = prev && get_in(prev, ["milestone", "n"])

    stats = Stats.collect(child, as_of, List.wrap(prev_milestone))
    enough? = stats.diaper_totals.total + stats.bottle_totals.feeds >= @min_entries

    {data, state} =
      if enough? do
        %{data: data, state: state} = Builder.build(stats, child, prev, k, history)
        {data, state}
      else
        {%{}, prev || %{}}
      end

    today = DateTime.shift_zone!(now, child.timezone) |> DateTime.to_date()

    # A birthday edition is announced for longer than a routine month.
    window = if YearInReview.birthday?(k), do: @birthday_days, else: 7
    silent = not enough? or k != due or Date.diff(today, birthday) > window

    attrs = %{
      child_id: child.id,
      months: k,
      as_of: DateTime.truncate(as_of, :second),
      local_date: birthday,
      data: data,
      state: state,
      silent: silent,
      notified_user_ids: [],
      inserted_at: DateTime.truncate(DateTime.utc_now(), :second),
      updated_at: DateTime.truncate(DateTime.utc_now(), :second)
    }

    case Repo.insert_all(Report, [attrs],
           on_conflict: :nothing,
           conflict_target: [:child_id, :months],
           returning: true
         ) do
      {1, [report]} ->
        Logger.info(
          "wrapped: generated #{k}-month recap for child #{child.id} (silent: #{silent})"
        )

        report

      _ ->
        nil
    end
  end

  # The end of the birthday (local), or now when that is earlier.
  defp as_of(child, birthday, now) do
    end_of_day =
      case DateTime.new(Date.add(birthday, 1), ~T[00:00:00], child.timezone) do
        {:ok, dt} -> dt
        {:ambiguous, first, _second} -> first
        {:gap, _before, after_gap} -> after_gap
      end
      |> DateTime.shift_zone!("Etc/UTC")

    Enum.min([end_of_day, now], DateTime)
  end

  # Every earlier recap's state, oldest first: the memory the birthday edition replays.
  defp history_states(child, k) do
    from(r in Report,
      where: r.child_id == ^child.id and r.months < ^k and r.state != ^%{},
      order_by: [asc: r.months],
      select: r.state
    )
    |> Repo.all()
  end

  # The state of the latest earlier recap that has one: what this month's
  # report card is scored against.
  defp previous_state(child, k) do
    from(r in Report,
      where: r.child_id == ^child.id and r.months < ^k and r.state != ^%{},
      order_by: [desc: r.months],
      limit: 1,
      select: r.state
    )
    |> Repo.one()
  end

  ## Reading

  @doc """
  Every recap `child` has, newest first: the announced ones and the ones
  backfilled silently for earlier months. Placeholders (too little data at the
  time) are left out.
  """
  def list_reports(%Scope{} = scope, %Child{} = child) do
    Families.authorize!(scope, child, :viewer)

    from(r in Report,
      where: r.child_id == ^child.id and r.data != ^%{},
      order_by: [desc: r.months]
    )
    |> Repo.all()
  end

  @doc "One recap of `child`; raises `Ecto.NoResultsError` if not found."
  def get_report!(%Scope{} = scope, %Child{} = child, id) do
    Families.authorize!(scope, child, :viewer)

    from(r in Report, where: r.id == ^id and r.child_id == ^child.id and r.data != ^%{})
    |> Repo.one!()
  end

  @doc """
  The recap to show as a card on Home: the newest announced one, recent enough
  and not dismissed by this caregiver. `nil` when there is none.
  """
  @spec home_card(Scope.t(), Child.t(), DateTime.t()) :: Report.t() | nil
  def home_card(%Scope{} = scope, %Child{} = child, now \\ DateTime.utc_now()) do
    Families.authorize!(scope, child, :viewer)
    cutoff = Date.add(DateTime.to_date(now), -@card_days)
    birthday_cutoff = Date.add(DateTime.to_date(now), -@birthday_card_days)

    report =
      from(r in Report,
        where:
          r.child_id == ^child.id and not r.silent and
            (r.local_date >= ^cutoff or
               (fragment("? % 12 = 0", r.months) and r.local_date >= ^birthday_cutoff)),
        order_by: [desc: r.months],
        limit: 1
      )
      |> Repo.one()

    if report && dismiss_key(report) not in Notices.dismissed(scope, child, now), do: report
  end

  @doc "Hides `report`'s Home card for this caregiver, permanently."
  def dismiss(%Scope{} = scope, %Child{} = child, %Report{} = report) do
    Notices.dismiss(scope, child, [dismiss_key(report)], DateTime.utc_now(), @dismiss_days)
    :ok
  end

  def dismiss_key(%Report{id: id}), do: "wrapped-#{id}"
end
