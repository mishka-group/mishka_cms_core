# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer do
  @moduledoc """
  The drawer an activity entry opens, on the Activity page (`MishkaCmsCore.Activity.ActivityEntry`)
  and in a record's story (`MishkaCmsCore.Activity.RecordEntry`), through gervaz's `:drawer` row
  action: the entry's sentence over where it is filed, when it was and who did it, its severity as a
  chip, then what the entry keeps as facts (`facts`: an email's address, provider and tries, a
  change's plain values; never a value that may be a secret, `MishkaCmsCore.Activity.Helpers.facts/1`).
  An email says its text is not kept. The foot carries the link to the record's page and the buttons
  the installed union sources give the entry (`UnionSource.entry_links/2`).

  The drawer reads its entry again by id (`ActivityEntry.find/4`), which a source that does not
  narrow itself by a read's moment cannot answer, so its rows show no Details (`opens?/2`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Helpers
  alias MishkaCmsCore.Localized

  @core_sources ~w(version event draft job mail)

  @doc """
  The head of the drawer, as gervaz's `:drawer` row action takes it (`drawer ActivityDrawer.head()`):
  the title, the line under it, the icon, the tone, the chips and the foot's buttons, each read off
  the entry.
  """
  @spec head() :: keyword()
  def head do
    [
      title: &__MODULE__.title/1,
      sub: &__MODULE__.sub/1,
      icon: &__MODULE__.icon/1,
      tone: &__MODULE__.tone/1,
      chips: &__MODULE__.chips/1,
      actions: &__MODULE__.actions/1
    ]
  end

  @doc "Whether `entry`'s Details is drawn: its source can read it again for the drawer."
  @spec opens?(map(), term()) :: boolean()
  def opens?(%{source: source}, _state) when source in @core_sources, do: true

  def opens?(%{source: source}, _state) when is_binary(source),
    do: Enum.any?(UnionSource.all(), &(&1.id() == source and UnionSource.scoped?(&1)))

  def opens?(_entry, _state), do: false

  @doc "The drawer's heading: the entry's sentence."
  @spec title(map()) :: String.t()
  def title(%{message: message}) when is_binary(message) and message != "", do: message
  def title(entry), do: entry.resource_label || gettext("Activity")

  @doc "The line under the heading: where it is filed, when, and who did it."
  @spec sub(map()) :: String.t()
  def sub(entry) do
    [entry.resource_label, Localized.datetime(entry.inserted_at), entry.actor_label]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  @doc "The tile's icon: an envelope for an email, else the action's."
  @spec icon(map()) :: String.t()
  def icon(%{kind: :email}), do: "hero-envelope"
  def icon(entry), do: Helpers.action_icon(entry.action)

  @doc "The tile's tone, by the entry's severity."
  @spec tone(map()) :: :ok | :warn | :danger | :info
  def tone(%{severity: :error}), do: :danger
  def tone(%{severity: :warn}), do: :warn
  def tone(%{severity: :skipped}), do: :info
  def tone(_info), do: :ok

  @doc "The chips: the severity in words, then the entry's own badge."
  @spec chips(map()) :: [{atom(), String.t()} | String.t()]
  def chips(entry) do
    severity = {tone(entry), severity_label(entry.severity)}

    case entry.badge_label do
      label when is_binary(label) and label != "" -> [severity, label]
      _none -> [severity]
    end
  end

  @doc "The facts the entry keeps, and for an email that its text is not kept."
  @spec body(map()) :: Phoenix.LiveView.Rendered.t()
  def body(entry) do
    assigns = %{entry: entry, facts: entry.facts || []}

    ~H"""
    <div data-role="activity-drawer" class="flex flex-col gap-3">
      <dl
        :if={@facts != []}
        data-role="activity-drawer-facts"
        class="m-0 grid grid-cols-[minmax(96px,auto)_1fr] gap-x-4 gap-y-2 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3"
      >
        <%= for {label, value} <- @facts do %>
          <dt class="text-[12px] font-medium text-[#8a877f]">{label}</dt>
          <dd
            dir="auto"
            class="m-0 text-[12.5px] font-semibold text-[#1b1a18] [overflow-wrap:anywhere]"
          >
            {value}
          </dd>
        <% end %>
      </dl>
      <p
        :if={@facts == []}
        data-role="activity-drawer-empty"
        class="m-0 text-[12.5px] text-[#8a877f]"
      >
        {gettext("This entry keeps nothing more than its sentence.")}
      </p>
      <p
        :if={@entry.kind == :email}
        data-role="activity-drawer-no-body"
        class="m-0 text-[12px] leading-snug text-[#8a877f]"
      >
        {gettext(
          "The text of an email is not kept: some emails carry a sign-in link that must not be stored."
        )}
      </p>
    </div>
    """
  end

  @doc "The foot: the record's page, then the buttons the installed sources give the entry."
  @spec actions(map()) :: Phoenix.LiveView.Rendered.t() | nil
  def actions(entry) do
    links =
      List.wrap(entry.link && {gettext("Open"), entry.link}) ++ UnionSource.entry_links(entry)

    case links do
      [] ->
        nil

      links ->
        assigns = %{links: links}

        ~H"""
        <div class="flex flex-wrap gap-2">
          <.link
            :for={{label, path} <- @links}
            navigate={path}
            data-role="activity-drawer-link"
            class="inline-flex h-9 items-center gap-1.5 rounded-[10px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-semibold text-[#4f4bcc] hover:border-[#dcdbf5] hover:bg-[#eeedfb]"
          >
            {label}
          </.link>
        </div>
        """
    end
  end

  defp severity_label(:error), do: gettext("Error")
  defp severity_label(:warn), do: gettext("Warning")
  defp severity_label(:skipped), do: gettext("Skipped")
  defp severity_label(_info), do: gettext("Info")
end
