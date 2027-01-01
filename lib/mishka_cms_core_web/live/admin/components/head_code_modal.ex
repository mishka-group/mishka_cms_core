# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.HeadCodeModal do
  @moduledoc """
  The "Head code" modal of the Pages screen: a site's own head code entries in a Gervaz table, a
  Gervaz form for a new entry above it, and what extensions add to the head, read only.

  An entry is edited in place: its row's caret unfolds the row (Gervaz's expanded row) to that
  entry's form, one row at a time. Cancel or a save folds it again, and the row shows the saved
  entry through the table's realtime update.

  Drawn only while it is open, so the Pages screen reads no head code until the reader asks for it.
  `MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Page.Index` holds its state in `@head_code`:

      %{form: nil | :new | entry_id, extensions: from_extensions(current_user)}

  `form` is the form drawn above the table: `:new` from "Add entry", or an entry id when a page's
  Configuration tab opens one before the table is there to unfold.

  "From extensions" is about the site the page shows. On All sites it is a list of every site, each
  with what extensions add to its head (`MishkaCmsCoreWeb.Live.Admin.Components.SiteRows`), read a page
  of sites at a time.

  Both forms tell the page when they hold changes, so closing the modal, "Add entry" and unfolding a
  row over a new entry ask first (`MishkaCmsCoreWeb.Live.Admin.Windows`).

  See `MishkaCmsCore.Runtime.HeadCode` for the table and the form, and
  `MishkaCmsCore.Runtime.HeadCodes` for what reaches a page.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.CoreComponents, only: [button: 1]

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.{HeadCode, HeadCodes}
  alias MishkaCmsCoreWeb.Live.Admin.Components.SiteRows
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias Phoenix.LiveView.JS

  @modal_id "head-code-modal"
  @table_id "head-codes-table"
  @row_form_id "head-code-row-form"

  @doc "The modal's DOM id."
  @spec modal_id() :: String.t()
  def modal_id, do: @modal_id

  @doc "The id of the entries table, which the Pages screen sends its realtime updates to."
  @spec table_id() :: String.t()
  def table_id, do: @table_id

  @doc """
  Folds the entries table's open row: what a save on its inline form runs, and what the Pages screen
  runs for that form's Cancel and for "Add entry", so only one form is ever open.
  """
  @spec collapse_row(JS.t()) :: JS.t()
  def collapse_row(js \\ %JS{}), do: JS.push(js, "close_expanded", target: "#" <> @table_id)

  @doc "Unfolds the entries table's row of the entry `id`, as a press on its caret does."
  @spec expand_row(JS.t(), String.t()) :: JS.t()
  def expand_row(js \\ %JS{}, id),
    do: JS.push(js, "expand_row", target: "#" <> @table_id, value: %{id: id})

  @doc "The component id of the form in the unfolded row."
  @spec row_form_id() :: String.t()
  def row_form_id, do: @row_form_id

  @doc "The component id of the form above the table."
  @spec form_id() :: String.t()
  def form_id, do: MishkaGervaz.Resource.Info.Form.component_id(HeadCode)

  @doc """
  The edit form an entry's row unfolds to. The Pages screen sends it to the entries table as the
  row's expanded content when the row's Edit caret is pressed; it stays a rendered template, so
  the form inside it is a live component of its own.
  """
  @spec entry_form(String.t(), map()) :: Phoenix.LiveView.Rendered.t()
  def entry_form(record_id, current_user) do
    assigns = %{record_id: record_id, current_user: current_user, form_id: @row_form_id}

    ~H"""
    <div id={"head-code-row-form-" <> @record_id}>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={HeadCode}
        current_user={@current_user}
        record_id={@record_id}
        notify_dirty
      />
    </div>
    """
  end

  @doc """
  What "From extensions" shows `user`: what extensions add to the head of the site the user is of or
  has picked (`MishkaCmsCore.Runtime.HeadCodes.from_extensions/1`), or `:every_site` for a master on
  All sites. No query.
  """
  @spec from_extensions(map()) :: %{items: [map()], origins: [String.t()]} | :every_site
  def from_extensions(%{site_id: site_id}) when is_binary(site_id),
    do: HeadCodes.from_extensions(site_id)

  def from_extensions(_master), do: :every_site

  attr :head_code, :map, required: true
  attr :current_user, :map, required: true
  attr :writable?, :boolean, default: false

  def modal(assigns) do
    assigns =
      assigns
      |> assign(:modal_id, @modal_id)
      |> assign(:table_id, @table_id)
      |> assign(:form_id, form_id())

    ~H"""
    <MishkaCmsCore.CoreComponents.modal
      id={@modal_id}
      show
      request_close={Windows.ask_close(@modal_id, :drawn)}
      width_class="max-w-4xl"
    >
      <div id="head-code">
        <div class="mb-2 text-[11.5px] font-semibold uppercase tracking-[0.14em] text-[#5b57d6]">
          {gettext("Pages")}
        </div>
        <div class="flex flex-wrap items-start justify-between gap-3">
          <div>
            <h2 class="m-0 font-['Newsreader'] text-[24px] font-medium leading-[1.05] text-[#17161a]">
              {gettext("Head code")}
            </h2>
            <p class="mt-2 text-[12px] font-medium text-[#9a978f]">
              {gettext(
                "Tags every public page of a site carries in its head, such as an analytics script or a verification tag. Admin and editor pages never get them."
              )}
            </p>
            <p id="head-code-site" class="mt-1.5 text-[12px] font-semibold text-[#3a382f]">
              {whose(@current_user)}
            </p>
          </div>
          <.button
            :if={@writable?}
            type="button"
            id="head-code-add"
            phx-click="head_code_add"
            icon="hero-plus"
          >
            {gettext("Add entry")}
          </.button>
        </div>

        <div :if={@head_code.form} id="head-code-form" class="mt-5">
          <div class="mb-2 text-[13px] font-semibold text-[#3a382f]">
            {if @head_code.form == :new, do: gettext("New entry"), else: gettext("Edit entry")}
          </div>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={HeadCode}
            current_user={@current_user}
            record_id={if @head_code.form == :new, do: nil, else: @head_code.form}
            notify_dirty
          />
        </div>

        <div id="head-code-entries" class="mt-5">
          <div class="mb-2 text-[13px] font-semibold text-[#3a382f]">{gettext("Your entries")}</div>
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id={@table_id}
            resource={HeadCode}
            current_user={@current_user}
          />
        </div>

        <div id="head-code-extensions" class="mt-5">
          <div class="mb-2 text-[13px] font-semibold text-[#3a382f]">
            {gettext("From extensions")}
          </div>
          <.live_component
            :if={@head_code.extensions == :every_site}
            module={SiteRows}
            id="head-code-extension-sites"
            current_user={@current_user}
            read={&extension_rows/1}
          />
          <.extensions :if={is_map(@head_code.extensions)} extensions={@head_code.extensions} />
        </div>
      </div>
    </MishkaCmsCore.CoreComponents.modal>
    """
  end

  attr :extensions, :map, required: true

  defp extensions(assigns) do
    ~H"""
    <p
      :if={@extensions.items == [] and @extensions.origins == []}
      class="text-[12px] font-medium text-[#9a978f]"
    >
      {gettext("No extension adds anything to this site's head.")}
    </p>
    <ul class="flex flex-col gap-2">
      <li
        :for={item <- @extensions.items}
        class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[15px] py-2 font-mono text-[12px] text-[#3a382f]"
        dir="ltr"
      >
        {describe(item)}
      </li>
    </ul>
    <p
      :if={@extensions.origins != []}
      id="head-code-extension-origins"
      class="mt-2 text-[12px] font-medium text-[#9a978f]"
      dir="ltr"
    >
      {gettext("Allowed origins")}: {Enum.join(@extensions.origins, ", ")}
    </p>
    """
  end

  defp extension_rows(sites),
    do: {:ok, Map.new(sites, &{&1.id, &1.id |> HeadCodes.from_extensions() |> extension_row()})}

  defp extension_row(%{items: [], origins: []}),
    do: %{note: gettext("No extension adds anything to this site's head.")}

  defp extension_row(%{items: items, origins: origins}) do
    tags =
      for item <- items,
          do: %{key: "item-#{item.key}", label: gettext("Tag"), text: describe(item)}

    %{values: tags ++ allowed(origins)}
  end

  defp allowed([]), do: []

  defp allowed(origins),
    do: [%{key: "origins", label: gettext("Allowed origins"), text: Localized.list(origins)}]

  # An entry is always one site's: the picked one's, or on All sites the one its row names.
  defp whose(%{site_id: nil}),
    do: gettext("The entries of every site. Each one is for the site its row names.")

  defp whose(%{site: %{name: name}}) when is_binary(name),
    do: gettext("The entries of {$site}. No other site gets them.", site: name)

  defp whose(_of_a_site), do: gettext("The entries of this site. No other site gets them.")

  # One line a reader recognises the item by: its tag and its attributes, and the start of a
  # script's code.
  defp describe(%{tag: tag, attrs: attrs} = item) do
    attributes = Enum.map_join(attrs, fn {name, value} -> ~s( #{name}="#{value}") end)

    code =
      case item.content do
        code when is_binary(code) and code != "" -> " " <> String.slice(code, 0, 80)
        _none -> ""
      end

    "<" <> tag <> attributes <> ">" <> code
  end
end
