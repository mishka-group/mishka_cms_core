# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.RecordPage do
  @moduledoc """
  The frame of an admin page about one record (a workflow, a run, an order): the trail back, the
  title with its pills, a line under it, the header's buttons and a "More actions" menu, then
  underline tabs, each with its count, whose choice lives in the address (`?tab=runs`).

      <RecordPage.frame
        trail={[%{label: "Automation", navigate: "/admin/dashboard/automation"}, %{label: "Workflows"}]}
        title={@workflow.name}
        tabs={RecordPage.tab_links(@tabs, @workflow, @path, @params)}
        tab={@tab.key}
      >
        <:pill><.state_pill state={@workflow.state} /></:pill>
        <:sub>{@workflow.description}</:sub>
        <:actions><button phx-click="pause">Pause</button></:actions>
        <:menu><button phx-click="duplicate">Duplicate</button></:menu>
        <PageParts.part part={@tab} id={"tab-" <> @tab.key} record={@workflow} context={@context} />
      </RecordPage.frame>

  The tabs are a page's `:tab` parts (`MishkaCmsCoreWeb.Live.Admin.PageParts`), its own and other
  extensions' alike. `tab/2` reads the chosen one from the page's params, and an unknown or missing
  `tab` opens the first one, never an error; `tab_path/3` writes the address of another tab, keeping
  the page's other params. A tab is a `<.link patch>`, so it changes the address and the page's
  `handle_params/3` draws it; a reload or a shared address opens the same tab.

  A record that is not there (a wrong id, another site's, one removed) is drawn with `not_here/1`:
  a sentence and the way back to its list, in place of an error page.

  The look is the admin's: indigo trail, a large title, a white "More actions" menu. `title_class`
  sets the title's font for an extension with its own (a serif, say).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.PageParts
  alias Phoenix.LiveView.JS

  @doc """
  The tab of `parts` named by `params["tab"]`, or the first one when it names none of them.
  """
  @spec tab([PageParts.Part.t()], map()) :: PageParts.Part.t() | nil
  def tab(parts, params) when is_list(parts) and is_map(params),
    do: PageParts.pick(parts, params["tab"])

  @doc """
  The address of `path` on the tab `key`, keeping the other entries of `params` (a page's own
  address parameters, string keys). An empty or nil value is left out.
  """
  @spec tab_path(String.t(), map(), String.t()) :: String.t()
  def tab_path(path, params, key) do
    query =
      params
      |> Map.put("tab", key)
      |> Enum.reject(fn {_name, value} -> value in [nil, ""] end)
      |> Enum.sort()

    path <> "?" <> URI.encode_query(query)
  end

  @doc """
  What `frame/1`'s `tabs` takes for `parts`: each tab's key, label (translated), count for
  `record` and address.
  """
  @spec tab_links([PageParts.Part.t()], term(), String.t(), map()) :: [map()]
  def tab_links(parts, record, path, params) do
    Enum.map(parts, fn part ->
      %{
        key: part.key,
        label: Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label),
        count: PageParts.count(part, record),
        patch: tab_path(path, params, part.key)
      }
    end)
  end

  @doc """
  The frame of the page. `trail` is a list of `%{label: "Workflows", navigate: "/admin/..."}`, the
  last one without `:navigate`; `tabs` is what `tab_links/4` gives, and `tab` the chosen key.
  """
  attr(:title, :string, required: true)
  attr(:trail, :list, default: [])
  attr(:tabs, :list, default: [])
  attr(:tab, :string, default: nil)
  attr(:title_class, :any, default: nil)
  attr(:guard, :boolean, default: false, doc: "see `tabs/1`")
  attr(:testid, :string, default: "record-page")
  slot(:pill)
  slot(:sub)
  slot(:actions)
  slot(:menu, doc: "the entries of the \"More actions\" menu, each a button or a link")
  slot(:inner_block)

  @spec frame(map()) :: Phoenix.LiveView.Rendered.t()
  def frame(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid={@testid}>
      <.head title={@title} trail={@trail} title_class={@title_class}>
        <:pill :if={@pill != []}>{render_slot(@pill)}</:pill>
        <:sub :if={@sub != []}>{render_slot(@sub)}</:sub>
        <:actions :if={@actions != [] or @menu != []}>
          {render_slot(@actions)}
          <.more :if={@menu != []} id={@testid <> "-more"}>{render_slot(@menu)}</.more>
        </:actions>
      </.head>
      <.tabs :if={@tabs != []} tabs={@tabs} tab={@tab} guard={@guard} />
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  The head of a page: the trail, the title and its pills, the line under it, its buttons.

  The buttons stand at the end of the title's row. Below 640px they take a row of their own under
  the title, and each one grows to fill its line, so a button that wraps onto a second line spans
  it instead of standing alone at its end; the "More actions" menu keeps its size and stays last,
  so its list opens inside the screen.
  """
  attr(:title, :string, required: true)
  attr(:trail, :list, default: [])
  attr(:title_class, :any, default: nil)
  attr(:testid, :string, default: "page-head")
  slot(:pill)
  slot(:sub)
  slot(:actions)

  @spec head(map()) :: Phoenix.LiveView.Rendered.t()
  def head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-start justify-between gap-4" data-testid={@testid}>
      <div class="min-w-0 flex-[1_1_420px]">
        <nav
          :if={@trail != []}
          aria-label={gettext("Trail")}
          class="text-[11px] font-bold uppercase tracking-[0.1em] text-[#4f4bcc]"
          data-testid="page-trail"
        >
          <span :for={{step, index} <- Enum.with_index(@trail)}>
            <span :if={index > 0} aria-hidden="true">{" · "}</span>
            <.link
              :if={step[:navigate]}
              navigate={step.navigate}
              class="text-inherit no-underline hover:text-[#3b37a8]"
            >
              {step.label}
            </.link>
            <span :if={!step[:navigate]} aria-current="page">{step.label}</span>
          </span>
        </nav>
        <div class="mt-1.5 flex flex-wrap items-center gap-3">
          <h1 class={[
            "m-0 text-[32px] font-medium leading-[1.1] tracking-[-0.01em] text-[#17161a]",
            @title_class
          ]}>
            {@title}
          </h1>
          {render_slot(@pill)}
        </div>
        <p :if={@sub != []} class="mt-2 mb-0 max-w-[760px] text-[13.5px] font-medium text-[#6f6d68]">
          {render_slot(@sub)}
        </p>
      </div>
      <div
        :if={@actions != []}
        data-testid="page-actions"
        class="flex max-w-full flex-none flex-wrap items-center justify-end gap-2.5 max-[640px]:w-full max-[640px]:[&>*]:flex-auto max-[640px]:[&>*]:justify-center max-[640px]:[&>:has(>[data-testid=record-more])]:flex-none"
      >
        {render_slot(@actions)}
      </div>
    </div>
    """
  end

  @doc """
  The underline tabs: each a link that patches the address, with its count when it has one.

  The tabs wrap onto a second line on a narrow screen, so the row only scrolls sideways when one
  tab alone is wider than it, and never up and down: the line under the row is an inset shadow
  that the chosen tab's underline covers, so nothing hangs out of the row's box.

  With `guard` (a form of the tab holds changes, `MishkaCmsCoreWeb.Live.Admin.Windows.inline_dirty?/1`)
  each tab is a button that pushes `change_tab` with its address instead, which `Windows` answers
  with "Discard your changes?" before it changes the tab.
  """
  attr(:tabs, :list, required: true)
  attr(:tab, :string, default: nil)
  attr(:guard, :boolean, default: false)
  attr(:testid, :string, default: "record-tabs")

  @spec tabs(map()) :: Phoenix.LiveView.Rendered.t()
  def tabs(assigns) do
    ~H"""
    <nav
      role="tablist"
      class="flex flex-wrap gap-0.5 overflow-x-auto shadow-[inset_0_-1px_0_#ecebe6]"
      data-testid={@testid}
    >
      <.dynamic_tag
        :for={tab <- @tabs}
        tag_name={if @guard, do: "button", else: "a"}
        {tab_attrs(tab, @guard)}
        role="tab"
        aria-selected={to_string(tab.key == @tab)}
        data-testid={"#{@testid}-#{tab.key}"}
        class={[
          "inline-flex items-center gap-[7px] whitespace-nowrap border-b-2 px-[13px] pt-2.5 pb-[11px] text-[13px] leading-[normal] no-underline",
          tab.key == @tab && "border-[#5b57d6] font-extrabold text-[#17161a]",
          tab.key != @tab && "border-transparent font-semibold text-[#6f6d68] hover:text-[#17161a]"
        ]}
      >
        {tab.label}
        <span
          :if={tab[:count] not in [nil, 0]}
          class={[
            "rounded-full px-[7px] text-[10.5px] font-bold",
            tab.key == @tab && "bg-[#17161a] text-white",
            tab.key != @tab && "bg-[#f2f1ec] text-[#5c5a54]"
          ]}
          data-testid={"#{@testid}-#{tab.key}-count"}
        >
          {Localized.number(tab.count)}
        </span>
      </.dynamic_tag>
    </nav>
    """
  end

  defp tab_attrs(tab, false),
    do: [href: tab.patch, "data-phx-link": "patch", "data-phx-link-state": "push"]

  defp tab_attrs(tab, true),
    do: [type: "button", "phx-click": JS.push("change_tab", value: %{to: tab.patch})]

  @doc """
  The "More actions" button and its menu, opened and closed in the browser
  (`Phoenix.LiveView.JS`): a press outside or Escape closes it.

  The menu ends where its button ends, and opens to the other side, or upwards, where it would
  leave the screen (CSS anchor positioning; a browser without it keeps the first place). On a phone
  its items are 44px tall, as the buttons around it.

  With `icon_only` the button is a square with three dots (⋮) in place of its words, which stay
  its `aria-label` and `title`, for a head whose title row needs the room.
  """
  attr(:id, :string, required: true)
  attr(:label, :string, default: nil)
  attr(:icon_only, :boolean, default: false)
  slot(:inner_block, required: true)

  @spec more(map()) :: Phoenix.LiveView.Rendered.t()
  def more(assigns) do
    assigns = assign(assigns, :words, assigns.label || gettext("More actions"))

    ~H"""
    <div class="relative [anchor-scope:--record-more]" id={@id}>
      <button
        type="button"
        aria-haspopup="menu"
        aria-controls={@id <> "-menu"}
        aria-label={@icon_only && @words}
        title={@icon_only && @words}
        phx-click={toggle_menu(@id)}
        data-testid="record-more"
        class={[
          "inline-flex h-10 items-center rounded-[11px] border border-[#ecebe6] bg-white text-[#3a382f] hover:bg-[#f7f6f3] [anchor-name:--record-more]",
          more_class(@icon_only)
        ]}
      >
        <svg
          :if={@icon_only}
          class="size-4"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          stroke-width="2.4"
          stroke-linecap="round"
          aria-hidden="true"
        >
          <path d="M12 6h.01M12 12h.01M12 18h.01" />
        </svg>
        <span :if={!@icon_only}>{@words}</span>
        <span :if={!@icon_only} aria-hidden="true">▾</span>
      </button>
      <div
        id={@id <> "-menu"}
        role="menu"
        hidden
        phx-click-away={close_menu(@id)}
        phx-window-keydown={close_menu(@id)}
        phx-key="escape"
        data-testid="record-more-menu"
        class={[
          "absolute right-0 z-30 mt-1.5 flex min-w-[220px] flex-col rounded-[13px] border border-[#ecebe6] bg-white p-1.5 shadow-[0_18px_40px_rgba(23,22,26,0.14)] [&>*]:rounded-[9px] [&>*]:px-3 [&>*]:py-2 [&>*]:text-left [&>*]:text-[12.5px] [&>*]:font-semibold [&>*]:text-[#3a382f] [&>*:hover]:bg-[#f7f6f3]",
          "max-[640px]:[&>*]:min-h-11 max-[640px]:[&>*]:py-[13px]",
          "supports-[anchor-scope:none]:fixed supports-[anchor-scope:none]:top-[anchor(bottom)] supports-[anchor-scope:none]:right-[anchor(right)] supports-[anchor-scope:none]:[position-anchor:--record-more] supports-[anchor-scope:none]:[position-try-fallbacks:flip-inline,flip-block,flip-block_flip-inline]"
        ]}
      >
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  defp more_class(true), do: "w-10 justify-center p-0"
  defp more_class(false), do: "gap-1.5 px-[13px] text-[12.5px] font-bold"

  defp toggle_menu(id), do: JS.toggle_attribute({"hidden", "hidden"}, to: "##{id}-menu")
  defp close_menu(id), do: JS.set_attribute({"hidden", "hidden"}, to: "##{id}-menu")

  @doc """
  The block a page draws when its record is not there: what is missing, why that may be, and the
  way back to its list.
  """
  attr(:title, :string, required: true)
  attr(:text, :string, default: nil)
  attr(:back, :string, required: true, doc: "the words of the link back")
  attr(:navigate, :string, required: true)
  attr(:testid, :string, default: "not-here")

  @spec not_here(map()) :: Phoenix.LiveView.Rendered.t()
  def not_here(assigns) do
    ~H"""
    <div
      role="alert"
      class="flex flex-col items-center rounded-[18px] border border-[#ecebe6] bg-white px-6 py-14 text-center"
      data-testid={@testid}
    >
      <h2 class="m-0 text-[18px] font-semibold text-[#17161a]">{@title}</h2>
      <p :if={@text} class="mt-2 mb-0 max-w-[460px] text-[13px] font-medium text-[#6f6d68]">
        {@text}
      </p>
      <.link
        navigate={@navigate}
        data-testid={@testid <> "-back"}
        class="mt-5 inline-flex h-10 items-center rounded-[11px] bg-[#17161a] px-[17px] text-[13px] font-bold text-white no-underline"
      >
        {@back}
      </.link>
    </div>
    """
  end
end
