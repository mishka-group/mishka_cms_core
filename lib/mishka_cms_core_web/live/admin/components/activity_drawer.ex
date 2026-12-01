# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer do
  @moduledoc """
  The drawer an activity entry opens, on the Activity page (`MishkaCmsCore.Activity.ActivityEntry`)
  and in a record's story (`MishkaCmsCore.Activity.RecordEntry`), through gervaz's `:drawer` row
  action.

  By default it draws the entry's sentence over where it is filed, when it was and who did it, its
  severity as a chip, then what the entry keeps as facts (`facts`, never a value that may be a
  secret, `MishkaCmsCore.Activity.Helpers.facts/1`), and in the foot the link to the record's page
  and the buttons the installed union sources give the entry (`UnionSource.entry_links/2`).

  A source may draw its own drawer instead (`drawer/1`: the core's emails,
  `MishkaCmsCore.Activity.Sources.Mail.drawer/1`, and a union source's
  `MishkaCmsCore.Activity.Behaviours.UnionSource` `drawer/1`). It answers a spec built from the entry
  alone, so the drawer reads nothing more:

    * `:title`, `:sub` and `:icon`: the head;
    * `:tone` and `:chips` (`[{tone, label}]`): the tile's colour and the chips under the head;
    * `:error`: a sentence drawn in its own red block above the facts;
    * `:facts`: `[{label, value}]`, or `{label, value, :mono}` for an address or an id;
    * `:note`: a caption under the facts;
    * `:links`: `[{label, path}]`, drawn before the sources' own buttons.

  A key the spec leaves out takes the default.

  The drawer reads its entry again by id (`ActivityEntry.find/4`), which a source that does not
  narrow itself by a read's moment cannot answer, so its rows show no Details (`opens?/2`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Helpers
  alias MishkaCmsCore.Activity.Sources.Mail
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

  @doc """
  The drawer a source draws for `entry` (see the moduledoc), or `%{}` when it draws none: the core's
  emails, and a union source that answers `drawer/1`.
  """
  @spec spec(map()) :: map()
  def spec(%{source: "mail"} = entry), do: Mail.drawer(entry)

  def spec(%{source: source} = entry) when is_binary(source) and source not in @core_sources do
    case Enum.find(UnionSource.all(), &(&1.id() == source)) do
      nil -> %{}
      union -> UnionSource.drawer(union, entry)
    end
  end

  def spec(_entry), do: %{}

  @doc "The drawer's heading: the source's, else the entry's sentence."
  @spec title(map()) :: String.t()
  def title(entry), do: Map.get_lazy(spec(entry), :title, fn -> default_title(entry) end)

  defp default_title(%{message: message}) when is_binary(message) and message != "", do: message
  defp default_title(entry), do: entry.resource_label || gettext("Activity")

  @doc "The line under the heading: the source's, else where it is filed, when, and who did it."
  @spec sub(map()) :: String.t()
  def sub(entry) do
    Map.get_lazy(spec(entry), :sub, fn ->
      [entry.resource_label, Localized.datetime(entry.inserted_at), entry.actor_label]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(" · ")
    end)
  end

  @doc "The tile's icon: the source's, else an envelope for an email, else the action's."
  @spec icon(map()) :: String.t()
  def icon(entry), do: Map.get_lazy(spec(entry), :icon, fn -> default_icon(entry) end)

  defp default_icon(%{kind: :email}), do: "hero-envelope"
  defp default_icon(entry), do: Helpers.action_icon(entry.action)

  @doc "The tile's tone: the source's, else by the entry's severity."
  @spec tone(map()) :: :ok | :warn | :danger | :info
  def tone(entry), do: Map.get_lazy(spec(entry), :tone, fn -> severity_tone(entry) end)

  defp severity_tone(%{severity: :error}), do: :danger
  defp severity_tone(%{severity: :warn}), do: :warn
  defp severity_tone(%{severity: :skipped}), do: :info
  defp severity_tone(_info), do: :ok

  @doc "The chips: the source's, else the severity in words, then the entry's own badge."
  @spec chips(map()) :: [{atom(), String.t()} | String.t()]
  def chips(entry) do
    Map.get_lazy(spec(entry), :chips, fn ->
      severity = {severity_tone(entry), severity_label(entry.severity)}

      case entry.badge_label do
        label when is_binary(label) and label != "" -> [severity, label]
        _none -> [severity]
      end
    end)
  end

  @doc """
  The body: the source's error block, facts and caption, else the entry's facts, and for an email
  that its text is not kept.
  """
  @spec body(map()) :: Phoenix.LiveView.Rendered.t()
  def body(entry) do
    spec = spec(entry)

    assigns = %{
      error: spec[:error],
      facts: spec |> Map.get(:facts, entry.facts || []) |> Enum.map(&fact/1),
      note: Map.get_lazy(spec, :note, fn -> default_note(entry) end)
    }

    ~H"""
    <div data-role="activity-drawer" class="flex flex-col gap-3">
      <p
        :if={@error}
        data-role="activity-drawer-error"
        class="m-0 rounded-lg bg-[#fdf3f1] px-3 py-2 text-[12.5px] leading-snug text-[#c0473d] [overflow-wrap:anywhere]"
      >
        {@error}
      </p>
      <dl
        :if={@facts != []}
        data-role="activity-drawer-facts"
        class="m-0 grid grid-cols-[minmax(96px,auto)_1fr] gap-x-4 gap-y-2 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3"
      >
        <%= for {label, value, style} <- @facts do %>
          <dt class="text-[12px] font-medium text-[#8a877f]">{label}</dt>
          <dd
            dir="auto"
            data-role="activity-drawer-fact"
            class={[
              "m-0 text-[12.5px] font-semibold text-[#1b1a18] [overflow-wrap:anywhere]",
              style == :mono && "font-mono text-[12px]"
            ]}
          >
            {value}
          </dd>
        <% end %>
      </dl>
      <p
        :if={@facts == [] and is_nil(@error)}
        data-role="activity-drawer-empty"
        class="m-0 text-[12.5px] text-[#8a877f]"
      >
        {gettext("This entry keeps nothing more than its sentence.")}
      </p>
      <p
        :if={@note}
        data-role="activity-drawer-no-body"
        class="m-0 text-[12px] leading-snug text-[#8a877f]"
      >
        {@note}
      </p>
    </div>
    """
  end

  defp fact({label, value, style}), do: {label, value, style}
  defp fact({label, value}), do: {label, value, nil}

  defp default_note(%{kind: :email}), do: Mail.no_body()
  defp default_note(_entry), do: nil

  @doc """
  The foot: the source's links, else the record's page, then the buttons the installed sources
  give the entry.
  """
  @spec actions(map()) :: Phoenix.LiveView.Rendered.t() | nil
  def actions(entry) do
    own =
      Map.get_lazy(spec(entry), :links, fn ->
        List.wrap(entry.link && {gettext("Open"), entry.link})
      end)

    own = for {label, path} <- own, path = Helpers.local_path(path), do: {label, path}

    case own ++ UnionSource.entry_links(entry) do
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
