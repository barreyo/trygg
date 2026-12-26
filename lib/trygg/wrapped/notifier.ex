defmodule Trygg.Wrapped.Notifier do
  @moduledoc """
  Emails every caregiver (owners and caregivers, not view-only members) that a
  child's wrapped video is ready.

  Each send is recorded on the report (`notified_user_ids`) straight after it
  goes out, so a retried job only reaches whoever it hadn't yet.
  """
  import Ecto.Query

  alias Trygg.Families.Child
  alias Trygg.Mailer
  alias Trygg.Mailer.Emails
  alias Trygg.Repo
  alias Trygg.Wrapped.Report

  @spec deliver(Report.t(), Child.t()) :: non_neg_integer()
  def deliver(%Report{silent: true}, _child), do: 0

  def deliver(%Report{} = report, %Child{} = child) do
    child = Repo.preload(child, memberships: :user)
    url = TryggWeb.Endpoint.url() <> "/c/#{child.id}/wrapped/#{report.id}"

    child.memberships
    |> Enum.filter(&(&1.role in [:owner, :caregiver] and &1.user))
    |> Enum.map(& &1.user)
    |> Enum.reject(&(&1.id in report.notified_user_ids))
    |> Enum.count(fn user ->
      case Mailer.deliver_content(
             user.email,
             Emails.wrapped_ready(%{child: child, data: report.data, url: url})
           ) do
        {:ok, _email} ->
          record(report, user.id)
          true

        {:error, _reason} ->
          false
      end
    end)
  end

  # Atomic append so two concurrent runs can't lose each other's entries.
  defp record(report, user_id) do
    from(r in Report,
      where: r.id == ^report.id,
      update: [
        set: [
          notified_user_ids:
            fragment(
              "array_append(array_remove(?, ?), ?)",
              r.notified_user_ids,
              ^user_id,
              ^user_id
            )
        ]
      ]
    )
    |> Repo.update_all([])
  end
end
