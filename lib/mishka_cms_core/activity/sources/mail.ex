# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.Sources.Mail do
  @moduledoc """
  The emails the CMS sent, as entries of the activity log: one row of `MishkaCmsCore.Mail.Delivery`
  each, read by the mail branch of `MishkaCmsCore.Activity.Query` (kind `:email`).

  The sentence says what the email was for and to whom ("Receipt sent to ada@example.com"); the
  purpose reads as an installed union source names it (`UnionSource.purpose_label/2`, the store's
  "Receipt"), else as the mail log does (`MishkaCmsCore.Mail.purpose_label/1`). Its severity is how
  it went: sent or still sending is info, no provider a warning, failed an error. Its drawer's facts
  are all the mail log keeps of it (`facts/1`), never the body, which the CMS does not keep: a
  sign-in email carries a token.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Helpers
  alias MishkaCmsCore.Localized

  @statuses %{
    "sent" => :sent,
    "queued" => :queued,
    "failed" => :failed,
    "not_configured" => :not_configured
  }

  @doc "One row of the mail branch as an entry of the log."
  @spec entry_from_row(map()) :: map()
  def entry_from_row(row) do
    payload = row["payload"] || %{}
    status = Map.get(@statuses, row["action"], :queued)
    purpose = purpose(payload["purpose"])
    recipient = payload["recipient"] || ""
    {badge_tone, severity} = look(status)

    %{
      id: "mail-#{row["event_id"]}",
      resource_label: gettext("Email"),
      action: status,
      severity: severity,
      tone: nil,
      badge_label: gettext("EMAIL"),
      badge_tone: badge_tone,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: nil,
      message: message(status, purpose, recipient),
      facts: facts(payload)
    }
  end

  @doc """
  The drawer of an email's entry, as `MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer` draws
  a source's own: the subject over what it was for and when it was handed over, how it went as the
  tile's colour and a chip, the provider's reason in its own block when it failed, then all the mail
  log keeps (the address and the provider's id in a fixed-width face) and that its text is not kept.
  Built from the entry's payload alone, so opening it reads nothing.
  """
  @spec drawer(map()) :: map()
  def drawer(%{payload: %{} = payload} = entry) do
    status = Map.get(@statuses, payload["status"], :queued)
    kind = purpose(payload["purpose"])

    %{
      title: title(payload["subject"], kind),
      sub: kind <> " · " <> (stamp(entry.inserted_at) || "-"),
      icon: "hero-envelope",
      tone: tone(status),
      chips: [{tone(status), MishkaCmsCore.Mail.status_label(status)}],
      error: blank(payload["error"]),
      facts: [
        {gettext("To"), payload["recipient"] || "-", :mono},
        {gettext("Kind"), kind},
        {gettext("Status"), MishkaCmsCore.Mail.status_label(status)},
        {gettext("Provider"), payload["provider"] || "-"},
        {gettext("Provider's id"), payload["message_id"] || "-", :mono},
        {gettext("Tries"), to_string(payload["attempts"] || 0)},
        {gettext("Handed over"), stamp(entry.inserted_at) || "-"},
        {gettext("Last answer"), stamp(payload["updated_at"]) || "-"}
      ],
      note: no_body()
    }
  end

  def drawer(_entry), do: %{}

  @doc "The caption an email's drawer ends with: its text is not kept."
  @spec no_body() :: String.t()
  def no_body,
    do:
      gettext(
        "The text of an email is not kept: some emails carry a sign-in link that must not be stored."
      )

  defp title(subject, _kind) when is_binary(subject) and subject != "", do: subject
  defp title(_subject, kind), do: kind

  defp tone(:sent), do: :ok
  defp tone(:failed), do: :danger
  defp tone(:not_configured), do: :warn
  defp tone(_queued), do: :info

  defp blank(text) when is_binary(text) and text != "", do: text
  defp blank(_none), do: nil

  @doc "What an email was for, in words: an installed source's name for it, else the mail log's."
  @spec purpose(String.t() | nil) :: String.t()
  def purpose(nil), do: gettext("Email")

  def purpose(purpose),
    do: UnionSource.purpose_label(purpose) || MishkaCmsCore.Mail.purpose_label(purpose)

  @doc """
  All the mail log keeps of one email, as `{label, value}` facts: the address, what it was for, the
  subject, how it went, the provider and its id for the email, the tries, when it was handed over
  and when the provider last answered, and the provider's reason when it failed.
  """
  @spec facts(map()) :: [{String.t(), String.t()}]
  def facts(payload) do
    status = Map.get(@statuses, payload["status"], :queued)

    [
      {gettext("To"), payload["recipient"]},
      {gettext("Kind"), purpose(payload["purpose"])},
      {gettext("Subject"), payload["subject"]},
      {gettext("Status"), MishkaCmsCore.Mail.status_label(status)},
      {gettext("Provider"), payload["provider"]},
      {gettext("Provider's id"), payload["message_id"]},
      {gettext("Tries"), to_string(payload["attempts"] || 0)},
      {gettext("Last answer"), stamp(payload["updated_at"])},
      {gettext("Error"), payload["error"]}
    ]
    |> Enum.reject(fn {_label, value} -> value in [nil, ""] end)
  end

  defp message(:sent, purpose, to),
    do: gettext("%{purpose} sent to %{to}", purpose: purpose, to: to)

  defp message(:failed, purpose, to),
    do: gettext("%{purpose} to %{to} failed", purpose: purpose, to: to)

  defp message(:not_configured, purpose, to),
    do: gettext("%{purpose} to %{to} was not sent: no email provider", purpose: purpose, to: to)

  defp message(_queued, purpose, to),
    do: gettext("%{purpose} is being sent to %{to}", purpose: purpose, to: to)

  defp look(:sent), do: {:emerald, :info}
  defp look(:failed), do: {:rose, :error}
  defp look(:not_configured), do: {:amber, :warn}
  defp look(_queued), do: {:indigo, :info}

  defp stamp(at) when is_binary(at) do
    case NaiveDateTime.from_iso8601(at) do
      {:ok, naive} -> naive |> Helpers.to_datetime() |> stamp()
      _unreadable -> nil
    end
  end

  defp stamp(%DateTime{} = at), do: Localized.date(at) <> ", " <> Localized.time(at)
  defp stamp(_none), do: nil
end
