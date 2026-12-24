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
  it went: sent or still sending is info, no provider a warning, failed an error. Its user is the
  one whose action sent it (`MishkaCmsCore.Mail.deliver/2` `actor:`), System when the system sent it
  on its own. A master's email, which has no site, names the master site as the masters'
  (`MishkaCmsCore.Mail.masters_label/0`). Its drawer's facts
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
      site_label: site_label(row["site_id"]),
      user_id: row["user_id"],
      message: message(status, purpose, recipient),
      facts: facts(payload)
    }
  end

  defp site_label(nil), do: MishkaCmsCore.Mail.masters_label()
  defp site_label(_site_id), do: nil

  @doc """
  The drawer of an email's entry, as `MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer` draws
  a source's own: the subject over what it was for and when it was handed over; how it went as the
  tile's colour and chips (its status, its provider, its tries); the provider's reason in a red note
  when it failed; who it was sent to and the record it was about; how it went as a dotted list with
  times; the provider's id for it; and that its text is not kept. Its foot opens the record.

  Built from the entry: the record's label is the entry's `details` (`about`, read once by the
  drawer's read through the source that owns the record, `UnionSource.drawer_details/2`), else its
  resource in words.
  """
  @spec drawer(map()) :: map()
  def drawer(%{payload: %{} = payload} = entry) do
    status = Map.get(@statuses, payload["status"], :queued)
    kind = purpose(payload["purpose"])
    tries = tries(status, payload["attempts"])
    about = about(payload, entry)

    %{
      title: title(payload["subject"], kind),
      sub: kind <> " · " <> (stamp(entry.inserted_at) || "-"),
      icon: "hero-envelope",
      tone: tone(status),
      chips:
        Enum.reject(
          [
            {tone(status), MishkaCmsCore.Mail.status_label(status)},
            payload["provider"] && {:mute, payload["provider"]},
            {:mute,
             gettext(
               ".input {$count :number}\n.match $count\none {{{$count} try}}\n* {{{$count} tries}}",
               count: tries
             )}
          ],
          &(&1 in [nil, false])
        ),
      sections:
        Enum.reject(
          [
            failure(status, payload["error"]),
            %{
              title: gettext("Sent to"),
              rows: [
                {gettext("Address"), payload["recipient"] || "-", :mono},
                about_row(about),
                {gettext("Message"), kind}
              ]
            },
            %{title: gettext("How it went"), list: steps(status, payload, entry, tries)},
            %{
              title: gettext("Provider"),
              rows: [{gettext("Provider's id"), payload["message_id"] || "-", :mono}]
            },
            %{note: no_body(), tone: :mute}
          ],
          &is_nil/1
        ),
      actions: open_about(about)
    }
  end

  def drawer(_entry), do: %{}

  # The record an email is about: its label and page from the drawer's read, else its resource in
  # words with no page; `nil` for an email about nothing.
  defp about(_payload, %{details: %{about: {label, path}}}), do: {label, path}

  defp about(%{"about_resource" => resource, "about_id" => id}, _entry)
       when is_binary(resource) and is_binary(id),
       do: {MishkaCmsCore.Activity.Query.resource_label_of(resource), nil}

  defp about(_payload, _entry), do: nil

  defp about_row({label, path}) when is_binary(path), do: {gettext("About"), label, {:link, path}}
  defp about_row({label, nil}), do: {gettext("About"), label}
  defp about_row(nil), do: nil

  defp open_about({label, path}) when is_binary(path),
    do: [%{label: gettext("Open {$record}", record: label), path: path, primary?: true}]

  defp open_about(_about), do: []

  # An email handed over was tried at least once, whatever an older row counted.
  defp tries(:not_configured, attempts), do: attempts || 0
  defp tries(_status, attempts) when is_integer(attempts), do: max(attempts, 1)
  defp tries(_status, _none), do: 1

  defp failure(:failed, error) when is_binary(error) and error != "",
    do: %{note: error, tone: :danger}

  defp failure(_status, _error), do: nil

  # How it went, oldest first: handed to the provider, then the provider's answer.
  defp steps(:not_configured, _payload, entry, _tries) do
    [
      %{
        text: gettext("Not handed over: no email provider is set up"),
        at: entry.inserted_at,
        tone: :warn
      }
    ]
  end

  defp steps(status, payload, entry, tries) do
    provider = payload["provider"] || gettext("the provider")

    handed = %{
      text: gettext("Handed to {$provider}", provider: provider),
      sub: gettext("try {$count}", count: tries),
      at: entry.inserted_at,
      tone: :info
    }

    case answer(status) do
      nil ->
        [handed]

      {tone, words} ->
        [
          handed,
          %{
            text: gettext("Provider answered: {$answer}", answer: words),
            at: at(payload["updated_at"]) || entry.inserted_at,
            tone: tone
          }
        ]
    end
  end

  defp answer(:sent), do: {:ok, gettext("delivered to the provider")}
  defp answer(:failed), do: {:danger, gettext("refused")}
  defp answer(_queued), do: nil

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
    do: gettext("{$purpose} sent to {$to}", purpose: purpose, to: to)

  defp message(:failed, purpose, to),
    do: gettext("{$purpose} to {$to} failed", purpose: purpose, to: to)

  defp message(:not_configured, purpose, to),
    do: gettext("{$purpose} to {$to} was not sent: no email provider", purpose: purpose, to: to)

  defp message(_queued, purpose, to),
    do: gettext("{$purpose} is being sent to {$to}", purpose: purpose, to: to)

  defp look(:sent), do: {:emerald, :info}
  defp look(:failed), do: {:rose, :error}
  defp look(:not_configured), do: {:amber, :warn}
  defp look(_queued), do: {:indigo, :info}

  defp at(at) when is_binary(at) do
    case NaiveDateTime.from_iso8601(at) do
      {:ok, naive} -> Helpers.to_datetime(naive)
      _unreadable -> nil
    end
  end

  defp at(_none), do: nil

  defp stamp(at) when is_binary(at) do
    case NaiveDateTime.from_iso8601(at) do
      {:ok, naive} -> naive |> Helpers.to_datetime() |> stamp()
      _unreadable -> nil
    end
  end

  defp stamp(%DateTime{} = at), do: Localized.date(at) <> ", " <> Localized.time(at)
  defp stamp(_none), do: nil
end
