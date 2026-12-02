# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer do
  @moduledoc """
  The drawer an activity entry opens, on the Activity page (`MishkaCmsCore.Activity.ActivityEntry`)
  and in a record's story (`MishkaCmsCore.Activity.RecordEntry`), through gervaz's `:drawer` row
  action: gervaz draws its head (the icon tile, the title, the line under it and the chips) and its
  foot, and this module the body and the foot's buttons.

  ## The spec

  Every drawer is drawn from one spec (`spec/1`). A source may draw its own (`drawer/1`: the core's
  emails, `MishkaCmsCore.Activity.Sources.Mail.drawer/1`, and a union source's
  `MishkaCmsCore.Activity.Behaviours.UnionSource` `drawer/1`); a key it leaves out takes the
  default:

    * `:title`, `:sub` and `:icon`: the head;
    * `:tone`: the tile's colour, `:ok`, `:info`, `:warn`, `:danger` or `:mute`;
    * `:chips`: `[{tone, label}]`, or a plain label for a muted chip, as many as it says (how it
      went, the provider, "2 tries");
    * `:sections`: the body, one under the other, each one of:
      * `%{title: "Order", rows: [{label, value}]}`: label and value rows; a row may end with
        `:mono` (an address, a number, an id) or `{:link, path}` (the value opens that page), and a
        row with no value is left out;
      * `%{title: "How it went", list: [%{text: "Handed to Resend", sub: "try 1", at: at, tone: :ok}]}`:
        a dotted list, each item with its tone's dot, a line under it and its time at the right;
      * `%{note: "The provider refused it", tone: :danger}`: a tinted note, a red one for a failure
        at the top, a neutral one (`:mute`) for a caption;
      * `%{title: "Body", code: "{...}"}`: a block of fixed-width text;
    * `:actions`: the foot's buttons, `[%{label: "Open the order", path: path, primary?: true}]` or
      `{label, path}`, each a page of the same site it navigates to; the first is the primary one
      when none says so. The buttons installed sources give the entry follow
      (`UnionSource.entry_links/2`).

  The keys of the first spec, `:error` (a red note at the top), `:facts` (rows with no title),
  `:note` (a caption at the end) and `:links` (`[{label, path}]`), still draw as those sections and
  buttons.

  With no spec of its source, a drawer shows the entry's sentence over where it is filed, when and
  who; its severity as a chip; the facts it keeps (`facts`, never a value that may be a secret,
  `MishkaCmsCore.Activity.Helpers.facts/1`: never an id, a moment or a secret), its code and long
  text each in a block of its own (`Helpers.code_facts/1`, a template, a stylesheet), and who did
  it, in their own sections; and the record's page in its foot.

  ## What it reads

  The spec is built from the entry, so drawing it reads nothing. The drawer reads its entry again by
  id (`ActivityEntry.find/4`) once as it opens, and that read alone may add the entry's `details`
  (`UnionSource.drawer_details/2`: the record an email is about, a source's own small read). A source
  that does not narrow itself by a read's moment cannot answer that read, so its rows show no
  Details (`opens?/2`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Helpers
  alias MishkaCmsCore.Activity.Sources.Mail
  alias MishkaCmsCore.Localized

  @core_sources ~w(version event draft job mail)
  @tones [:ok, :info, :warn, :danger, :mute]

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
  The spec `entry`'s source draws (see "The spec"), or `%{}` when it draws none: the core's emails,
  and a union source that answers `drawer/1`.
  """
  @spec source_spec(map()) :: map()
  def source_spec(%{source: "mail"} = entry), do: Mail.drawer(entry)

  def source_spec(%{source: source} = entry)
      when is_binary(source) and source not in @core_sources do
    case Enum.find(UnionSource.all(), &(&1.id() == source)) do
      nil -> %{}
      union -> UnionSource.drawer(union, entry)
    end
  end

  def source_spec(_entry), do: %{}

  @doc """
  The whole drawer of `entry`, every key set: the source's spec over the defaults, its first keys
  turned into sections and buttons, every section and chip in the shape `body/1` draws.
  """
  @spec spec(map()) :: %{
          title: String.t(),
          sub: String.t(),
          icon: String.t(),
          tone: atom(),
          chips: [{atom(), String.t()}],
          sections: [map()],
          actions: [map()]
        }
  def spec(entry), do: draw(entry, source_spec(entry))

  @doc """
  The whole drawer of `entry` drawn from `own`, a source's spec (see "The spec"): `spec/1` with the
  spec given rather than asked of the entry's source.
  """
  @spec draw(map(), map()) :: map()
  def draw(entry, own) do
    %{
      title: Map.get_lazy(own, :title, fn -> default_title(entry) end),
      sub: Map.get_lazy(own, :sub, fn -> default_sub(entry) end),
      icon: Map.get_lazy(own, :icon, fn -> default_icon(entry) end),
      tone: tone_of(Map.get_lazy(own, :tone, fn -> severity_tone(entry) end)),
      chips: own |> Map.get_lazy(:chips, fn -> default_chips(entry) end) |> Enum.map(&chip/1),
      sections: own |> sections(entry) |> Enum.flat_map(&section/1),
      actions: actions_of(own, entry)
    }
  end

  @doc "The drawer's heading."
  @spec title(map()) :: String.t()
  def title(entry), do: spec(entry).title

  @doc "The line under the heading."
  @spec sub(map()) :: String.t()
  def sub(entry), do: spec(entry).sub

  @doc "The tile's icon."
  @spec icon(map()) :: String.t()
  def icon(entry), do: spec(entry).icon

  @doc "The tile's tone."
  @spec tone(map()) :: atom()
  def tone(entry), do: spec(entry).tone

  @doc "The chips under the heading, each `{tone, label}`."
  @spec chips(map()) :: [{atom(), String.t()}]
  def chips(entry), do: spec(entry).chips

  defp default_title(%{message: message}) when is_binary(message) and message != "", do: message
  defp default_title(entry), do: entry.resource_label || gettext("Activity")

  defp default_sub(entry) do
    [entry.resource_label, Localized.datetime(entry.inserted_at), entry.actor_label]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp default_icon(%{kind: :email}), do: "hero-envelope"
  defp default_icon(entry), do: Helpers.action_icon(entry.action)

  defp severity_tone(%{severity: :error}), do: :danger
  defp severity_tone(%{severity: :warn}), do: :warn
  defp severity_tone(%{severity: :skipped}), do: :info
  defp severity_tone(_info), do: :ok

  defp default_chips(entry) do
    severity = {severity_tone(entry), severity_label(entry.severity)}

    case entry.badge_label do
      label when is_binary(label) and label != "" -> [severity, {:mute, label}]
      _none -> [severity]
    end
  end

  defp chip({tone, label}), do: {tone_of(tone), to_string(label)}
  defp chip(label), do: {:mute, to_string(label)}

  defp tone_of(tone) when tone in @tones, do: tone
  defp tone_of(tone) when tone in [:bad, :error, :failed], do: :danger
  defp tone_of(tone) when tone in [:warning, :amber], do: :warn
  defp tone_of(tone) when tone in [:success, :done], do: :ok
  defp tone_of(_other), do: :info

  # -- the sections --------------------------------------------------------------------------------

  # The source's sections, with its first keys (`:error`, `:facts`, `:note`) where they drew; with
  # none of them, the entry's facts, its code and who did it.
  defp sections(own, entry) do
    case Enum.any?([:sections, :error, :facts, :note], &Map.has_key?(own, &1)) do
      true ->
        note(own[:error], :danger) ++
          List.wrap(own[:sections]) ++
          untitled_rows(own[:facts]) ++ note(own[:note], :mute)

      false ->
        default_sections(entry)
    end
  end

  # The entry's plain facts, its code and long text each in a block of its own, then who did it
  # (the head already says where and when).
  defp default_sections(entry) do
    code =
      for {label, text} <- Helpers.code_facts(Map.get(entry, :payload)),
          do: %{title: label, code: text}

    [%{title: gettext("Details"), rows: entry.facts || []}] ++
      code ++
      [
        %{
          title: gettext("Who"),
          rows: [{gettext("Done by"), entry.actor_label || Helpers.actor_label(%{}, nil)}]
        }
      ] ++
      note(default_note(entry), :mute)
  end

  defp default_note(%{kind: :email}), do: Mail.no_body()
  defp default_note(_entry), do: nil

  defp note(text, tone) when is_binary(text) and text != "", do: [%{note: text, tone: tone}]
  defp note(_none, _tone), do: []

  defp untitled_rows(rows) when is_list(rows) and rows != [], do: [%{rows: rows}]
  defp untitled_rows(_none), do: []

  # One section as `body/1` draws it, or none when it holds nothing to show.
  defp section(%{rows: rows} = section) do
    case rows |> List.wrap() |> Enum.flat_map(&row/1) do
      [] -> []
      rows -> [%{kind: :rows, title: section[:title], rows: rows}]
    end
  end

  defp section(%{list: items} = section) do
    case items |> List.wrap() |> Enum.flat_map(&item/1) do
      [] -> []
      items -> [%{kind: :list, title: section[:title], items: items}]
    end
  end

  defp section(%{note: note} = section) when is_binary(note) and note != "",
    do: [
      %{kind: :note, title: section[:title], note: note, tone: tone_of(section[:tone] || :mute)}
    ]

  defp section(%{code: code} = section) when is_binary(code) and code != "",
    do: [%{kind: :code, title: section[:title], code: code}]

  defp section(_empty), do: []

  defp row({label, value}), do: row({label, value, nil})

  defp row({label, value, style}) do
    case text(value) do
      "" -> []
      text -> [%{label: to_string(label), value: text, style: row_style(style)}]
    end
  end

  defp row(nil), do: []

  defp row_style(:mono), do: :mono
  defp row_style({:link, path}), do: link_style(Helpers.local_path(path))
  defp row_style(_plain), do: nil

  defp link_style(nil), do: nil
  defp link_style(path), do: {:link, path}

  defp item(%{text: text} = item) when is_binary(text) and text != "" do
    [
      %{
        text: text,
        sub: text(item[:sub]),
        at: at_text(item[:at]),
        tone: tone_of(item[:tone] || :mute)
      }
    ]
  end

  defp item(_empty), do: []

  defp at_text(%DateTime{} = at), do: Localized.datetime(at, :short)
  defp at_text(%NaiveDateTime{} = at), do: Localized.datetime(at, :short)
  defp at_text(at), do: text(at)

  defp text(nil), do: ""
  defp text(value) when is_binary(value), do: value
  defp text(value), do: to_string(value)

  # -- the foot ------------------------------------------------------------------------------------

  # The source's buttons (or its first `:links`), else the record's page; then those the installed
  # sources give the entry, each label once, the first the primary one when none says so.
  defp actions_of(own, entry) do
    listed =
      cond do
        Map.has_key?(own, :actions) -> List.wrap(own.actions)
        Map.has_key?(own, :links) -> List.wrap(own.links)
        true -> List.wrap(entry.link && {gettext("Open"), entry.link})
      end

    (listed ++ UnionSource.entry_links(entry))
    |> Enum.flat_map(&action/1)
    |> Enum.uniq_by(& &1.label)
    |> primary_first()
  end

  defp action({label, path}), do: action(%{label: label, path: path})

  defp action(%{label: label, path: path} = action) when is_binary(label) do
    case Helpers.local_path(path) do
      nil -> []
      path -> [%{label: label, path: path, primary?: Map.get(action, :primary?, false) == true}]
    end
  end

  defp action(_none), do: []

  defp primary_first([]), do: []

  defp primary_first([first | rest] = actions) do
    case Enum.any?(actions, & &1.primary?) do
      true -> actions
      false -> [%{first | primary?: true} | rest]
    end
  end

  # -- drawing -------------------------------------------------------------------------------------

  @doc """
  The body: the spec's sections one under the other (`sections/1`), or a caption when there are
  none.
  """
  @spec body(map()) :: Phoenix.LiveView.Rendered.t()
  def body(entry) do
    assigns = %{sections: spec(entry).sections}

    ~H"""
    <div data-role="activity-drawer" class="flex flex-col gap-[18px]">
      <.sections sections={@sections} />
      <p
        :if={@sections == []}
        data-role="activity-drawer-empty"
        class="m-0 text-[12.5px] text-[#8a877f]"
      >
        {gettext("This entry keeps nothing more than its sentence.")}
      </p>
    </div>
    """
  end

  attr :sections, :list,
    required: true,
    doc:
      "the sections of a spec as `spec/1` gives them (`kind` `:rows`, `:list`, `:note`, `:code`)"

  @doc """
  Draws the sections of a drawer in the admin's look: a small capital title over each, rows in a
  hairline box, a dotted list with times, a tinted note and a dark block of code. A page with a
  drawer of its own may draw its body with it too.
  """
  def sections(assigns) do
    ~H"""
    <div
      :for={section <- @sections}
      data-role="activity-drawer-section"
      data-kind={section.kind}
    >
      <div
        :if={section[:title]}
        data-role="activity-drawer-section-title"
        class="mb-2 text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#5c5a54]"
      >
        {section.title}
      </div>
      <.section_body section={section} />
    </div>
    """
  end

  attr :section, :map, required: true

  defp section_body(%{section: %{kind: :rows}} = assigns) do
    ~H"""
    <div
      data-role="activity-drawer-facts"
      class="overflow-hidden rounded-xl border border-[#ecebe6]"
    >
      <div
        :for={row <- @section.rows}
        class="flex items-baseline justify-between gap-3.5 border-b border-[#f4f3ef] px-3 py-[9px] text-[12.5px] last:border-b-0"
      >
        <span class="flex-none font-semibold text-[#6f6d68]">{row.label}</span>
        <span
          dir="auto"
          data-role="activity-drawer-fact"
          class={[
            "min-w-0 text-right font-bold text-[#17161a] [overflow-wrap:anywhere]",
            row.style == :mono && "font-mono text-[12px]"
          ]}
        >
          <.link
            :if={match?({:link, _path}, row.style)}
            navigate={elem(row.style, 1)}
            data-role="activity-drawer-fact-link"
            class="text-[#4f4bcc] underline-offset-2 hover:underline"
          >
            {row.value}
          </.link>
          <%= if not match?({:link, _path}, row.style) do %>
            {row.value}
          <% end %>
        </span>
      </div>
    </div>
    """
  end

  defp section_body(%{section: %{kind: :list}} = assigns) do
    ~H"""
    <div data-role="activity-drawer-list" class="flex flex-col gap-1.5">
      <div
        :for={item <- @section.items}
        data-role="activity-drawer-step"
        data-tone={item.tone}
        class="flex items-start gap-2.5 rounded-[11px] border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-[9px]"
      >
        <span class={["mt-[5px] size-2 flex-none rounded-full", dot_class(item.tone)]}></span>
        <span class="min-w-0 flex-[1_1_auto]">
          <span class="block text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
            {item.text}
          </span>
          <span
            :if={item.sub != ""}
            class="block text-[11.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]"
          >
            {item.sub}
          </span>
        </span>
        <span
          :if={item.at != ""}
          data-role="activity-drawer-step-at"
          class="whitespace-nowrap font-mono text-[10.5px] text-[#5c5a54]"
        >
          {item.at}
        </span>
      </div>
    </div>
    """
  end

  defp section_body(%{section: %{kind: :note}} = assigns) do
    ~H"""
    <p
      data-role={
        if @section.tone == :danger, do: "activity-drawer-error", else: "activity-drawer-note"
      }
      data-tone={@section.tone}
      class={[
        "m-0 rounded-[11px] px-3 py-2.5 text-[12px] font-semibold leading-[1.55] [overflow-wrap:anywhere]",
        note_class(@section.tone)
      ]}
    >
      {@section.note}
    </p>
    """
  end

  defp section_body(%{section: %{kind: :code}} = assigns) do
    ~H"""
    <pre
      data-role="activity-drawer-code"
      tabindex="0"
      class="m-0 max-h-[240px] overflow-auto whitespace-pre-wrap rounded-xl bg-[#17161a] px-[13px] py-[11px] font-mono text-[11.5px] leading-[1.6] text-[#e8e6f0] [overflow-wrap:anywhere]"
    >{@section.code}</pre>
    """
  end

  defp dot_class(:ok), do: "bg-[#1f9d6b]"
  defp dot_class(:warn), do: "bg-[#e0a23a]"
  defp dot_class(:danger), do: "bg-[#c8546d]"
  defp dot_class(:info), do: "bg-[#6d69e6]"
  defp dot_class(_mute), do: "bg-[#a8a5a0]"

  defp note_class(:ok), do: "bg-[#edf7f1] text-[#177a53]"
  defp note_class(:warn), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp note_class(:danger), do: "bg-[#fbeef1] text-[#a23a52]"
  defp note_class(:info), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp note_class(_mute), do: "bg-[#f2f1ec] text-[#5c5a54]"

  @doc """
  The foot: the primary button, then the others, each a page of the same site it navigates to.
  """
  @spec actions(map()) :: Phoenix.LiveView.Rendered.t() | nil
  def actions(entry) do
    case spec(entry).actions do
      [] ->
        nil

      actions ->
        assigns = %{actions: actions}

        ~H"""
        <div class="flex flex-wrap justify-end gap-2">
          <.link
            :for={action <- Enum.sort_by(@actions, &(not &1.primary?))}
            navigate={action.path}
            data-role="activity-drawer-link"
            data-primary={action.primary?}
            class={[
              "inline-flex h-[38px] items-center rounded-[10px] border px-[15px] text-[12.5px] font-bold",
              action.primary? &&
                "border-transparent bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] text-white",
              not action.primary? &&
                "border-[#ecebe6] bg-white text-[#3a382f] hover:border-[#dcdbf5] hover:bg-[#eeedfb]"
            ]}
          >
            {action.label}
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
