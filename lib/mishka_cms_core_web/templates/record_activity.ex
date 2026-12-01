# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Templates.RecordActivity do
  @moduledoc """
  The story of one record on its page (`MishkaCmsCore.Activity.RecordEntry`): a short list, newest
  first, each line a button with its dot (the entry's severity, or its tone for a change), its
  sentence, under it an email's subject or where the entry is filed, and how long ago, that opens the table's drawer with all the entry
  keeps (`MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer`). Show older brings the next page.

  A template of `mishka_gervaz` with no filter, header or pager of its own, so it sits in any card of
  a record's page: the placeholder lines of the first read, the empty and error states (with Retry)
  and the overlays, the drawer among them.
  """

  use MishkaGervaz.Table.Behaviours.Template
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCoreWeb.Templates.ActivityTimeline
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :record_activity

  @impl true
  def label, do: dgettext("mishka_gervaz", "Record activity")

  @impl true
  def icon, do: "hero-clock"

  @impl true
  def description, do: dgettext("mishka_gervaz", "What happened to one record, newest first")

  @impl true
  def features, do: [:paginate]

  @impl true
  def default_options, do: []

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mishka-record-activity" data-role="record-activity">
      <div :if={@state.has_initial_data? or @state.loading == :loaded}>
        <ul
          id={"#{@static.stream_name}"}
          phx-update="stream"
          aria-busy={to_string(@state.loading == :loading)}
          class={[
            "m-0 flex list-none flex-col gap-0.5 p-0 transition-opacity",
            (@state.loading == :loading and @state.loading_type == :reset) && "opacity-60"
          ]}
        >
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
            myself={@myself}
          />
        </ul>
        <.render_empty :if={@empty?} static={@static} state={@state} myself={@myself} />
        <.render_error :if={@failed?} static={@static} state={@state} myself={@myself} />
        <div :if={not @empty? and not @failed?} class="flex justify-center pt-1">
          <Shared.render_load_more static={@static} state={@state} myself={@myself} />
        </div>
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @doc "One entry: a button with its dot, sentence, where it is filed and its age."
  @impl true
  def render_item(assigns) do
    record = assigns.record

    assigns =
      assign(
        assigns,
        :dot,
        ActivityTimeline.dot_class(tone(record)) || ActivityTimeline.dot_class(:info)
      )

    ~H"""
    <li id={@id}>
      <button
        type="button"
        data-role="record-activity-entry"
        data-kind={@record.kind}
        data-severity={@record.severity}
        phx-click="open_drawer"
        phx-value-action="open"
        phx-value-id={@record.id}
        phx-target={@myself}
        aria-haspopup="dialog"
        class="flex w-full cursor-pointer items-start gap-[9px] rounded-lg border-0 bg-transparent px-1 py-1.5 text-start text-inherit transition-colors hover:bg-[#faf9f6]"
      >
        <span class={["mt-[5px] size-[7px] flex-none rounded-full", @dot]}></span>
        <span class="min-w-0 flex-[1_1_auto]">
          <span
            dir="auto"
            class="block text-[12.5px] font-semibold text-[#1b1a18] [overflow-wrap:anywhere]"
          >
            {@record.message}
          </span>
          <span
            dir="auto"
            data-role="record-activity-note"
            class="block truncate text-[11.5px] font-medium text-[#8a877f]"
          >
            {note(@record)}
          </span>
        </span>
        <span class="flex-none font-mono text-[12px] text-[#5c5a54]">
          {age(@record.inserted_at)}
        </span>
      </button>
    </li>
    """
  end

  @doc "A record nothing happened to yet: the table's `empty_state` message."
  @impl true
  def render_empty(assigns) do
    assigns =
      assign(
        assigns,
        :message,
        case get_in(assigns.static.config, [:empty_state, :message]) do
          text when is_binary(text) ->
            Gettext.dgettext(MishkaCmsCore.Gettext, "mishka_gervaz", text)

          _none ->
            dgettext("mishka_gervaz", "Nothing happened yet.")
        end
      )

    ~H"""
    <p data-role="record-activity-empty" class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
      {@message}
    </p>
    """
  end

  @doc "The line under an entry's sentence: an email's subject, else where the entry is filed."
  @spec note(map()) :: String.t() | nil
  def note(%{kind: :email, payload: %{"subject" => subject}})
      when is_binary(subject) and subject != "",
      do: subject

  def note(record), do: record.resource_label

  # A change colours by what it did, anything else by its severity (`ActivityTimeline.dot_class/1`).
  defp tone(%{tone: tone}) when is_atom(tone) and not is_nil(tone), do: tone
  defp tone(%{severity: severity}), do: severity

  @doc "How long ago `at` was, in a few characters: `now`, `5m`, `3h`, `2d`, else the date."
  @spec age(DateTime.t() | nil) :: String.t()
  def age(%DateTime{} = at) do
    seconds = DateTime.diff(DateTime.utc_now(), at)

    cond do
      seconds < 60 -> dgettext("mishka_gervaz", "now")
      seconds < 3600 -> dgettext("mishka_gervaz", "%{n}m", n: div(seconds, 60))
      seconds < 86_400 -> dgettext("mishka_gervaz", "%{n}h", n: div(seconds, 3600))
      seconds < 30 * 86_400 -> dgettext("mishka_gervaz", "%{n}d", n: div(seconds, 86_400))
      true -> MishkaCmsCore.Localized.date(at, :MMMd)
    end
  end

  def age(_at), do: ""
end
