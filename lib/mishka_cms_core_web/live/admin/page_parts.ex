# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.PageParts do
  @moduledoc """
  The parts of an admin page another extension may add to: its tabs, the cards of a column, the
  rows of a facts card, a table's cells, its actions. A page asks for the parts of one slot on the
  `"dashboard:page_parts"` mishka_installer event, and every plugin adds its own to the list it is
  handed. A page registers its own parts through the same event, so a tab of its own and a tab of
  another extension are the same thing, drawn, gated and counted the same way.

      PageParts.all("automation.workflow", :tab, %{actor: user, site_id: site_id})
      #=> [%PageParts.Part{key: "overview", label: "Overview", order: 10, ...}, ...]

  ## What a plugin is handed

      %{page: "automation.workflow", kind: :tab, context: %{actor: user, site_id: id, ...}, parts: [part]}

  It answers `{:reply, %{data | parts: parts ++ mine}}`, adding only to the page and slot it
  knows; a plugin that has nothing for this page answers `{:reply, data}`. A part is a
  `MishkaCmsCoreWeb.Live.Admin.PageParts.Part` or the map `Part.builder/1` takes:

      defmodule MyExtension.WorkflowParts do
        use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 60}

        @impl true
        def call(%{page: "automation.workflow", kind: :tab, parts: parts} = data) do
          tab = %{
            key: "my_extension.seo",
            label: gettext_noop("SEO"),
            order: 70,
            permissions: ["admin:dashboard:my_extension"],
            component: MyExtension.SeoTab,
            count: {MyExtension.Seo, :count}
          }

          {:reply, %{data | parts: parts ++ [tab]}}
        end

        def call(data), do: {:reply, data}
      end

  An extension's key starts with its own name and a dot (`"my_extension.seo"`), so it never takes
  the key of a page's own part.

  ## What a page gets back

  `all/3` returns the parts of `page` and `kind`, ordered by `order` then `key`, one per key (the
  first one handed wins, so a page's own part is never replaced), without:

    * a part that is malformed (no key or label, no way to draw it where the slot draws one, a
      `{module, function}` that is not one): it is dropped and logged;
    * a part whose `permissions` the context's `:actor` lacks (`[]` is any signed-in admin; holding
      any one entry is enough, as a sidebar entry's `permissions`);
    * a part whose `shown?` answers `false` for the context.

  Nothing is cached: the event is asked on each call, so a plugin turned off takes its parts with
  it at once. A page asks once when it mounts (or when its record changes), never per render. A
  plugin that raises is logged by mishka_installer and the event answers its seed, so the page
  draws its own parts and still opens.

  ## Slots

  `:tab`, `:panel` (a card, in the column its `area` names), `:fact` (a row of a facts card),
  `:column` (a cell a table template draws after its own), `:filter`, `:row_action`,
  `:bulk_action`, `:header_action`, `:menu_item` (a "More actions" entry), `:section` (a part of a
  settings page), `:banner`, `:card_action` and `:setup_step`. A page says in its moduledoc which
  slots it draws.

  ## Telemetry

    * `[:mishka_cms, :page_parts, :asked]` each time a page asks, with the measurements `:count`
      (the parts returned) and `:dropped` (the malformed ones), and the metadata `:page` and
      `:kind`.
  """

  use Phoenix.Component

  require Logger

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @event "dashboard:page_parts"
  @asked [:mishka_cms, :page_parts, :asked]

  @kinds ~w(tab panel fact column filter row_action bulk_action header_action menu_item section banner card_action setup_step)a

  @drawn ~w(tab panel fact column filter section banner setup_step)a

  defmodule Part do
    @moduledoc """
    One part of an admin page, as `MishkaCmsCoreWeb.Live.Admin.PageParts` lists it.

      * `key` - unique on its page and slot; an extension's starts with its name and a dot
      * `label` - what the part is called (a tab's name, a button's words), marked with
        `gettext_noop/1` and translated where it is drawn
      * `order` - where it sits among its slot's parts, low first (`100`)
      * `permissions` - who sees it: holding any entry is enough, `[]` is any signed-in admin
      * `component` - the LiveComponent that draws it, given `id`, `part`, `record` and `context`
      * `render` - `{module, function}`, a function component given the same assigns
      * `count` - `{module, function}`, called with the page's record: the number a tab shows, or
        nil
      * `shown?` - `{module, function}`, called with the context: false hides the part
      * `loads` - what the page's own read loads for it (an Ash load statement)
      * `handle` - `{module, function}`, called with the socket and the event's params when the
        action is pressed, answering the socket
      * `area` - the column a `:panel` sits in, or the group a `:fact` sits in
      * `icon` - an icon name for a button or a menu entry
      * `tone` - `:danger` for an action that destroys
    """

    use GuardedStruct

    guardedstruct do
      field(:key, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:label, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:order, integer(), default: 100, derives: "validate(integer)")
      field(:permissions, list(), default: [], derives: "validate(list)")
      field(:component, module())
      field(:render, {module(), atom()})
      field(:count, {module(), atom()})
      field(:shown?, {module(), atom()})
      field(:loads, list(), default: [], derives: "validate(list)")
      field(:handle, {module(), atom()})
      field(:area, String.t())
      field(:icon, String.t())
      field(:tone, atom())
    end
  end

  @typedoc "A slot of a page."
  @type kind ::
          :tab
          | :panel
          | :fact
          | :column
          | :filter
          | :row_action
          | :bulk_action
          | :header_action
          | :menu_item
          | :section
          | :banner
          | :card_action
          | :setup_step

  @typedoc "Who asks and about what: `:actor` and `:site_id`, and whatever else the page knows."
  @type context :: map()

  @doc "The mishka_installer event a plugin adds its parts on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The telemetry event of a page asking for its parts, see the moduledoc."
  @spec asked_event() :: [atom()]
  def asked_event, do: @asked

  @doc "Every slot a page may ask for."
  @spec kinds() :: [kind()]
  def kinds, do: @kinds

  @doc "The parts of `page`'s slot `kind` that `context`'s actor sees, see the moduledoc."
  @spec all(String.t(), kind(), context()) :: [Part.t()]
  def all(page, kind, context \\ %{}) when is_binary(page) and kind in @kinds do
    seed = %{page: page, kind: kind, context: context, parts: []}

    handed =
      case MishkaInstaller.Event.Hook.call(@event, seed) do
        %{parts: parts} when is_list(parts) -> parts
        _nothing -> []
      end

    {built, dropped} = build(handed, page, kind)

    parts =
      built
      |> Enum.uniq_by(& &1.key)
      |> Enum.filter(&(permitted?(&1, context) and shown?(&1, context)))
      |> Enum.sort_by(&{&1.order, &1.key})

    :telemetry.execute(@asked, %{count: length(parts), dropped: dropped}, %{
      page: page,
      kind: kind
    })

    parts
  end

  defp build(handed, page, kind) do
    Enum.reduce(handed, {[], 0}, fn entry, {built, dropped} ->
      case as_part(entry, kind) do
        {:ok, part} ->
          {[part | built], dropped}

        :error ->
          Logger.warning("dropped a malformed part of #{page} #{kind}: #{inspect(entry)}")
          {built, dropped + 1}
      end
    end)
    |> then(fn {built, dropped} -> {Enum.reverse(built), dropped} end)
  end

  defp as_part(%Part{} = part, kind), do: checked(part, kind)

  defp as_part(%{} = entry, kind) do
    case Part.builder(entry) do
      {:ok, part} -> checked(part, kind)
      _error -> :error
    end
  end

  defp as_part(_entry, _kind), do: :error

  defp checked(part, kind) do
    calls = [part.render, part.count, part.shown?, part.handle]

    case Enum.all?(calls, &call?/1) and drawn?(part, kind) do
      true -> {:ok, part}
      false -> :error
    end
  end

  defp call?(nil), do: true
  defp call?({module, function}) when is_atom(module) and is_atom(function), do: true
  defp call?(_other), do: false

  defp drawn?(%Part{component: nil, render: nil}, kind) when kind in @drawn, do: false

  defp drawn?(%Part{component: component, render: render}, _kind)
       when component != nil and render != nil,
       do: false

  defp drawn?(_part, _kind), do: true

  defp permitted?(%Part{permissions: []}, context), do: not is_nil(context[:actor])

  defp permitted?(%Part{permissions: permissions}, context),
    do: AccessPermissions.match?(context[:actor], %{}, permissions: permissions)

  defp shown?(%Part{shown?: nil}, _context), do: true

  defp shown?(%Part{shown?: {module, function}}, context),
    do: apply(module, function, [context]) != false

  @doc "The part of `parts` with `key`, or nil."
  @spec find([Part.t()], String.t() | nil) :: Part.t() | nil
  def find(parts, key), do: Enum.find(parts, &(&1.key == key))

  @doc """
  The part of `parts` the address names with `key`, or the first one when it names none of them:
  an unknown tab in the address opens the first tab, never an error.
  """
  @spec pick([Part.t()], String.t() | nil) :: Part.t() | nil
  def pick(parts, key), do: find(parts, key) || List.first(parts)

  @doc "The number `part` shows for `record`: its `count` called with it, or nil."
  @spec count(Part.t(), term()) :: non_neg_integer() | nil
  def count(%Part{count: nil}, _record), do: nil
  def count(%Part{count: {module, function}}, record), do: apply(module, function, [record])

  @doc "Every load statement the parts ask the page's read for."
  @spec loads([Part.t()]) :: list()
  def loads(parts), do: parts |> Enum.flat_map(& &1.loads) |> Enum.uniq()

  @doc """
  Runs the action `key` of `parts` on `socket` with the event's `params`: its `handle` is called
  with both and answers the socket. A key no part has, or a part without a `handle`, leaves the
  socket as it is, so an action of a plugin turned off is ignored.
  """
  @spec handle([Part.t()], String.t(), Phoenix.LiveView.Socket.t(), map()) ::
          Phoenix.LiveView.Socket.t()
  def handle(parts, key, socket, params \\ %{}) do
    case find(parts, key) do
      %Part{handle: {module, function}} -> apply(module, function, [socket, params])
      _none -> socket
    end
  end

  @doc """
  Draws one part: its LiveComponent, with `id`, or its function component. Both are given `part`,
  `record` and `context`.
  """
  attr(:part, Part, required: true)
  attr(:id, :string, required: true)
  attr(:record, :any, default: nil)
  attr(:context, :map, default: %{})

  @spec part(map()) :: Phoenix.LiveView.Rendered.t()
  def part(%{part: %Part{component: component}} = assigns) when component != nil do
    ~H"""
    <.live_component
      module={@part.component}
      id={@id}
      part={@part}
      record={@record}
      context={@context}
    />
    """
  end

  def part(%{part: %Part{render: {module, function}}} = assigns) do
    apply(module, function, [assigns])
  end
end
