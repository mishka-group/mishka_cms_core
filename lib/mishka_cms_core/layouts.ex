# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Layouts do
  @moduledoc """
  Layouts shared by extension LiveViews.

  Mirrors the host app's `MishkaCmsWeb.Layouts` module: one module holds the
  layout templates (auto-embedded from `layouts/*.html.heex`) and any helper
  components that belong to the chrome.

  ## Wiring

  Extension LiveViews opt in via `MishkaCmsCore.ExtensionLiveView`, which does
  `use Phoenix.LiveView, layout: {MishkaCmsCore.Layouts, :app}`. The result:
  every extension admin page is automatically wrapped by `app.html.heex` and
  gets the flash group without each template repeating it.

  ## Why not reuse `MishkaCmsWeb.Layouts`?

  Extensions compile before `MishkaCmsWeb`, so calling
  `MishkaCmsWeb.Layouts.flash_group/1` from an extension template raises an
  "undefined" warning at compile time. This module is the extension-side
  counterpart and owns the flash chrome for everything under
  `MishkaCmsCore.ExtensionLiveView`.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.CoreComponents, only: [icon: 1]

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Helpers

  alias MishkaCmsCore.Layouts.{
    SidebarStatus,
    SiteSwitcher,
    TopbarNeeds,
    TopbarSearch,
    TopbarStatus
  }

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.{Languages, TimeZones}
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.Group
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  embed_templates "layouts/*"

  @doc """
  Renders the `:success`, `:info`, `:warning`, `:error` and `:notice` flashes from the `@flash` map.

  Each kind has its own colour and icon: success green with a check, info blue with an "i",
  warning amber with a triangle, error red with a cross, notice indigo with an "i". Errors and
  warnings are announced assertively (`role="alert"`), the others politely (`role="status"`). A
  flash goes away on its own, after four seconds for success and info, six for warning and seven
  for error, or on a click. A `:notice` has no time: it is for a sentence the reader must not
  miss, such as what was removed from an uploaded photo (`MishkaCmsCore.Runtime.Media.privacy_notice/1`),
  and stays until it is clicked.

  Styled with classes rather than `style` attributes. Every surface that renders this — the admin
  chrome via `app.html.heex` and the page builder shell — sets `admin_css`, so the compiled admin
  stylesheet is always there to carry them; the canvas iframe, the one admin surface without it,
  mounts with `layout: false` and never draws a flash. Keeping the colours in classes is what lets
  the policy in `MishkaCmsCore.Runtime.Plugs.SecurityHeaders` close `style-src-attr`, which no nonce
  can ever reopen for an attribute.

      <.flash_group flash={@flash} />

  Whatever the inner block holds is stacked under the notices — the admin chrome puts
  `MishkaCmsCoreWeb.Live.Admin.Components.TranslationsRefusal` there.
  """
  attr :flash, :map, required: true
  slot :inner_block

  def flash_group(assigns) do
    ~H"""
    <%!-- ALWAYS RENDERED, EVEN WITH NOTHING IN IT. Each notice used to be a `:if` at the top level,
          so showing one INSERTED a sibling before the page — and the page builder's page begins
          with an `<iframe>`. Moving an iframe in the DOM reloads it: that is a browser rule, not a
          LiveView one, so every "Saved" and every "Note posted" threw the canvas away and loaded it
          again. A wrapper that is always there means the notices come and go INSIDE it and nothing
          around them ever moves.

          `pointer-events: none` on the wrapper because it now covers the corner of the screen at
          all times; each notice turns them back on for itself. --%>
    <div
      id="mishka-flash"
      class="pointer-events-none fixed end-4 top-4 z-[9999] flex flex-col items-end gap-2"
    >
      <div
        :for={{kind, notice} <- flash_notices()}
        :if={msg = Phoenix.Flash.get(@flash, kind)}
        id={"flash-#{kind}"}
        phx-hook="FlashAutoDismiss"
        data-kind={kind}
        data-dismiss-after={notice.dismiss_after}
        phx-click={JS.push("lv:clear-flash", value: %{key: kind}) |> JS.hide(to: "#flash-#{kind}")}
        role={notice.role}
        aria-live={notice.aria_live}
        class={[
          "pointer-events-auto flex max-w-[32rem] cursor-pointer items-start gap-2 rounded-lg px-4 py-3 font-[system-ui,sans-serif] text-white [box-shadow:0_4px_12px_rgba(0,0,0,0.15)]",
          notice.color
        ]}
      >
        <.icon name={notice.icon} class="mt-0.5 size-5 shrink-0" />
        <span>{msg}</span>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @flash_notices [
    success: %{
      color: "[background:#16a34a]",
      icon: "hero-check-circle",
      role: "status",
      aria_live: "polite",
      dismiss_after: 4000
    },
    info: %{
      color: "[background:#2563eb]",
      icon: "hero-information-circle",
      role: "status",
      aria_live: "polite",
      dismiss_after: 4000
    },
    warning: %{
      color: "[background:#b45309]",
      icon: "hero-exclamation-triangle",
      role: "alert",
      aria_live: "assertive",
      dismiss_after: 6000
    },
    error: %{
      color: "[background:#dc2626]",
      icon: "hero-x-circle",
      role: "alert",
      aria_live: "assertive",
      dismiss_after: 7000
    },
    notice: %{
      color: "[background:#4f46e5]",
      icon: "hero-information-circle",
      role: "status",
      aria_live: "polite",
      dismiss_after: nil
    }
  ]

  defp flash_notices, do: @flash_notices

  @doc """
  The admin sidebar — logo, folding nav groups, entries with entries under them, and the entry of
  the open page highlighted from `@current_path` (set by `MishkaCmsCore.Layouts.Nav`).

  The nav itself is data, not markup: `MishkaCmsCore.Sidebar.menu/2` collects it from every
  extension's `"sidebar:menus"` plugin, drops what `@current_user` may not see, and orders it from
  Settings. This component only paints what it is handed, so an empty section is one that was
  filtered away rather than one that has to be spelled out here. `version` is `@sidebar_version`: the
  sidebar is drawn again each time it changes. `counts` is `@sidebar_counts`, the numbers drawn
  beside entries (`MishkaCmsCore.Sidebar.Counts`). `status` is `@sidebar_status`, the lines the
  parts of the CMS count (`MishkaCmsCore.Layouts.SidebarStatus`), and `status_card` is
  `@sidebar_status_card`, the card drawn from them by `status_card/1` above the footer's entries:
  nothing without one. `status_now` is `@sidebar_status_now`, the time the card's "Checked 1 min
  ago" is counted to.

  While a page under an entry is open, the entry's top row is drawn in the open page's colours, its
  arrow included. A row of the first level has a rail at its start and no dot: the rail is indigo on
  the open page and on the bold row above it. A row of the second level leads with a dot, filled for
  the open page. The arrow of a group or a branch points down while it is open and to the side while
  it is closed.

  A group and a branch fold with `Phoenix.LiveView.JS`; the `SidebarScroll` hook keeps what was
  folded by hand. The branch of the open page is open, and so is the group holding it. Under 980px
  the menu is drawn as one level at a time instead, each level a list `JS` shows or hides, starting
  at the level of the open page.

  There the menu slides in over the page. Escape and a press beside it close it, and the focus goes
  back to the menu button. The overlay has `data-open` while it is open, so an Escape with the menu
  closed leaves the focus where it is.
  """
  attr :current_path, :string, default: nil
  attr :current_user, :any, default: nil
  attr :version, :integer, default: 0
  attr :counts, :map, default: %{}

  attr :status, :list,
    default: [],
    doc: "`@sidebar_status`, the lines of `MishkaCmsCore.Layouts.SidebarStatus`"

  attr :status_card, :map,
    default: nil,
    doc:
      "`@sidebar_status_card`, the card `SidebarStatus.card/2` made of them; no card when `nil`"

  attr :status_now, :any,
    default: nil,
    doc: "`@sidebar_status_now`, the time the card counts its check's age to; now when `nil`"

  def sidebar(assigns) do
    %{main: main, footer: footer, trail: trail} =
      Sidebar.menu(assigns.current_user, assigns.current_path)

    levels = for entry <- main, item <- entry_items(entry), level <- levels(item, nil), do: level

    assigns =
      assign(assigns,
        main_entries: main,
        footer_entries: footer,
        trail: trail,
        levels: levels,
        level: open_level(trail, levels)
      )

    ~H"""
    <%!-- ON A NARROW SCREEN THE MENU SLIDES IN FROM THE LEFT in either direction: its open state is
          one `translate-x-0!` added by the menu button, which a right-to-left closed state would
          have to be ordered against. Everything else here is start and end, and turns with
          `<html dir>`. Closed, it sits 100px past the left edge, beyond the reach of its 70px
          shadow, so no pale band runs down the page while it is hidden. --%>
    <aside
      id="admin-sidebar"
      class="flex h-full w-[266px] shrink-0 flex-col border-e border-[#ecebe6] bg-white p-[16px_14px] max-[980px]:fixed! max-[980px]:inset-y-0 max-[980px]:left-0 max-[980px]:z-[90] max-[980px]:-translate-x-[calc(100%+100px)]! max-[980px]:pb-[max(16px,env(safe-area-inset-bottom))]! max-[980px]:shadow-[0_24px_70px_rgba(20,18,26,0.35)] max-[980px]:transition-transform"
    >
      <div class="mb-1.5 flex items-center gap-3 border-b border-[#e6e4de] px-1.5 pb-[18px] pt-1">
        <div class="flex size-[44px] items-center justify-center rounded-[14px] border border-[#e4e2f7] bg-[radial-gradient(120%_120%_at_30%_20%,#ffffff,#f4f3fd)] shadow-[0_6px_16px_rgba(79,75,204,0.14),inset_0_1px_0_#fff]">
          <%!-- The mark is painted by masking the tile rather than inlining the file's nine paths:
                one 10KB asset the browser caches, and the colour stays a class, so the dark theme
                repaints it without shipping a second copy of the artwork. --%>
          <span
            role="img"
            aria-label="MishkaCMS"
            class="size-[23px] bg-[#5b57d6] [mask:url(/images/mishka-logo.svg)_no-repeat_center/contain] [-webkit-mask:url(/images/mishka-logo.svg)_no-repeat_center/contain] [[data-theme=dark]_&]:bg-[#8b87f5]"
          ></span>
        </div>
        <div class="min-w-0">
          <div class="font-['Space_Grotesk'] text-[17px] font-extrabold leading-none tracking-[-0.02em] text-[#17161a]">
            MishkaCMS
          </div>
          <div class="mt-1.5 flex items-center gap-[5px]">
            <span class="size-1.5 rounded-full bg-[#1f9d6b] shadow-[0_0_0_2px_#e6f6ee]"></span>
            <span class="text-[10px] font-semibold uppercase tracking-[0.08em] text-[#a8a5a0]">
              {gettext("Admin console")}
            </span>
          </div>
        </div>
      </div>

      <nav
        id="admin-sidebar-nav"
        phx-hook="SidebarScroll"
        class="-mx-0.5 flex flex-1 flex-col gap-0.5 overflow-y-auto px-0.5 scroll-thin"
      >
        <div id="admin-sidebar-tree" class="flex flex-col gap-0.5 max-[980px]:hidden">
          <%= for entry <- @main_entries do %>
            <div :if={group?(entry)}>
              <button
                type="button"
                data-fold
                aria-expanded="true"
                aria-controls={dom_id("sb", entry.key)}
                phx-click={fold(dom_id("sb", entry.key))}
                class="group mb-1 mt-3.5 flex w-full items-center gap-2.5 px-[10px] py-1.5"
              >
                <span class="text-[10.5px] font-bold uppercase leading-[1.35] tracking-[0.1em] text-[#6f6d68]">
                  {label(entry.label)}
                </span>
                <span
                  data-folded-count
                  class="rounded-full bg-[#eceae4] px-1.5 text-[9.5px] font-extrabold leading-[1.45] text-[#5c5a54] group-aria-expanded:hidden"
                >
                  {length(entry.items)}
                </span>
                <span class="h-px flex-1 bg-[#e6e4de]"></span>
                <.fold_arrow class="size-[13px] text-[#8a877f]" />
              </button>
              <div
                id={dom_id("sb", entry.key)}
                class="flex flex-col gap-0.5"
              >
                <.nav_link :for={item <- entry.items} item={item} trail={@trail} counts={@counts} />
              </div>
            </div>
            <.nav_link :if={!group?(entry)} item={entry} trail={@trail} counts={@counts} />
          <% end %>
        </div>

        <div id="admin-sidebar-levels" class="hidden max-[980px]:block">
          <div id="sbm-root" class={["flex flex-col gap-0.5", @level && "hidden"]}>
            <%= for entry <- @main_entries do %>
              <div
                :if={group?(entry)}
                class="mb-1 mt-3.5 px-[10px] text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#6f6d68]"
              >
                {label(entry.label)}
              </div>
              <.level_row
                :for={item <- entry_items(entry)}
                item={item}
                from="sbm-root"
                trail={@trail}
                counts={@counts}
              />
            <% end %>
          </div>
          <div
            :for={{item, up} <- @levels}
            id={dom_id("sbm", item.key)}
            class={["flex flex-col gap-0.5", @level != item.key && "hidden"]}
          >
            <button
              type="button"
              phx-click={swap(dom_id("sbm", item.key), (up && dom_id("sbm", up.key)) || "sbm-root")}
              class="flex min-h-12 items-center gap-2 rounded-[10px] px-[10px] text-[13px] font-semibold text-[#8a877f] hover:bg-[#f6f5f2] hover:text-[#1b1a18]"
            >
              <.icon name="hero-chevron-left" class="size-4 rtl:rotate-180" />
              {(up && gettext("Back to {$label}", label: label(up.label))) ||
                gettext("Back to the menu")}
            </button>
            <.level_row
              item={%{item | children: []}}
              from={dom_id("sbm", item.key)}
              trail={@trail}
              counts={@counts}
            />
            <.level_row
              :for={child <- item.children}
              item={child}
              from={dom_id("sbm", item.key)}
              trail={@trail}
              counts={@counts}
            />
          </div>
        </div>
      </nav>

      <div id="admin-sidebar-footer" class="mt-2 shrink-0 border-t border-[#e6e4de] pt-3">
        <.status_card card={@status_card} lines={@status} now={@status_now} />
        <.nav_link :for={item <- @footer_entries} item={item} trail={@trail} counts={@counts} />
      </div>
    </aside>

    <div
      id="admin-nav-overlay"
      data-close={close_drawer()}
      phx-click={JS.exec("data-close")}
      phx-window-keydown={JS.exec("data-close", to: "#admin-nav-overlay[data-open]")}
      phx-key="Escape"
      class="fixed inset-0 z-[85] hidden bg-[rgba(20,18,26,0.42)]"
    >
    </div>
    """
  end

  defp open_drawer do
    JS.add_class("max-[980px]:translate-x-0!", to: "#admin-sidebar")
    |> JS.show(to: "#admin-nav-overlay")
    |> JS.set_attribute({"data-open", "true"}, to: "#admin-nav-overlay")
  end

  defp close_drawer do
    JS.remove_class("max-[980px]:translate-x-0!", to: "#admin-sidebar")
    |> JS.hide(to: "#admin-nav-overlay")
    |> JS.remove_attribute("data-open", to: "#admin-nav-overlay")
    |> JS.focus(to: "#admin-menu-button")
  end

  @inbox "/admin/dashboard/notifications"
  @card_hover "transition-shadow hover:shadow-[0_2px_10px_rgba(30,28,24,0.08)]"

  attr :card, :map, default: nil, doc: "the card of `MishkaCmsCore.Layouts.SidebarStatus.card/2`"
  attr :lines, :list, default: [], doc: "the lines it was made of, which decide what a press does"

  attr :now, :any,
    default: nil,
    doc: "the time an `:ok` card counts its check's age to; now when `nil`"

  @doc """
  The status card at the bottom of the sidebar, above its entries (`MishkaCmsCore.Layouts.SidebarStatus`),
  in the tone of its level: green for `:ok`, blue for `:info`, amber for `:warn`, red for
  `:error`, each dot with a soft halo that grows and fades behind it (still for a viewer who asked
  for reduced motion). It reads the card's title over its detail; an `:ok` card with no detail
  says how long ago the check ran, counted to `now` (`SidebarStatus.checked_label/2`).

    * no card: nothing;
    * one problem or note line with a link: the card opens its page;
    * several lines: the card is a button opening the list of the lines, beside the sidebar on a
      wide screen and as a sheet at the bottom of the screen on a phone, each line a link to its
      page; Escape and a click outside close it and `aria-expanded` follows it;
    * otherwise the card is not pressable.

  The keyboard focus ring is drawn in the card's own tone, and a click leaves no outline.
  """
  def status_card(%{card: nil} = assigns), do: ~H""

  def status_card(%{lines: [_first, _second | _rest]} = assigns) do
    assigns = assign(assigns, hover: @card_hover, detail: card_detail(assigns))

    ~H"""
    <div class="relative">
      <button
        type="button"
        id="admin-sidebar-status-card"
        data-state={card_state(@card.level)}
        data-level={@card.level}
        aria-controls="admin-sidebar-status-list"
        aria-expanded="false"
        phx-click={toggle_status()}
        class={[card_class(@card.level), "block w-full text-start", @hover]}
      >
        <.card_body level={@card.level} title={@card.title} detail={@detail} />
      </button>
      <.status_list title={@card.title} lines={@lines} />
    </div>
    """
  end

  def status_card(%{lines: [%{level: level, link: link}]} = assigns)
      when level != :ok and is_binary(link) do
    assigns = assign(assigns, hover: @card_hover, detail: card_detail(assigns), link: link)

    ~H"""
    <.link
      navigate={@link}
      id="admin-sidebar-status-card"
      data-state={card_state(@card.level)}
      data-level={@card.level}
      class={[card_class(@card.level), "block no-underline", @hover]}
    >
      <.card_body level={@card.level} title={@card.title} detail={@detail} />
    </.link>
    """
  end

  def status_card(assigns) do
    assigns = assign(assigns, :detail, card_detail(assigns))

    ~H"""
    <div
      id="admin-sidebar-status-card"
      data-state={card_state(@card.level)}
      data-level={@card.level}
      class={card_class(@card.level)}
    >
      <.card_body level={@card.level} title={@card.title} detail={@detail} />
    </div>
    """
  end

  defp card_state(:ok), do: "ok"
  defp card_state(_level), do: "issues"

  defp card_detail(%{card: %{level: :ok, detail: nil}, lines: [line]} = assigns),
    do: SidebarStatus.checked_label(line, assigns.now || DateTime.utc_now())

  defp card_detail(%{card: card}), do: card.detail

  attr :level, :atom, required: true
  attr :title, :string, required: true
  attr :detail, :string, default: nil

  defp card_body(assigns) do
    assigns = assign(assigns, :tone, card_tone(assigns.level))

    ~H"""
    <div class="flex items-center gap-2">
      <.card_dot level={@level} />
      <span class={["min-w-0 truncate text-[11.5px] font-bold", @tone.title]}>{@title}</span>
    </div>
    <div :if={@detail} class={["mt-[5px] truncate ps-4 text-[10.5px] font-medium", @tone.line]}>
      {@detail}
    </div>
    """
  end

  attr :level, :atom, required: true

  defp card_dot(assigns) do
    assigns = assign(assigns, :dot, card_tone(assigns.level).dot)

    ~H"""
    <span class="relative flex size-2 shrink-0">
      <span
        data-halo
        class={[
          "absolute inset-0 animate-ping rounded-full opacity-40 [animation-duration:2.4s] motion-reduce:hidden motion-reduce:animate-none",
          @dot
        ]}
      ></span>
      <span class={["relative size-2 rounded-full", @dot]}></span>
    </span>
    """
  end

  defp card_class(level),
    do: [
      "mb-2 rounded-[13px] border px-[13px] py-3 outline-none focus-visible:ring-2",
      card_tone(level).box
    ]

  defp card_tone(:ok),
    do: %{
      box: "border-[#e2ece5] bg-[#f3f8f4] focus-visible:ring-[#cfe3d6]",
      dot: "bg-[#1f9d6b]",
      title: "text-[#177a53]",
      line: "text-[#3f8a69]"
    }

  defp card_tone(:info),
    do: %{
      box: "border-[#dde6f6] bg-[#f2f6fd] focus-visible:ring-[#c9d8f1]",
      dot: "bg-[#4a7fd4]",
      title: "text-[#2f5fa8]",
      line: "text-[#5378b5]"
    }

  defp card_tone(:warn),
    do: %{
      box: "border-[#f3e7cd] bg-[#fefaf1] focus-visible:ring-[#ecdcb6]",
      dot: "bg-[#c8931f]",
      title: "text-[#9a6a07]",
      line: "text-[#a57a24]"
    }

  defp card_tone(:error),
    do: %{
      box: "border-[#f5dfdc] bg-[#fdf4f3] focus-visible:ring-[#f1cfca]",
      dot: "bg-[#c0392b]",
      title: "text-[#b3382d]",
      line: "text-[#bd5a50]"
    }

  attr :title, :string, required: true
  attr :lines, :list, required: true

  defp status_list(assigns) do
    ~H"""
    <div
      id="admin-sidebar-status-list"
      role="dialog"
      aria-label={@title}
      phx-click-away={close_status()}
      phx-window-keydown={close_status()}
      phx-key="Escape"
      class="absolute bottom-0 start-full z-[95] ms-3 hidden w-[260px] rounded-[14px] border border-[#ecebe6] bg-white p-1.5 shadow-[0_14px_34px_rgba(30,28,24,0.14)] max-[980px]:fixed max-[980px]:inset-x-0 max-[980px]:bottom-0 max-[980px]:start-0 max-[980px]:ms-0 max-[980px]:w-auto max-[980px]:rounded-b-none max-[980px]:pb-[max(8px,env(safe-area-inset-bottom))]"
    >
      <.status_line :for={line <- @lines} line={line} />
    </div>
    """
  end

  defp toggle_status do
    JS.toggle(to: "#admin-sidebar-status-list")
    |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "#admin-sidebar-status-card")
  end

  defp close_status do
    JS.hide(to: "#admin-sidebar-status-list")
    |> JS.set_attribute({"aria-expanded", "false"}, to: "#admin-sidebar-status-card")
  end

  attr :line, :map, required: true

  defp status_line(%{line: %{link: link}} = assigns) when is_binary(link) do
    ~H"""
    <.link
      navigate={@line.link}
      id={dom_id("admin-sidebar-status-line", @line.id)}
      data-level={@line.level}
      class="flex items-center gap-2 rounded-[10px] px-[10px] py-[7px] text-[12px] font-bold text-[#3a382f] no-underline hover:bg-[#f6f5f2] max-[980px]:min-h-11"
    >
      <span class={["size-2 shrink-0 rounded-full", card_tone(@line.level).dot]}></span>
      <span class="min-w-0 flex-1 truncate">{@line.label}</span>
      <.icon name="hero-arrow-right" class="size-3.5 shrink-0 text-[#a8a5a0]" />
    </.link>
    """
  end

  defp status_line(assigns) do
    ~H"""
    <div
      id={dom_id("admin-sidebar-status-line", @line.id)}
      data-level={@line.level}
      class="flex items-center gap-2 px-[10px] py-[7px] text-[12px] font-bold text-[#3a382f]"
    >
      <span class={["size-2 shrink-0 rounded-full", card_tone(@line.level).dot]}></span>
      <span class="min-w-0 flex-1 truncate">{@line.label}</span>
    </div>
    """
  end

  attr :item, :map, required: true
  attr :trail, :list, default: []
  attr :counts, :map, default: %{}
  attr :level, :integer, default: 0, doc: "0 for a top row, 1 and 2 for the entries under it"

  defp nav_link(assigns) do
    mark = mark(assigns.item, assigns.trail)

    assigns =
      assign(assigns,
        panel: dom_id("sbi", assigns.item.key),
        mark: mark,
        lit: lit?(mark, assigns.level)
      )

    ~H"""
    <div :if={@item.children != [] or @level == 1}>
      <div class={row_class(@level, @mark, @lit)}>
        <.entry_link
          item={@item}
          trail={@trail}
          counts={@counts}
          level={@level}
          fold={@item.children != [] && @panel}
        />
        <button
          :if={@item.children != []}
          type="button"
          data-fold
          aria-controls={@panel}
          aria-expanded={to_string(@item.key in @trail)}
          aria-label={gettext("Show or hide the entries under {$label}", label: label(@item.label))}
          phx-click={fold(@panel)}
          class={[
            "group flex shrink-0 items-center justify-center hover:bg-[#f7f6f3] hover:text-[#1b1a18]",
            (@level == 0 && "size-[30px] rounded-[8px]") || "me-1 size-6 rounded-[7px]",
            (@lit && "text-[#4f4bcc]") || "text-[#8a877f]"
          ]}
        >
          <.fold_arrow class={(@level == 0 && "size-[13px]") || "size-3"} />
        </button>
      </div>
      <div
        :if={@item.children != []}
        id={@panel}
        class={["mt-0.5 flex flex-col gap-0.5", @item.key not in @trail && "hidden"]}
      >
        <.nav_link
          :for={child <- @item.children}
          item={child}
          trail={@trail}
          counts={@counts}
          level={@level + 1}
        />
      </div>
    </div>
    <.entry_link
      :if={@item.children == [] and @level != 1}
      item={@item}
      trail={@trail}
      counts={@counts}
      level={@level}
    />
    """
  end

  # A row of the first level carries the rail at its start: indigo on the open page and on the entry
  # above it, pale on every other.
  defp row_class(0, _mark, lit),
    do: ["flex items-center gap-0.5 rounded-[10px]", lit && "bg-[#f2f1fc]"]

  defp row_class(_level, mark, lit) do
    [
      "ms-[22px] flex items-center rounded-e-[9px] border-s-2",
      (mark && "border-[#5b57d6]") || "border-[#e6e4de]",
      lit && "bg-[#f2f1fc]"
    ]
  end

  attr :class, :string, required: true

  # The arrow of a button that folds what is under it: down while that is open, and pointing the way
  # the page reads while it is closed.
  defp fold_arrow(assigns) do
    ~H"""
    <.icon
      name="hero-chevron-up-micro"
      class={"#{@class} rotate-90 transition-transform group-aria-expanded:rotate-180 rtl:-rotate-90 rtl:group-aria-expanded:-rotate-180"}
    />
    """
  end

  attr :item, :map, required: true
  attr :trail, :list, default: []
  attr :counts, :map, default: %{}
  attr :level, :integer, default: 0
  attr :fold, :any, default: nil, doc: "the id of the panel its press folds"
  attr :class, :string, default: "py-2 text-[13px] max-[980px]:min-h-12"

  defp entry_link(assigns) do
    mark = mark(assigns.item, assigns.trail)
    assigns = assign(assigns, mark: mark, lit: lit?(mark, assigns.level))

    ~H"""
    <.link
      navigate={entry_path(@item, @counts)}
      aria-current={@mark}
      phx-click={@fold && fold_parent(@fold)}
      class={[
        "flex min-w-0 flex-1 items-center transition-colors",
        link_class(@level, @class),
        @lit && ["bg-[#f2f1fc] text-[#4f4bcc]", (@level == 0 && "font-bold") || "font-extrabold"],
        @mark && !@lit && "font-bold text-[#17161a] hover:bg-[#f7f6f3]",
        !@mark &&
          [
            "font-semibold hover:bg-[#f7f6f3] hover:text-[#1b1a18]",
            (@level == 2 && "text-[#6f6d68]") || "text-[#5c5a54]"
          ]
      ]}
    >
      <span
        :if={@level == 0}
        class={[
          "flex size-[26px] shrink-0 items-center justify-center rounded-[8px]",
          @lit && "bg-[#e4e2f7] text-[#5b57d6]"
        ]}
      >
        <.entry_icon item={@item} class="size-4" />
      </span>
      <span
        :if={@level == 2}
        data-dot
        class={[
          "size-[5px] shrink-0 rounded-full",
          (@mark && "bg-[#5b57d6]") || "bg-[#cfcdc6]"
        ]}
      ></span>
      <span class="min-w-0 flex-1 truncate">{label(@item.label)}</span>
      <.count_chip
        key={@item.key}
        count={@counts[@item.key]}
        label={@item.count_label && label(@item.count_label)}
      />
    </.link>
    """
  end

  defp link_class(0, class), do: ["gap-3 rounded-[10px] px-[10px]", class]

  defp link_class(1, _class),
    do: "gap-2 rounded-e-[9px] py-1.5 ps-[14px] pe-2 text-[12.5px] leading-[1.45]"

  defp link_class(2, _class),
    do: "ms-10 gap-[9px] rounded-[9px] px-[10px] py-[5px] text-[12px] leading-[1.45]"

  attr :item, :map, required: true
  attr :class, :string, required: true

  # An entry's `icon_path` is its extension's own drawing; without one its heroicon stands there.
  defp entry_icon(%{item: %{icon_path: path}} = assigns) when is_binary(path) do
    ~H"""
    <svg
      data-icon-path
      viewBox="0 0 24 24"
      aria-hidden="true"
      fill="none"
      stroke="currentColor"
      stroke-width="1.6"
      stroke-linecap="round"
      stroke-linejoin="round"
      class={@class}
    >
      <path d={@item.icon_path} />
    </svg>
    """
  end

  defp entry_icon(assigns), do: ~H"<.icon name={@item.icon} class={@class} />"

  # An entry showing a number opens where that number is listed (`count_path`), else its page.
  defp entry_path(%{count_path: count_path, key: key} = item, counts)
       when is_binary(count_path) do
    case counts[key] do
      {number, _tone} when is_integer(number) and number > 0 -> count_path
      _none -> item.path
    end
  end

  defp entry_path(item, _counts), do: item.path

  attr :item, :map, required: true
  attr :from, :string, required: true
  attr :trail, :list, default: []
  attr :counts, :map, default: %{}

  defp level_row(assigns) do
    ~H"""
    <div class="flex items-stretch gap-0.5">
      <.entry_link item={@item} trail={@trail} counts={@counts} class="min-h-12 text-[14px]" />
      <button
        :if={@item.children != []}
        type="button"
        aria-label={gettext("Open the entries under {$label}", label: label(@item.label))}
        phx-click={swap(@from, dom_id("sbm", @item.key))}
        class="flex size-12 shrink-0 items-center justify-center rounded-[10px] text-[#a8a5a0] hover:bg-[#f6f5f2] hover:text-[#1b1a18]"
      >
        <.icon name="hero-chevron-right" class="size-4 rtl:rotate-180" />
      </button>
    </div>
    """
  end

  attr :key, :string, required: true
  attr :count, :any, default: nil
  attr :label, :string, default: nil, doc: "what the number counts, the item's `count_label`"

  defp count_chip(%{count: {number, tone}} = assigns) when is_integer(number) and number > 0 do
    assigns = assign(assigns, shown: Localized.number(number), tone: tone)

    ~H"""
    <span
      data-count={@key}
      title={@label && "#{@shown} #{@label}"}
      aria-label={@label && "#{@shown} #{@label}"}
      class={[
        "shrink-0 rounded-full px-[7px] py-px text-[10px] font-extrabold leading-[1.45]",
        (@tone == :attention && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#eceae4] text-[#3a382f]"
      ]}
    >
      {@shown}
    </span>
    """
  end

  defp count_chip(assigns), do: ~H""

  @doc """
  The admin topbar — search, theme toggle, notifications, and the user's menu: Account settings, the
  language the dashboard is read in, and Sign out — a DELETE of `sign_out` with the form's CSRF
  token, so one press signs out (the site's sign-out page, which asks first, is only for a plain GET
  of that address).

  The search box is `MishkaCmsCore.Layouts.TopbarSearch.Combo`, which lists what extensions find on
  the `"topbar:search"` event (`MishkaCmsCore.Layouts.TopbarSearch`); `placeholder` is what an
  extension says it searches on that page, `nil` for the core's own.

  `language` is the admin's language and `languages` the ones the menu offers
  (`MishkaCmsCore.Layouts.Nav` assigns both); picking one sends `PUT /admin/language` with
  `current_path` to come back to. Two are listed, the admin's own among them, and the rest behind
  "Show more".

  `items` is `@topbar_items`, what extensions add on the `"topbar:items"` event
  (`MishkaCmsCore.Layouts.TopbarItems`). They are drawn in order at the right, before the theme
  toggle, in `#admin-topbar-items`, each with `current_user`, `current_site`, `current_path` and `view`; with
  none, the slot is not drawn. `current_site` and `view` are for these items and the search box. Below
  640px only an item that sets `phone: true` stays (a control a person needs everywhere), and it
  draws itself small enough for the phone's bar.

  A master of a CMS with two active sites or more gets the site switcher
  (`MishkaCmsCore.Layouts.SiteSwitcher`) after the extensions' items, on every admin page and on a
  phone too; `admin_site` is the page's `@admin_site` (`MishkaCmsCore.Accounts.AdminSite`), what the
  switcher names and how it knows the page follows a pick. A site user never gets it.

  `needs` is `@topbar_needs`, the bell's "What needs you" items (`MishkaCmsCore.Layouts.TopbarNeeds`),
  listed above the notifications under one folding header per group (`TopbarNeeds.groups/1`), each
  opening its link. The bell's badge adds their counts to
  `notification_count`, the unread notifications.

  Below 640px the bar is the phone's, 60px tall: the menu button, the page's heading and the bell
  (with the user's menu, so Sign out stays in reach). The heading is two lines at most, broken only
  between words. Below 560px the bar stays one row, 56px for a one-line title: its buttons are
  40px, the size a finger still hits, and the title is 15.5px, so a title as long as
  "Subscriptions" keeps its row beside them; a longer one takes its second line and the bar grows
  by it.

  On the page of one thing in a section with a phone menu (`section.back`) a back arrow stands in
  the menu button's place on a phone. The heading names where it goes over the page's own title
  (`page_title`) and opens no sheet. A page that belongs somewhere else than its list, a run to its
  workflow, assigns `:topbar_back` itself: `%{label: name, path: path}`.

  On a touch screen wider than 560px (a tablet, `pointer-coarse:`) every button of the bar is 44px, the
  size a finger needs, and the rows of the bell's panel and the status panel keep their 44px rows.
  The search box gives way to the phone's search button once it has less than 12rem of the bar
  (a container query), so a crowded bar never draws a box too narrow to read. `section` is `@topbar_section`
  (`MishkaCmsCore.Sidebar.section/1`): its `eyebrow` is drawn small above its `title`, "Admin
  console" and "MishkaCMS" where the sidebar names neither. The search box, the extensions' items
  and the theme toggle are not drawn there.
  """
  attr :current_user, :any, default: nil
  attr :current_site, :any, default: nil

  attr :admin_site, :string,
    default: nil,
    doc: "the page's `@admin_site`, `MishkaCmsCore.Accounts.AdminSite`"

  attr :view, :atom, default: nil
  attr :items, :list, default: []
  attr :status, :list, default: [], doc: "`@topbar_status`, `MishkaCmsCore.Layouts.TopbarStatus`"
  attr :needs, :list, default: []
  attr :section, :map, default: nil

  attr :menu, :list,
    default: [],
    doc:
      "`@topbar_menu`, the pages of the section's sheet, `MishkaCmsCore.Sidebar.section_menu/2`"

  attr :back, :map,
    default: nil,
    doc: "the page's own `@topbar_back` (`%{label: name, path: path}`), before the section's"

  attr :page_title, :string, default: nil, doc: "the title of the page of one thing, on a phone"
  attr :counts, :map, default: %{}, doc: "`@sidebar_counts`, the numbers the sheet's pages show"
  attr :placeholder, :string, default: nil
  attr :notification_count, :integer, default: 0
  attr :notification_recent, :list, default: []
  attr :current_path, :string, default: nil

  attr :current_query, :string,
    default: nil,
    doc: "the query of the page's address, which a site pick keeps (`AdminSite.here/1`)"

  attr :language, :string, default: "en"
  attr :languages, :list, default: []

  attr :sign_out, :string,
    default: "/auth/sign-out",
    doc:
      "the route Sign out sends its DELETE to, with the form's CSRF token: one press signs out " <>
        "and goes home; the sign-out page asks only a plain GET of that address"

  def topbar(assigns) do
    {shown, more} = split_languages(assigns.languages, assigns.language)

    assigns =
      assign(assigns,
        shown_languages: shown,
        more_languages: more,
        bell_count: assigns.notification_count + TopbarNeeds.total(assigns.needs),
        status_level: TopbarStatus.level(assigns.status),
        section: assigns.section || %{eyebrow: nil, title: nil},
        sheet?: assigns.menu != [],
        up: assigns.section[:back] && (assigns.back || assigns.section.back)
      )

    ~H"""
    <header class="relative z-40 flex h-[66px] flex-none items-center gap-4 border-b border-[#ecebe6] bg-white/80 px-7 backdrop-blur-[10px] max-[560px]:h-auto! max-[560px]:min-h-14 max-[560px]:gap-2! max-[560px]:px-[14px]! max-[560px]:py-[7.5px] max-[640px]:h-[60px]! max-[640px]:gap-2! max-[640px]:bg-white! max-[640px]:px-3!">
      <button
        type="button"
        id="admin-menu-button"
        aria-label={gettext("Open menu")}
        phx-click={open_drawer()}
        title={gettext("Open menu")}
        class={[
          "hidden size-[39px] shrink-0 items-center justify-center rounded-[11px] border border-[#ecebe6] bg-white text-[#5c5a54] pointer-coarse:size-11 max-[980px]:flex!",
          @up && "max-[640px]:hidden!",
          phone_button()
        ]}
      >
        <.icon name="hero-bars-3" class="size-[18px]" />
      </button>

      <.link
        :if={@up}
        id="admin-phone-back"
        navigate={@up.path}
        aria-label={gettext("Back to {$label}", label: label(@up.label))}
        class={[
          "hidden shrink-0 items-center justify-center text-[#5c5a54] max-[640px]:flex!",
          phone_button()
        ]}
      >
        <.icon name="hero-chevron-left" class="size-[18px] rtl:rotate-180" />
      </.link>

      <div
        id="admin-phone-section"
        class="hidden min-w-0 flex-1 max-[640px]:block!"
      >
        <.phone_heading
          :if={@up}
          section={%{eyebrow: @up.label, title: @page_title || @section.title}}
        />
        <button
          :if={@sheet? && !@up}
          type="button"
          id="admin-section-switch"
          aria-haspopup="dialog"
          aria-controls="admin-section-sheet"
          aria-label={gettext("Open the {$section} menu", section: label(@section.eyebrow))}
          phx-click={JS.show(to: "#admin-section-sheet")}
          class="flex min-h-10 w-full min-w-0 cursor-pointer flex-col justify-center border-0 bg-transparent p-0 text-start"
        >
          <.phone_heading section={@section} chevron />
        </button>
        <.phone_heading :if={!@sheet? && !@up} section={@section} />
      </div>

      <div class={["contents", @sheet? && "max-[640px]:hidden!"]}>
        <.live_component
          module={TopbarSearch.Combo}
          id="admin-topbar-search"
          current_user={@current_user}
          current_site={@current_site}
          current_path={@current_path}
          placeholder={@placeholder}
          view={@view}
        />
      </div>

      <.section_sheet
        :if={@sheet?}
        section={@section}
        menu={@menu}
        counts={@counts}
        current_user={@current_user}
      />

      <div class="flex-1 max-[640px]:hidden"></div>

      <div class="relative flex shrink-0 items-center gap-[11px] max-[640px]:gap-2">
        <div
          :if={@items != []}
          id="admin-topbar-items"
          class={[
            "flex shrink-0 items-center gap-[11px]",
            !Enum.any?(@items, & &1[:phone]) && "max-[640px]:hidden!"
          ]}
        >
          <div
            :for={item <- @items}
            id={dom_id("topbar-item", item.id)}
            class={["flex items-center", !item[:phone] && "max-[640px]:hidden!"]}
          >
            <.live_component
              :if={item[:module]}
              module={item.module}
              id={item.id}
              current_user={@current_user}
              current_site={@current_site}
              current_path={@current_path}
              view={@view}
            />
            {if render = item[:render],
              do:
                render.(%{
                  id: item.id,
                  current_user: @current_user,
                  current_site: @current_site,
                  current_path: @current_path,
                  view: @view
                })}
          </div>
        </div>

        <.live_component
          :if={AdminSite.master?(@current_user)}
          module={SiteSwitcher}
          id="admin-site-switcher"
          current_user={@current_user}
          current_path={@current_path}
          current_query={@current_query}
          admin_site={@admin_site}
          counts={@counts}
        />

        <div :if={@status != []} class="relative">
          <button
            type="button"
            id="topbar-status"
            data-level={@status_level}
            aria-label={gettext("Status of this site")}
            aria-controls="topbar-status-panel"
            phx-click={JS.toggle(to: "#topbar-status-panel")}
            class={[
              "flex h-[39px] items-center gap-2 rounded-[11px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#f7f6f3] pointer-coarse:h-11",
              phone_button()
            ]}
          >
            <span class={["size-2 shrink-0 rounded-full", status_dot(@status_level)]}></span>
            <span class="max-[640px]:sr-only">{status_word(@status_level)}</span>
          </button>
          <div
            id="topbar-status-panel"
            role="dialog"
            aria-label={gettext("Status of this site")}
            phx-click-away={JS.hide(to: "#topbar-status-panel")}
            phx-window-keydown={JS.hide(to: "#topbar-status-panel")}
            phx-key="Escape"
            class="absolute end-0 top-[46px] z-[60] hidden w-[320px] max-w-[calc(100vw-1.5rem)] rounded-[14px] border border-[#ecebe6] bg-white p-2 shadow-[0_14px_34px_rgba(30,28,24,0.14)]"
          >
            <div
              :for={line <- @status}
              id={dom_id("topbar-status-line", line.id)}
              data-level={line.level}
              class="flex items-start gap-2.5 rounded-[10px] px-2.5 py-2"
            >
              <span class={["mt-[5px] size-2 shrink-0 rounded-full", status_dot(line.level)]}></span>
              <span class="min-w-0 flex-1">
                <span class="block text-[12.5px] font-bold text-[#17161a]">{line.label}</span>
                <span :if={line.detail} class="block text-[11.5px] font-medium text-[#6f6d68]">
                  {line.detail}
                </span>
                <.link
                  :if={line.link}
                  navigate={line.link}
                  class="mt-1 inline-flex min-h-11 items-center text-[12px] font-bold text-[#4f4bcc] min-[641px]:pointer-fine:min-h-0"
                >
                  {gettext("Open")}
                </.link>
              </span>
            </div>
          </div>
        </div>

        <button
          type="button"
          phx-click={JS.dispatch("phx:set-theme")}
          data-phx-theme="dark"
          title={gettext("Switch to dark")}
          aria-label={gettext("Switch to dark")}
          class="flex size-[39px] pointer-coarse:size-11 items-center justify-center rounded-[11px] border border-[#ecebe6] bg-white text-[#5c5a54] hover:bg-[#f7f6f3] [[data-theme=dark]_&]:hidden max-[640px]:hidden!"
        >
          <.icon name="hero-moon" class="size-[17px]" />
        </button>
        <button
          type="button"
          phx-click={JS.dispatch("phx:set-theme")}
          data-phx-theme="light"
          title={gettext("Switch to light")}
          aria-label={gettext("Switch to light")}
          class="hidden size-[39px] pointer-coarse:size-11 items-center justify-center rounded-[11px] border border-[#ecebe6] bg-white text-[#5c5a54] hover:bg-[#f7f6f3] [[data-theme=dark]_&]:flex max-[640px]:hidden!"
        >
          <.icon name="hero-sun" class="size-[17px] text-[#c8931f]" />
        </button>

        <div>
          <button
            type="button"
            id="topbar-bell"
            aria-label={gettext("What needs you")}
            phx-click={JS.toggle(to: "#topbar-notifs")}
            class={[
              "relative flex size-[39px] items-center justify-center rounded-[11px] border border-[#ecebe6] bg-white text-[#5c5a54] hover:bg-[#f7f6f3] pointer-coarse:size-11",
              phone_button()
            ]}
          >
            <.icon name="hero-bell" class="size-[17px]" />
            <span
              :if={@bell_count > 0}
              data-bell-count={@bell_count}
              class="absolute -end-[5px] -top-[5px] flex h-[17px] min-w-[17px] items-center justify-center rounded-full border-2 border-white bg-[#5b57d6] px-1 text-[9.5px] font-bold text-white max-[640px]:end-[3px]! max-[640px]:top-[3px]! max-[640px]:h-4! max-[640px]:min-w-4! max-[640px]:border-0!"
            >
              {if @bell_count > 9, do: "9+", else: @bell_count}
            </span>
          </button>
          <div
            id="topbar-notifs"
            phx-click-away={JS.hide(to: "#topbar-notifs")}
            phx-window-keydown={JS.hide(to: "#topbar-notifs")}
            phx-key="Escape"
            class="absolute end-0 top-[52px] z-[60] hidden w-[360px] max-w-[calc(100vw-2rem)] overflow-hidden rounded-[16px] border border-[#ecebe6] bg-white shadow-[0_18px_44px_rgba(30,28,24,0.16)]"
          >
            <div
              :if={@needs != []}
              id="topbar-needs"
              phx-hook="RememberFolds"
              class="border-b border-[#f0efea] p-2"
            >
              <div class="px-2 pb-1.5 pt-1.5 font-['Space_Grotesk'] text-[14px] font-bold text-[#17161a]">
                {gettext("What needs you")}
              </div>
              <.need_group :for={group <- TopbarNeeds.groups(@needs)} group={group} />
            </div>

            <div class="flex items-center justify-between gap-2 border-b border-[#f0efea] px-4 py-[15px]">
              <span class="font-['Space_Grotesk'] text-[14px] font-bold text-[#17161a]">
                {gettext("Notifications")}
                <span :if={@notification_count > 0} class="text-xs text-[#5b57d6]">
                  · {gettext(".input {$count :number}\n.match $count\n* {{{$count} unread}}",
                    count: @notification_count
                  )}
                </span>
              </span>
              <button
                :if={@notification_count > 0}
                type="button"
                phx-click="notify_read_all"
                class="shrink-0 text-[11px] font-semibold text-[#5b57d6] hover:underline"
              >
                {gettext("Mark all read")}
              </button>
            </div>

            <p
              :if={@notification_recent == []}
              class="px-4 py-6 text-center text-[12.5px] text-[#a8a5a0]"
            >
              {gettext("You're all caught up.")}
            </p>

            <div class="max-h-96 overflow-y-auto scroll-thin">
              <div
                :for={n <- @notification_recent}
                id={"bell-notif-#{n.id}"}
                class="group flex items-start gap-[11px] border-b border-[#f4f3ef] px-4 py-[13px] hover:bg-[#faf9f6]"
              >
                <%!-- Click the body: mark read AND go to its link; a file downloads in place. --%>
                <.dynamic_tag
                  tag_name={notif_open_tag(n)}
                  {notif_open_attrs(n)}
                  phx-value-id={n.id}
                  class="flex min-w-0 flex-1 items-start gap-[11px] text-start"
                >
                  <%!-- Inline SVG (not a hero-* mask): the browser-JIT admin only bundles the heroicon
                       masks the site's compiled CSS uses, so arbitrary notification icons render
                       blank. This waveform matches the React reference and always renders. --%>
                  <span class={[
                    "mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-[9px]",
                    notif_chip_class(Map.get(n, :severity))
                  ]}>
                    <svg
                      class="size-[15px]"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      stroke-width="2"
                      stroke-linecap="round"
                      stroke-linejoin="round"
                    >
                      <path d="M3 12h4l2 6 4-14 2 8h6" />
                    </svg>
                  </span>
                  <span class="min-w-0 flex-1">
                    <span class={[
                      "block truncate text-[12.5px]",
                      is_nil(n.read_at) && "font-semibold text-[#1b1a18]",
                      n.read_at && "text-[#5c5a54]"
                    ]}>
                      {Gettext.gettext(MishkaCmsCore.Gettext, n.title)}
                    </span>
                    <span
                      :if={n.body}
                      class="mt-px block truncate text-[11.5px] font-medium text-[#8a877f]"
                    >
                      {n.body}
                    </span>
                  </span>
                </.dynamic_tag>

                <%!-- React shows the relative time top-right; our extra "mark read" button reveals
                     over it on hover (so the resting layout matches React). --%>
                <div class="relative mt-0.5 shrink-0">
                  <span class={[
                    "block whitespace-nowrap text-[11px] font-medium text-[#a8a5a0]",
                    is_nil(n.read_at) && "group-hover:invisible"
                  ]}>
                    {notif_time(n.inserted_at)}
                  </span>
                  <button
                    :if={is_nil(n.read_at)}
                    type="button"
                    phx-click="notify_read"
                    phx-value-id={n.id}
                    title={gettext("Mark read")}
                    class="absolute end-0 top-1/2 hidden -translate-y-1/2 rounded-md p-1 text-[#a8a5a0] hover:bg-[#f0efea] hover:text-[#5c5a54] group-hover:block"
                  >
                    <.icon name="hero-check" class="size-4" />
                  </button>
                </div>
              </div>
            </div>

            <.link
              navigate={inbox_link(@notification_count)}
              class="block min-h-11 px-4 py-3 text-center text-[12.5px] font-semibold text-[#5b57d6] hover:bg-[#faf9f6]"
            >
              {gettext("View all activity")}
            </.link>
          </div>
        </div>

        <div class="relative">
          <button
            type="button"
            id="topbar-user-trigger"
            aria-haspopup="menu"
            aria-controls="topbar-user"
            phx-click={JS.toggle(to: "#topbar-user") |> JS.focus_first(to: "#topbar-user")}
            class={[
              "flex items-center justify-center gap-2.5 rounded-[30px] border border-[#ecebe6] bg-white py-1 ps-1 pe-3 hover:bg-[#f7f6f3] pointer-coarse:min-h-11 pointer-coarse:ps-1.5 max-[560px]:min-h-11! max-[560px]:min-w-11! max-[560px]:py-0.5! max-[560px]:pe-1!",
              @sheet? && "max-[640px]:hidden!"
            ]}
          >
            <span class="flex size-[31px] items-center justify-center rounded-full bg-[linear-gradient(140deg,#6d69e6,#4f4bcc)] font-['Space_Grotesk'] text-[12px] font-bold text-white">
              {avatar_initial(@current_user)}
            </span>
            <span
              data-role="user-email"
              class="text-[12.5px] font-medium text-[#3a382f] max-[560px]:hidden"
            >
              {user_email(@current_user)}
            </span>
          </button>
          <div
            id="topbar-user"
            phx-hook={menu_keys()}
            phx-click-away={close_account()}
            phx-window-keydown={close_account()}
            phx-key="Escape"
            class="absolute end-0 top-[52px] z-[60] hidden w-[250px] overflow-hidden rounded-[16px] border border-[#ecebe6] bg-white shadow-[0_18px_44px_rgba(30,28,24,0.16)]"
          >
            <div class="flex items-center gap-[11px] border-b border-[#f0efea] px-4 py-[15px]">
              <span class="flex size-[38px] items-center justify-center rounded-[11px] bg-[linear-gradient(140deg,#6d69e6,#4f4bcc)] font-['Space_Grotesk'] text-[14px] font-bold text-white">
                {avatar_initial(@current_user)}
              </span>
              <div class="min-w-0">
                <div class="truncate text-[11.5px] font-medium text-[#8a877f]">
                  {user_email(@current_user)}
                </div>
              </div>
            </div>
            <div class="p-1.5">
              <.link
                navigate="/admin/dashboard/settings?tab=preferences"
                id="topbar-account-settings"
                class="flex items-center gap-[11px] rounded-[9px] px-[11px] py-[9px] text-[13px] font-medium text-[#3a382f] hover:bg-[#f6f5f2]"
              >
                <.icon name="hero-cog-6-tooth" class="size-4 text-[#7c7a75]" /> {gettext(
                  "Account settings"
                )}
              </.link>
              <div class="mx-1 my-1.5 h-px bg-[#f0efea]"></div>
              <.form
                :if={@languages != []}
                for={%{}}
                id="admin-language-form"
                action="/admin/language"
                method="put"
              >
                <input type="hidden" name="return_to" value={@current_path || "/admin/dashboard"} />
                <div class="px-[11px] pb-1 pt-1 text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#a8a5a0]">
                  {gettext("Language")}
                </div>
                <.language_choice :for={code <- @shown_languages} code={code} current={@language} />
                <div :if={@more_languages != []} id="admin-language-rest" class="hidden">
                  <.language_choice :for={code <- @more_languages} code={code} current={@language} />
                </div>
                <button
                  :if={@more_languages != []}
                  type="button"
                  id="admin-language-more"
                  phx-click={toggle_more_languages()}
                  class="flex w-full items-center gap-[11px] rounded-[9px] px-[11px] py-[7px] text-start text-[12px] font-semibold text-[#5b57d6] hover:bg-[#f6f5f2]"
                >
                  <.icon name="hero-chevron-down" class="size-4" />
                  {gettext("Show {$count} more", count: length(@more_languages))}
                </button>
                <button
                  :if={@more_languages != []}
                  type="button"
                  id="admin-language-less"
                  phx-click={toggle_more_languages()}
                  class="hidden w-full items-center gap-[11px] rounded-[9px] px-[11px] py-[7px] text-start text-[12px] font-semibold text-[#5b57d6] hover:bg-[#f6f5f2] [&:not(.hidden)]:flex"
                >
                  <.icon name="hero-chevron-up" class="size-4" />
                  {gettext("Show less")}
                </button>
              </.form>
              <div :if={@languages != []} class="mx-1 my-1.5 h-px bg-[#f0efea]"></div>
              <.form for={%{}} id="admin-sign-out-form" action={@sign_out} method="delete">
                <button
                  type="submit"
                  id="admin-sign-out"
                  class="flex w-full cursor-pointer items-center gap-[11px] rounded-[9px] px-[11px] py-[9px] text-start text-[13px] font-semibold text-[#d5544b] hover:bg-[#fbe9e7]"
                >
                  <.icon name="hero-arrow-right-on-rectangle" class="size-4" /> {gettext("Sign out")}
                </button>
              </.form>
            </div>
          </div>
        </div>
      </div>
    </header>
    """
  end

  # The focus goes back to the button only from inside the menu, so an Escape while it is shut, or a
  # click on something else, moves nothing.
  defp close_account do
    [to: "#topbar-user-trigger:has(+ #topbar-user:focus-within)"]
    |> JS.focus()
    |> JS.hide(to: "#topbar-user")
  end

  # The arrow keys of gervaz's menus, which find the button as the menu's id and `-trigger`. gervaz
  # 0.0.16 has none for a menu: Tab goes through the items there.
  defp menu_keys do
    if Code.ensure_loaded?(Tailwind) and function_exported?(Tailwind, :menu_hook, 0),
      do: inspect(Tailwind) <> ".MenuKeys"
  end

  attr :group, :map, required: true

  # One extension's items under a header with their total; the header folds the list, which starts
  # open, and `RememberFolds` keeps the fold across pages as the sidebar keeps its groups.
  defp need_group(assigns) do
    assigns = assign(assigns, :panel, dom_id("topbar-needs", assigns.group.id))

    ~H"""
    <div>
      <button
        type="button"
        data-fold
        aria-expanded="true"
        aria-controls={@panel}
        phx-click={fold(@panel)}
        class="group flex min-h-11 w-full items-center gap-2 rounded-[10px] px-2.5 py-1 text-start hover:bg-[#faf9f6] min-[641px]:pointer-fine:min-h-0"
      >
        <span class="text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#a8a5a0]">
          {@group.label}
        </span>
        <span class="h-px flex-1 bg-[#e6e4de]"></span>
        <span
          data-group-count={@group.count}
          class="shrink-0 rounded-full bg-[#f0efea] px-1.5 py-px text-[10.5px] font-bold leading-[16px] text-[#5c5a54]"
        >
          {@group.count}
        </span>
        <.icon
          name="hero-chevron-down"
          class="size-[13px] text-[#c2bfb6] transition-transform group-aria-expanded:rotate-180"
        />
      </button>
      <div id={@panel}>
        <.need_row :for={need <- @group.needs} need={need} />
      </div>
    </div>
    """
  end

  attr :need, :map, required: true

  # A row with a link navigates live, as `<.link navigate>` does; a row without one is not a link.
  defp need_row(assigns) do
    assigns = assign(assigns, :opens, opens(assigns.need.link))

    ~H"""
    <.dynamic_tag
      tag_name={(@need.link && "a") || "div"}
      id={dom_id("topbar-need", @need.id)}
      data-tone={@need.tone}
      {@opens}
      class={[
        "flex min-h-11 items-start gap-2.5 rounded-[10px] px-2.5 py-2 text-start min-[641px]:pointer-fine:min-h-0",
        @need.link && "hover:bg-[#faf9f6]"
      ]}
    >
      <span class={["mt-[5px] size-2 shrink-0 rounded-full", need_dot(@need.tone)]}></span>
      <span class="min-w-0 flex-1">
        <span class="block text-[12.5px] font-bold text-[#17161a]">{@need.title}</span>
        <span :if={@need.detail} class="block text-[11px] font-medium text-[#6f6d68]">
          {@need.detail}
        </span>
      </span>
      <span class={[
        "shrink-0 rounded-full px-1.5 py-px text-[10.5px] font-bold leading-[16px]",
        notif_chip_class(@need.tone)
      ]}>
        {@need.count}
      </span>
    </.dynamic_tag>
    """
  end

  defp opens(nil), do: %{}

  defp opens(link),
    do: %{"href" => link, "data-phx-link" => "redirect", "data-phx-link-state" => "push"}

  # The menu button and the bell on a phone: 44px, borderless, on the page's own grey.
  attr :section, :map, required: true
  attr :chevron, :boolean, default: false

  defp phone_heading(assigns) do
    ~H"""
    <span
      data-role="eyebrow"
      class="flex min-w-0 items-center gap-[5px] text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#4f4bcc]"
    >
      <span class="truncate">
        {(@section.eyebrow && label(@section.eyebrow)) || gettext("Admin console")}
      </span>
      <.icon :if={@chevron} name="hero-chevron-down" class="size-[11px] shrink-0" />
    </span>
    <span
      data-role="title"
      class="line-clamp-2 break-normal hyphens-none text-ellipsis font-['Space_Grotesk'] text-[17px] font-semibold leading-[1.15] text-[#17161a] max-[560px]:text-[15.5px]"
    >
      {(@section.title && label(@section.title)) || "MishkaCMS"}
    </span>
    """
  end

  attr :section, :map, required: true
  attr :menu, :list, required: true
  attr :counts, :map, default: %{}
  attr :current_user, :any, default: nil

  # The phone's sheet of a section that sets `phone_menu`: its pages as tiles, the pages under one
  # as chips, then the search and the account, which the bar leaves out for it. Drawn in the
  # portals, out of the top bar whose backdrop filter would hold a fixed element; opened by the
  # section's name in the bar or by `JS.show(to: "#admin-section-sheet")` from the section's own
  # pages (a bar of its own, say).
  defp section_sheet(assigns) do
    hide = JS.hide(to: "#admin-section-sheet")

    assigns =
      assign(assigns,
        hide: hide,
        here: assigns.section[:here],
        search:
          hide
          |> JS.show(to: "#admin-topbar-search-sheet", display: "flex")
          |> JS.focus(to: "#admin-topbar-search-sheet-input"),
        account: hide |> JS.show(to: "#topbar-user") |> JS.focus_first(to: "#topbar-user")
      )

    ~H"""
    <.portal id="admin-section-sheet-portal" target="#admin-portals">
      <div id="admin-section-sheet" class="fixed inset-0 z-[85] hidden">
        <button
          type="button"
          aria-label={gettext("Close")}
          phx-click={@hide}
          class="absolute inset-0 size-full cursor-default border-0 bg-[rgba(23,22,26,0.42)]"
        ></button>
        <div
          role="dialog"
          aria-modal="true"
          aria-label={gettext("{$section} menu", section: label(@section.eyebrow))}
          phx-window-keydown={@hide}
          phx-key="Escape"
          class="absolute inset-x-0 bottom-0 max-h-[78vh] overflow-y-auto rounded-t-[24px] bg-white px-[14px] pt-2.5 pb-[max(20px,env(safe-area-inset-bottom))] shadow-[0_-16px_44px_rgba(23,22,26,0.24)]"
        >
          <div class="mx-auto mb-3 h-[5px] w-11 rounded-[3px] bg-[#dcdad3]"></div>
          <div class="flex items-center justify-between px-1 pb-2.5">
            <span class="font-['Space_Grotesk'] text-[17px] font-semibold text-[#17161a]">
              {label(@section.eyebrow)}
            </span>
            <button
              type="button"
              phx-click={@hide}
              class="min-h-10 cursor-pointer border-0 bg-transparent px-1.5 text-[12.5px] font-extrabold text-[#4f4bcc]"
            >
              {gettext("Close")}
            </button>
          </div>
          <div class="grid grid-cols-2 items-start gap-[9px]">
            <div
              :for={entry <- @menu}
              data-key={entry.key}
              class={[
                "rounded-[14px] border p-1",
                (Enum.any?([entry | entry.children], &(&1.key == @here)) &&
                   "border-[#c3c1f0] bg-[#f2f1fc]") ||
                  "border-[#ecebe6] bg-white"
              ]}
            >
              <.link
                navigate={entry.path}
                phx-click={@hide}
                class="flex min-h-[46px] w-full items-center gap-[9px] px-2 text-start"
              >
                <span class="flex size-7 shrink-0 items-center justify-center rounded-[9px] bg-[#f2f1fc] text-[#4f4bcc]">
                  <.entry_icon item={entry} class="size-[15px]" />
                </span>
                <span class="min-w-0 flex-1 text-[13px] font-bold text-[#17161a]">
                  {label(entry.label)}
                </span>
                <.count_chip
                  key={entry.key}
                  count={@counts[entry.key]}
                  label={entry.count_label && label(entry.count_label)}
                />
              </.link>
              <div :if={entry.children != []} class="flex flex-wrap gap-[5px] ps-[45px] pe-2 pb-[7px]">
                <.link
                  :for={kid <- entry.children}
                  navigate={kid.path}
                  phx-click={@hide}
                  data-key={kid.key}
                  aria-current={kid.key == @here && "page"}
                  class={[
                    "inline-flex min-h-10 items-center rounded-[9px] border px-2.5 text-[11.5px] font-bold",
                    (kid.key == @here && "border-[#5b57d6] bg-white text-[#4f4bcc]") ||
                      "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
                  ]}
                >
                  {label(kid.label)}
                </.link>
              </div>
            </div>
          </div>
          <div class="mt-3 grid grid-cols-2 gap-[9px] border-t border-[#f0efea] pt-3">
            <button
              type="button"
              id="admin-section-sheet-search"
              phx-click={@search}
              class="flex min-h-[46px] cursor-pointer items-center gap-[9px] rounded-[14px] border border-[#ecebe6] bg-white px-3 text-start text-[13px] font-bold text-[#17161a]"
            >
              <.icon name="hero-magnifying-glass" class="size-4 text-[#5c5a54]" />
              {gettext("Search")}
            </button>
            <button
              type="button"
              id="admin-section-sheet-account"
              phx-click={@account}
              class="flex min-h-[46px] min-w-0 cursor-pointer items-center gap-[9px] rounded-[14px] border border-[#ecebe6] bg-white px-3 text-start text-[13px] font-bold text-[#17161a]"
            >
              <span class="flex size-6 shrink-0 items-center justify-center rounded-full bg-[linear-gradient(140deg,#6d69e6,#4f4bcc)] font-['Space_Grotesk'] text-[11px] font-bold text-white">
                {avatar_initial(@current_user)}
              </span>
              {gettext("Account")}
            </button>
          </div>
        </div>
      </div>
    </.portal>
    """
  end

  defp phone_button,
    do:
      "max-[640px]:size-11! max-[640px]:rounded-[12px]! max-[640px]:border-0! max-[640px]:bg-[#f6f5f2]! max-[640px]:text-[#3a382f]! max-[560px]:size-10!"

  defp need_dot(:error), do: "bg-[#d5544b]"
  defp need_dot(:warn), do: "bg-[#e0a23a]"
  defp need_dot(:success), do: "bg-[#1f9d6b]"
  defp need_dot(_info), do: "bg-[#5b57d6]"

  @first_year 2026
  @default_credit %{name: "Mishka CMS", url: "https://mishka.tools/cms"}

  attr :code, :string, required: true
  attr :current, :string, required: true

  defp language_choice(assigns) do
    ~H"""
    <button
      type="submit"
      name="language"
      value={@code}
      id={"admin-language-" <> @code}
      aria-current={@code == @current && "true"}
      class={[
        "flex w-full items-center gap-[11px] rounded-[9px] px-[11px] py-[8px] text-start text-[13px] hover:bg-[#f6f5f2]",
        (@code == @current && "font-bold text-[#4f4bcc]") || "font-medium text-[#3a382f]"
      ]}
    >
      <.icon name="hero-language" class="size-4 text-[#7c7a75]" />
      <span class="flex-1">{Languages.name(@code)}</span>
      <span class="text-[10.5px] font-semibold uppercase text-[#a8a5a0]">{@code}</span>
      <.icon :if={@code == @current} name="hero-check" class="size-4 text-[#5b57d6]" />
    </button>
    """
  end

  # TWO LANGUAGES ARE LISTED, THE ADMIN'S OWN AMONG THEM; the rest wait behind "Show more", in the
  # order the site gives them.
  @listed_languages 2

  defp split_languages(languages, current) do
    if length(languages) <= @listed_languages do
      {languages, []}
    else
      first = Enum.take(languages, @listed_languages)

      listed =
        if current in first or current not in languages,
          do: first,
          else: Enum.take(first, @listed_languages - 1) ++ [current]

      {Enum.filter(languages, &(&1 in listed)), Enum.reject(languages, &(&1 in listed))}
    end
  end

  defp toggle_more_languages do
    JS.toggle_class("hidden", to: "#admin-language-rest")
    |> JS.toggle_class("hidden", to: "#admin-language-more")
    |> JS.toggle_class("hidden", to: "#admin-language-less")
  end

  @doc """
  The line under every admin page: "© <years> · Powered by <name> v<version>", where the name links
  to the product's own page and the version, smaller and lighter, is the host application's
  (`MishkaCmsCore.Helpers.host_version/0`). An extension's credit shows its own `version:` when it
  gives one, and no version when it does not.

  `credit` is `%{name: name, url: url}`, with an optional `version`: what `MishkaCmsCore.Layouts.Nav` assigns as
  `@footer_credit` from the extension that owns the page — or `nil` on the core's own pages, which
  credit Mishka CMS. Only "Powered by" is translated; a product name is not. With `shown` false (an
  extension that draws no such line, `MishkaCmsCore.Sidebar.footer?/1`) nothing is drawn.
  """
  attr :credit, :map, default: nil
  attr :shown, :boolean, default: true

  def footer_credit(%{shown: false} = assigns), do: ~H""

  def footer_credit(assigns) do
    credit = assigns.credit || Map.put(@default_credit, :version, Helpers.host_version())
    assigns = assign(assigns, :credit, credit)

    ~H"""
    <footer
      id="admin-footer"
      class="mx-auto mt-12 max-w-[1340px] border-t border-[#ecebe6] pt-5 text-center text-[11.5px] font-medium text-[#8a877f]"
    >
      © {copyright_years()} · {gettext("Powered by")}
      <a
        href={@credit.url}
        target="_blank"
        rel="noopener noreferrer"
        class="font-semibold text-[#5b57d6] hover:underline"
      >
        {@credit.name}
      </a>
      <span
        :if={@credit[:version] not in [nil, ""]}
        class="ml-0.5 text-[10.5px] font-normal text-[#a8a5a0]"
      >
        v{@credit[:version]}
      </span>
    </footer>
    """
  end

  @doc """
  The years the footer's copyright line covers, from 2026 up to `today`'s year: `"2026"` during
  2026, `"2026-2027"` in 2027, and so on.
  """
  @spec copyright_years(Date.t()) :: String.t()
  def copyright_years(today \\ TimeZones.today())

  def copyright_years(%Date{year: year}) when year <= @first_year, do: "#{@first_year}"
  def copyright_years(%Date{year: year}), do: "#{@first_year}-#{year}"

  # A sidebar label is marked with `gettext_noop/1` where it is declared, at compile time.
  # The dot and the word of the top bar's status chip, by the worst line's level.
  defp status_dot(:error), do: "bg-[#c0392b]"
  defp status_dot(:warn), do: "bg-[#c8931f]"
  defp status_dot(_ok), do: "bg-[#1f9d6b]"

  defp status_word(:error), do: gettext("Needs a look")
  defp status_word(:warn), do: gettext("Heads up")
  defp status_word(_ok), do: gettext("All good")

  defp label(text), do: Gettext.gettext(MishkaCmsCore.Gettext, text)

  defp group?(%Group{}), do: true
  defp group?(_entry), do: false

  defp entry_items(%Group{items: items}), do: items
  defp entry_items(item), do: [item]

  # Every entry with entries under it is a level of the narrow menu, with the entry its back row
  # returns to: `nil` for the top level.
  defp levels(%{children: []}, _up), do: []
  defp levels(item, up), do: [{item, up} | Enum.flat_map(item.children, &levels(&1, item))]

  # The narrow menu opens at the level that lists the open page: its parent's, or the top one.
  defp open_level([_top, _next | _rest] = trail, levels) do
    parent = Enum.at(trail, -2)
    if Enum.any?(levels, fn {item, _up} -> item.key == parent end), do: parent
  end

  defp open_level(_trail, _levels), do: nil

  # `page` for the entry of the open page, `true` (the quieter mark) for the entries above it.
  defp mark(%{key: key}, trail) do
    cond do
      List.last(trail) == key -> "page"
      key in trail -> "true"
      true -> nil
    end
  end

  # The row drawn in the open page's colours: the entry of the page, and the top row holding it, as
  # the design highlights the parent while one of its children is open.
  defp lit?("page", _level), do: true
  defp lit?("true", 0), do: true
  defp lit?(_mark, _level), do: false

  defp fold(id) do
    JS.toggle_class("hidden", to: "#" <> id)
    |> JS.toggle_attribute({"aria-expanded", "true", "false"})
  end

  # The entry's own link folds its branch as the arrow does, then opens its page: where the page is
  # the open one, a second click closes the branch again.
  defp fold_parent(panel) do
    JS.toggle_class("hidden", to: "#" <> panel)
    |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "[aria-controls='#{panel}']")
  end

  defp swap(from, to) do
    JS.add_class("hidden", to: "#" <> from)
    |> JS.remove_class("hidden", to: "#" <> to)
  end

  defp dom_id(prefix, key), do: prefix <> "-" <> String.replace(key, ~r/[^A-Za-z0-9_-]/, "-")

  defp user_email(%{email: email}) when not is_nil(email), do: to_string(email)
  defp user_email(_), do: gettext("Admin")

  defp avatar_initial(user) do
    user |> user_email() |> String.first() |> String.upcase()
  end

  # Compact relative time in the reader's language ("now", "5m ago", "3d ago"), then the day ("Jul 10").
  defp notif_time(%DateTime{} = dt) do
    if DateTime.diff(DateTime.utc_now(), dt, :second) < 604_800,
      do: Localized.ago(dt, format: :narrow),
      else: Localized.date(dt, :MMMd)
  end

  defp notif_time(%NaiveDateTime{} = dt), do: notif_time(DateTime.from_naive!(dt, "Etc/UTC"))
  defp notif_time(_), do: ""

  # A file is a plain `<a download>`: the browser saves it and the page keeps its live socket, and
  # the click only marks it read. Any other link is opened by the server (`notify_open`).
  defp notif_open_tag(notification) do
    if MishkaCmsCore.Notify.download?(notification), do: "a", else: "button"
  end

  defp notif_open_attrs(notification) do
    if MishkaCmsCore.Notify.download?(notification),
      do: [href: notification.link, download: true, "phx-click": "notify_read"],
      else: [
        type: "button",
        "phx-click": "notify_open",
        "phx-value-link": notif_link(notification)
      ]
  end

  # A notification opens its own link, on the tab of its severity when that is the activity log or
  # the inbox (`TopbarNeeds.tab_link/2`); one with no link opens the inbox on its severity's tab.
  defp notif_link(notification),
    do:
      TopbarNeeds.tab_link(notification.link || @inbox, Map.get(notification, :severity) || :info)

  # "View all" opens the inbox on what is still unread, and on everything once all is read.
  defp inbox_link(unread) when unread > 0, do: @inbox <> "?notifs_filter_read=false"
  defp inbox_link(_unread), do: @inbox

  # Tinted icon-chip per notification severity, in the redesign palette (matches the KPI/widget tones).
  defp notif_chip_class(:success), do: "bg-[#e6f6ee] text-[#1f9d6b]"
  defp notif_chip_class(:warn), do: "bg-[#fbf1df] text-[#cf8a24]"
  defp notif_chip_class(:error), do: "bg-[#fbe9e7] text-[#d5544b]"
  defp notif_chip_class(_info), do: "bg-[#eeedfb] text-[#5b57d6]"
end
