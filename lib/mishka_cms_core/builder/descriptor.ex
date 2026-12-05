# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Descriptor do
  @moduledoc """
  The one validated shape every page-builder registry entry takes — an inspector section, a right-rail
  tab, a Studio tab, a canvas toolbar action, a command-palette command, an audit check, a
  marketplace source, an AI backend, a canvas type.

  §28 lists these as eight separate structs that all carry the same six fields. They are one struct
  here, with `kind` naming which registry an entry belongs to, because the alternative is eight
  modules differing only in their moduledoc — and one shape means a plugin author learns the
  contract once and `Events.collect/2` can sort and de-duplicate every registry with the same code.

  `render` and `run` are `{module, function}` tuples or a LiveComponent module, **never closures**:
  a descriptor travels through a `MishkaInstaller` hook payload, which is plain-map only. This is the
  `MishkaCmsCore.Dashboard.Widget` rule, for the same reason.

  ## Permissions

  `permissions` is a list of permission names where holding **any** is enough, checked the same way
  a dashboard widget's is. An empty list means everyone who can open the builder sees it. A section
  a viewer may not see is filtered out of the registry, so it never renders and its events never
  fire.

  ## Editors

  `editors` names the editors an entry shows in: the page editor's sections
  (`MishkaCmsCore.Runtime.Authoring.Section.names/0`) unless it says otherwise, and the `editor`
  key of an editor kind (`MishkaCmsCore.Builder.Kind`), such as `"automation.workflow"`. So a rail
  tab written for pages stays out of a workflow editor, and one written for a kind names it.
  `for_editor/2` filters a collected registry to one editor.

  ## The entries an editor kind's frame takes

  Three kinds belong to an editor kind's frame (`MishkaCmsCore.Builder.Kind`), each on its own
  registry, and each names the editors it shows in:

  | Kind | Registry | `key` | `render` / `run` | `config` |
  |---|---|---|---|---|
  | `:view` | `builder:views` | the view's name in the address (`?view=<key>`) | `render`: the LiveComponent or `{module, function}` component that draws the view in place of the canvas | — |
  | `:sheet_tab` | `builder:sheet:tabs` | the tab's name (`open_sheet` `{tab: key}`) | `render`: the LiveComponent drawn as the tab's body | — |
  | `:context_action` | `builder:context:actions` | the item's name (`ctx` `{action: key}`) | `run`: `{module, function}` called with `%{target, document, ctx}` | `%{on: [...]}`: where the item shows, any of `:node`, `:container`, `:edge`, `:canvas`; all four when left out |

  A view and a sheet tab draw with `label` and `icon`; their component is handed the editor's
  ctx, the document and the kind. A context action's `run` answers `{:ops, ops, label}` (made as
  one undo step), `{:window, module}` (one of the kind's windows), `:ok` or `{:error, sentence}`;
  `target` is `{:node | :container | :edge, id}`, or `nil` on the bare canvas.

  ## The entries the Audit takes

  Two kinds add to the Audit panel, the page editor's and every editor kind's alike, and name the
  editors they show in under `editors`:

  | Kind | Registry | `key` | `render` / `run` | `config` |
  |---|---|---|---|---|
  | `:audit_fix` | `builder:audit:fixes` | the fix's key, as a finding's `fixes` name it | `run`: `{module, function}` called with `%{rule, fix, targets, findings, document, ctx}` | `%{rules: [rule]}`: the finding kinds (`rule`) it fixes; every rule when left out |
  | `:audit_insight` | `builder:audit:insights` | the card's name | `render`: the LiveComponent or `{module, function}` component drawn as a card over the findings | — |

  A fix's `label` is its button's words ("Fix with AI"). Its `run` answers what the kind's
  `fix/5` answers (`MishkaCmsCore.Builder.Kind.Document`): `{:ops, ops, label}` made as one undo
  step, `{:window, module}`, or `{:error, sentence}` said under the row. An insight's component is
  handed `session`, `kind` (`nil` in the page editor), `document`, `findings`, `ctx` and
  `current_user`; with no insight the panel draws no card at all.
  """

  require Logger
  require MishkaCmsCore.Runtime.Authoring.Strict

  alias MishkaCmsCore.Runtime.Authoring.Strict
  use GuardedStruct

  @page_editors MishkaCmsCore.Runtime.Authoring.Section.names()

  @kinds [
    :palette_entry,
    :inspector_section,
    :rail_tab,
    :studio_tab,
    :toolbar_action,
    :command,
    :audit_check,
    :marketplace_source,
    :ai_backend,
    :node_kind,
    :interaction,
    :canvas,
    :view,
    :sheet_tab,
    :context_action,
    :audit_fix,
    :audit_insight
  ]

  guardedstruct do
    field(:key, String.t(), enforce: true, derives: "sanitize(trim) validate(string, not_empty)")

    field(:kind, atom(),
      enforce: true,
      derives:
        "validate(enum=Atom[palette_entry::inspector_section::rail_tab::studio_tab::toolbar_action::command::audit_check::marketplace_source::ai_backend::node_kind::interaction::canvas::view::sheet_tab::context_action::audit_fix::audit_insight])"
    )

    field(:label, String.t(), derives: "sanitize(trim)")
    field(:description, String.t(), derives: "sanitize(trim)")
    field(:icon, String.t())
    field(:group, String.t())
    field(:permissions, list(), default: [])
    field(:priority, integer(), default: 50)
    field(:render, any())
    field(:run, any())
    field(:shortcut, String.t())
    field(:config, map(), default: %{})
    field(:editors, list(), default: ["page", "layout", "error-page", "component"])
  end

  @doc "Every registry a descriptor can belong to."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc """
  A descriptor's de-duplication key. Tolerates a plain map so a plugin that builds its entry by hand
  instead of through `builder/1` still sorts and de-duplicates rather than crashing the registry.
  """
  @spec key(map()) :: String.t()
  def key(%{key: key}) when is_binary(key), do: key
  def key(%{"key" => key}) when is_binary(key), do: key

  # AN ATOM IS A KEY TOO. A registry seeded by the core often names its entries with atoms, and
  # falling through to `inspect/1` on the whole map made every entry unique — so de-duplication,
  # which is what stops a plugin silently redefining a core entry, quietly did nothing.
  def key(%{key: key}) when is_atom(key) and not is_nil(key), do: Atom.to_string(key)
  def key(%{"key" => key}) when is_atom(key) and not is_nil(key), do: Atom.to_string(key)
  def key(other), do: inspect(other)

  @doc "A descriptor's sort priority; anything unreadable sorts last."
  @spec priority(map()) :: integer()
  def priority(%{priority: priority}) when is_integer(priority), do: priority
  def priority(%{"priority" => priority}) when is_integer(priority), do: priority
  def priority(_other), do: 100

  @doc "A descriptor's display label, falling back to its key."
  @spec label(map()) :: String.t()
  def label(%{label: label}) when is_binary(label), do: label
  def label(descriptor), do: key(descriptor)

  @doc """
  Whether `user` may see this descriptor — an empty permission list means everyone, otherwise
  holding any one of the listed permissions is enough.
  """
  @spec permitted?(map(), map() | nil) :: boolean()
  def permitted?(%{permissions: []}, _user), do: true
  def permitted?(%{permissions: nil}, _user), do: true

  def permitted?(%{permissions: permissions}, user) when is_list(permissions),
    do: Enum.any?(permissions, &MishkaCmsCore.Settings.permitted?(%{permission: &1}, user))

  def permitted?(_descriptor, _user), do: true

  @doc "Filters a collected registry down to what this viewer may see."
  @spec permitted(list(), map() | nil) :: list()
  def permitted(descriptors, user), do: Enum.filter(descriptors, &permitted?(&1, user))

  @doc """
  Whether a descriptor shows in the editor `editor` names: a page section or an editor kind's key.
  A descriptor that names no `editors` shows in the page editor alone.
  """
  @spec for_editor?(map(), String.t()) :: boolean()
  def for_editor?(%{editors: editors}, editor) when is_list(editors), do: editor in editors
  def for_editor?(%{"editors" => editors}, editor) when is_list(editors), do: editor in editors
  def for_editor?(_descriptor, editor), do: editor in @page_editors

  @doc "Filters a collected registry down to the entries of one editor (`for_editor?/2`)."
  @spec for_editor(list(), String.t()) :: list()
  def for_editor(descriptors, editor), do: Enum.filter(descriptors, &for_editor?(&1, editor))

  @doc """
  Renders a descriptor's component with `assigns`. A descriptor whose render ref is missing or
  raises degrades to nothing rather than taking the panel down — the extension-isolation boundary
  the runtime already applies to broken templates.
  """
  @spec render(map(), map()) :: Phoenix.LiveView.Rendered.t() | nil
  def render(%{render: {module, function}} = descriptor, assigns) do
    apply(module, function, [assigns])
  rescue
    error ->
      # THE PROMISE THIS DOCSTRING MAKES, KEPT. It was a bare `apply`, so an extension whose
      # component raised took the whole panel down with it — the opposite of the isolation the
      # runtime already gives a broken template. Development still stops, because there the author
      # is the person who can fix it.
      Strict.violation!(
        "Builder.Descriptor.render/2",
        "#{inspect(module)}.#{function}/1 raised: #{Exception.message(error)}"
      )

      Logger.error(
        "[Builder.Descriptor] #{key(descriptor)} could not be drawn: #{Exception.message(error)}"
      )

      nil
  end

  def render(_descriptor, _assigns), do: nil
end
