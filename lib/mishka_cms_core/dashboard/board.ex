# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Dashboard.Board do
  @moduledoc """
  A board of widgets a person arranges for themselves: cards dragged into order, set to a width,
  hidden, and put back from a library. The admin dashboard is one, and an extension's admin page can
  mount another with widgets and layouts of its own.

      defmodule MyExtensionWeb.Live.Admin.Overview.Index do
        use MishkaCmsCore.ExtensionLiveView

        alias MishkaCmsCore.Dashboard.Board

        @impl true
        def mount(_params, _session, socket) do
          new_socket =
            Board.attach(socket,
              event: "my_extension:overview:cards",
              layout: "my_extension.overview"
            )

          {:ok, new_socket}
        end

        @impl true
        def render(assigns) do
          ~H\"""
          <Board.controls board={@board} />
          <Board.library board={@board} />
          <Board.grid board={@board} current_user={@current_user} />
          \"""
        end
      end

  `attach/2` assigns `@board` and answers the board's own events, its widgets' loads and their
  PubSub messages, so the page writes no callback for them. A page draws one board. The cards are
  `MishkaCmsCore.Dashboard.Widget`s, registered on the board's `event` exactly as the dashboard's are
  on `"dashboard:widgets"`: `call/1` adds a descriptor to `widgets`.

  ## What is the page's and what is the person's

  Each person's order, widths and hidden cards are kept under the board's `layout`, one row per
  person, so arranging one board never moves another. A widget's own settings (`config`) are kept by
  the widget's id, whichever board draws it, so an extension gives its widgets ids of their own.

  ## What the page leaves to the board

  The events in `events/0` never reach the page's own `handle_event/3`, so a page with a board gives
  its own events other names. An event sent to a component is not affected. The PubSub messages the
  widgets asked for go on to the page's `handle_info/2` after the board has read them, so a page
  whose widgets name a `pubsub` has a `handle_info/2` that takes them.

  ## Lenses

  A page with many cards names views of them, "lenses", and a card says which it belongs to
  (`lenses: ["money"]` in its descriptor):

      Board.attach(socket,
        event: "my_extension:overview:cards",
        layout: "my_extension.overview",
        lenses: [{"orders", gettext("Orders")}, {"money", gettext("Money")}]
      )

      <Board.lenses board={@board} />

  "Everything" comes first and is the page's own address, so a card that names no lens is always
  found there. Another lens is `?lens=money` beside the address's other params, so it can be
  bookmarked and sent, and a name the board does not have is "Everything". A lens never changes the
  person's layout, and while they arrange the board every card on it is drawn. Only what a lens shows
  is loaded. A board with lenses is a page of the router, and a page that patches its own address
  keeps `lens` in it (`@board.lens`).

  ## Cards that are always there

  The ids in `:always` are on everybody's board, under every lens: the person moves and widens such
  a card and cannot hide it. A layout that hid it before, or a card registered with
  `default_hidden`, makes no difference. Its `permission` still does.

  ## What the page tells its widgets

  A page that shows one thing at a time (a store, a period) hands it over as `context`. A widget that
  exports `load/3` is given it, as `load(user, config, context)`, and `put_context/2` loads every
  widget again when it changes. The context is the page's word, not the visitor's: a widget still
  reads as `user`, and a page puts there only what it has checked that user may see.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.CoreComponents, only: [icon: 1]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1]

  alias MishkaCmsCore.Dashboard.Widget
  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Settings
  alias MishkaGervaz.Helpers
  alias Phoenix.LiveView.Socket

  @hook :mishka_cms_board
  @events ~w(toggle_customize reorder add_at set_span save_widget_config hide add reset)

  @doc "The events a board answers for its page."
  @spec events() :: [String.t()]
  def events, do: @events

  @doc """
  Mounts the dashboard's own board on `socket`, from a LiveView's `mount/3`, with `@current_user`
  assigned.
  """
  @spec attach(Socket.t()) :: Socket.t()
  def attach(%Socket{} = socket),
    do: attached(socket, Widget.event(), "dashboard", lenses: [], always: [])

  @doc """
  Mounts a board of its own on `socket`, from a LiveView's `mount/3`, with `@current_user` assigned.

    * `:event` (required) — the installer event its widgets register on.
    * `:layout` (required) — what each person's layout of it is kept under. Fixed for good: another
      name starts everybody from the first order again.
    * `:context` — what its widgets' `load/3` is handed (`put_context/2`).
    * `:lenses` — `[{name, label}]`, the views the person chooses from in `lenses/1`.
    * `:always` — the ids of the cards nobody can hide.
  """
  @spec attach(Socket.t(), keyword()) :: Socket.t()
  def attach(%Socket{} = socket, opts) do
    opts = Keyword.validate!(opts, [:event, :layout, :context, lenses: [], always: []])
    attached(socket, Keyword.fetch!(opts, :event), Keyword.fetch!(opts, :layout), opts)
  end

  @doc "Hands the board's widgets another `context` and loads each of them again with it."
  @spec put_context(Socket.t(), term()) :: Socket.t()
  def put_context(%Socket{} = socket, context) do
    socket
    |> put(context: context, data: %{})
    |> load_widgets()
  end

  defp attached(socket, event, name, opts) when is_binary(event) and is_binary(name) do
    user = socket.assigns.current_user
    always = opts[:always]

    board = %{
      event: event,
      name: name,
      context: opts[:context],
      lenses: opts[:lenses],
      lens: nil,
      address: nil,
      always: always,
      all: user |> Widget.collect(event) |> Enum.map(&kept(&1, always)),
      customize?: false,
      data: %{}
    }

    socket
    |> assign(:board, board)
    |> subscribe()
    |> place(Widget.layout(user, name))
    |> begin(opts[:lenses])
    |> attach_hook(@hook, :handle_event, &handle_event/3)
    |> attach_hook(@hook, :handle_async, &handle_async/3)
    |> attach_hook(@hook, :handle_info, &handle_info/2)
  end

  # Which cards to load is the address's to say on a board with lenses, and `mount/3` has not read it.
  defp begin(socket, []), do: load_widgets(socket)
  defp begin(socket, _lenses), do: attach_hook(socket, @hook, :handle_params, &handle_params/3)

  defp kept(widget, always) do
    if widget.id in always, do: %{widget | default_hidden: false}, else: widget
  end

  defp handle_params(params, uri, socket) do
    names = Enum.map(socket.assigns.board.lenses, &elem(&1, 0))
    lens = if params["lens"] in names, do: params["lens"]

    new_socket =
      socket
      |> put(lens: lens, address: URI.parse(uri))
      |> load_widgets()

    {:cont, new_socket}
  end

  defp handle_event("toggle_customize", _params, socket) do
    new_socket =
      socket
      |> put(customize?: not socket.assigns.board.customize?)
      |> load_widgets()

    {:halt, new_socket}
  end

  defp handle_event("reorder", %{"ids" => ids}, socket) when is_list(ids),
    do: {:halt, persist(socket, Widget.reorder(socket.assigns.board.layout, ids))}

  defp handle_event("add_at", %{"id" => id, "index" => index}, socket) when is_integer(index) do
    %{layout: layout, all: all} = socket.assigns.board
    {:halt, persist(socket, Widget.add_at(layout, all, id, index))}
  end

  defp handle_event("set_span", %{"id" => id, "span" => span}, socket) when span in ~w(2 4 6) do
    layout = Widget.set_span(socket.assigns.board.layout, id, String.to_integer(span))
    {:halt, persist(socket, layout)}
  end

  # ONE OF A WIDGET'S OWN SETTINGS, changed in its gear panel (`Widget.config_control/1`). The save is
  # checked whole against that widget's declaration, and only a widget this person sees on the board
  # can be configured. Each value lands in its own per-user Setting row, not in the layout, and only
  # that widget is loaded again.
  defp handle_event("save_widget_config", %{"id" => id} = params, socket) do
    case Enum.find(socket.assigns.board.widgets, &(&1.id == id)) do
      nil -> {:halt, socket}
      widget -> {:halt, save_config(socket, widget, gear_values(params))}
    end
  end

  defp handle_event("hide", %{"id" => id}, socket) do
    %{always: always, layout: layout} = socket.assigns.board

    if id in always,
      do: {:halt, socket},
      else: {:halt, persist(socket, Widget.hide(layout, id))}
  end

  defp handle_event("add", %{"id" => id}, socket),
    do: {:halt, persist(socket, Widget.add(socket.assigns.board.layout, id))}

  # BACK TO HOW IT SHIPS: the layout is emptied (order, hidden and added, widths) and every widget's
  # settings go back to their declared defaults, which outlive the layout as per-user Setting rows.
  defp handle_event("reset", _params, socket) do
    Enum.each(socket.assigns.board.all, &Widget.reset_config(socket.assigns.current_user, &1))

    {:halt, persist(socket, %{})}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp handle_async({:widget, id}, {:ok, data}, socket),
    do: {:halt, put_data(socket, id, {:ok, data})}

  defp handle_async({:widget, id}, {:exit, reason}, socket),
    do: {:halt, put_data(socket, id, {:error, reason})}

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  # A RESOURCE ONE OF THE WIDGETS PUBLISHES ON CHANGED (`Widget.topics/2`): the widgets fed by that
  # topic load again, and the message goes on to the page.
  defp handle_info(%Phoenix.Socket.Broadcast{topic: topic}, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket.assigns.board.widgets
      |> Enum.filter(&(asked?(socket, &1) and topic in Widget.topics(&1, user)))
      |> Enum.reduce(socket, &start_load(&2, &1))

    {:cont, new_socket}
  end

  defp handle_info(_message, socket), do: {:cont, socket}

  defp subscribe(socket) do
    if connected?(socket) do
      for widget <- socket.assigns.board.all,
          topic <- Widget.topics(widget, socket.assigns.current_user),
          uniq: true,
          do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    end

    socket
  end

  # The settings the gear posted, without the marker LiveView's client adds beside each field the
  # person has not touched, which is no setting of the widget and would refuse the whole save.
  defp gear_values(params) do
    params
    |> Map.drop(~w(id _target))
    |> Map.reject(fn {key, _raw} -> String.starts_with?(key, "_unused_") end)
  end

  defp save_config(socket, widget, values) do
    %{board: %{event: event, layout: layout}, current_user: user} = socket.assigns
    before = Widget.config(widget, user, layout)

    save_widget(event, user, widget, values)

    if Widget.config(widget, user, layout) == before,
      do: socket,
      else: start_load(socket, widget)
  end

  # The dashboard's gear saves through `MishkaCmsCore.Runtime.SiteSetting`'s widget action, the one an
  # agent runs, a master through its twin. That action knows the dashboard's widgets alone, so another
  # board's gear saves by the same check without it. A refused save writes nothing and the card stays
  # as it was.
  defp save_widget("dashboard:widgets", %{site_id: nil} = user, widget, values),
    do: Runtime.master_put_widget_settings(widget.id, values, actor: user)

  defp save_widget("dashboard:widgets", %{site_id: site_id} = user, widget, values),
    do: Runtime.put_widget_settings(widget.id, values, actor: user, tenant: site_id)

  defp save_widget(_event, user, widget, values), do: Widget.put_config(user, widget, values)

  defp persist(socket, layout) do
    Widget.save_layout(socket.assigns.current_user, layout, socket.assigns.board.name)

    socket
    |> place(layout)
    |> load_widgets()
  end

  defp place(socket, saved) do
    %{all: all, always: always} = socket.assigns.board
    layout = Widget.unhide(saved, always)

    put(socket,
      layout: layout,
      widgets: Widget.arrange(all, layout),
      available: Widget.available(all, layout)
    )
  end

  defp load_widgets(socket),
    do: Enum.reduce(shown(socket.assigns.board), socket, &load_widget(&2, &1))

  # Every card while the board is being arranged, since its order is of all of them.
  defp shown(%{customize?: true, widgets: widgets}), do: widgets
  defp shown(%{lens: nil, widgets: widgets}), do: widgets

  defp shown(%{lens: lens, widgets: widgets, always: always}),
    do: Enum.filter(widgets, &(&1.id in always or lens in List.wrap(&1.lenses)))

  # A card a lens has not shown yet has asked for nothing, and is loaded when it is shown.
  defp asked?(socket, widget), do: Map.has_key?(socket.assigns.board.data, widget.id)

  defp load_widget(socket, widget) do
    cond do
      asked?(socket, widget) -> socket
      !loadable?(widget, socket.assigns.board.context) -> put_data(socket, widget.id, {:ok, %{}})
      connected?(socket) -> socket |> put_data(widget.id, :loading) |> start_load(widget)
      true -> socket
    end
  end

  # A widget with settings exports `load/2` (user + its effective config); one without keeps `load/1`
  # and never learns this feature exists. `load/3` is asked only on a board with a context.
  defp start_load(socket, widget) do
    %{board: %{layout: layout, context: context}, current_user: user} = socket.assigns
    config = Widget.config(widget, user, layout)
    {module, _function} = widget.component

    load =
      cond do
        takes_context?(module, context) -> fn -> module.load(user, config, context) end
        Helpers.exports?(module, :load, 2) -> fn -> module.load(user, config) end
        true -> fn -> module.load(user) end
      end

    MishkaGervaz.Messages.start_async(socket, {:widget, widget.id}, load)
  end

  # A WIDGET MODULE IS NAMED BY THE REGISTRY AND CALLED BY NOTHING ELSE, so under interactive code
  # loading it is not in memory when this is asked — and a bare `function_exported?/3` then says a
  # widget that has a perfectly good `load/1` has neither, which reads as "this widget has no data
  # to fetch" rather than as "it has not been loaded yet".
  defp loadable?(widget, context) do
    module = elem(widget.component, 0)

    Helpers.exports?(module, :load, 2) or Helpers.exports?(module, :load, 1) or
      takes_context?(module, context)
  end

  defp takes_context?(_module, nil), do: false
  defp takes_context?(module, _context), do: Helpers.exports?(module, :load, 3)

  defp put_data(socket, id, value),
    do: put(socket, data: Map.put(socket.assigns.board.data, id, value))

  defp put(socket, changes),
    do: assign(socket, :board, Map.merge(socket.assigns.board, Map.new(changes)))

  @doc """
  The board's buttons, for the page's header: "Customize", and while the board is being arranged
  "Reset" and "Done".
  """
  attr :board, :map, required: true

  def controls(assigns) do
    ~H"""
    <div :if={@board.customize?} class="flex items-center gap-2.5">
      <button
        type="button"
        phx-click="reset"
        class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-4 text-[13px] font-semibold text-[#5c5a54] transition hover:bg-[#f7f6f3]"
      >
        {gettext("Reset")}
      </button>
      <button
        type="button"
        phx-click="toggle_customize"
        class="h-10 rounded-[11px] bg-[linear-gradient(140deg,#6d69e6,#4f4bcc)] px-5 text-[13px] font-semibold text-white shadow-[0_5px_14px_rgba(79,75,204,0.3)]"
      >
        {gettext("Done")}
      </button>
    </div>
    <button
      :if={!@board.customize?}
      type="button"
      phx-click="toggle_customize"
      class="flex h-10 items-center gap-2 rounded-[11px] border border-[#dcdbf5] bg-white px-[18px] text-[13px] font-semibold text-[#4f4bcc] transition hover:bg-[#eeedfb]"
    >
      <.icon name="hero-squares-2x2" class="size-[15px]" /> {gettext("Customize")}
    </button>
    """
  end

  @doc """
  The board's lenses as links, "Everything" first. Draws nothing on a board that names none.
  """
  attr :board, :map, required: true

  def lenses(assigns) do
    ~H"""
    <nav
      :if={@board.lenses != []}
      id="dash-lenses"
      aria-label={gettext("Show")}
      class="flex flex-wrap items-center gap-1.5"
    >
      <span aria-hidden="true" class="me-1 text-[12.5px] font-semibold text-[#a8a5a0]">
        {gettext("Show")}
      </span>
      <.link
        :for={{name, label} <- [{nil, gettext("Everything")} | @board.lenses]}
        patch={lens_path(@board.address, name)}
        aria-current={@board.lens == name && "true"}
        class={[
          "rounded-[10px] border px-3 py-1.5 text-[12.5px] font-semibold transition",
          (@board.lens == name && "border-[#dcdbf5] bg-[#eeedfb] text-[#4f4bcc]") ||
            "border-[#ecebe6] bg-white text-[#5c5a54] hover:bg-[#f7f6f3]"
        ]}
      >
        {Settings.text(label)}
      </.link>
    </nav>
    """
  end

  # The page's own address with its other params as they are.
  defp lens_path(%URI{path: path, query: query}, name) do
    others = for {key, value} <- URI.query_decoder(query || ""), key != "lens", do: {key, value}
    chosen = if name, do: [{"lens", name}], else: []

    case others ++ chosen do
      [] -> path || "/"
      params -> "#{path || "/"}?#{URI.encode_query(params)}"
    end
  end

  @doc "The widget library, drawn while the board is being arranged: every widget not on it."
  attr :board, :map, required: true

  def library(assigns) do
    ~H"""
    <div
      :if={@board.customize?}
      class="mb-5 rounded-[16px] border-[1.5px] border-dashed border-[#cfceee] bg-[#f4f3fd] px-5 py-[18px]"
    >
      <div class="mb-1 flex flex-wrap items-center gap-x-2.5 gap-y-1">
        <.icon name="hero-squares-plus" class="size-4 text-[#5b57d6]" />
        <span class="font-['Space_Grotesk'] text-sm font-bold text-[#17161a]">
          {gettext("Widget library")}
        </span>
        <span class="text-[12.5px] font-medium text-[#7c7a75]">
          {gettext("Drag a card to reorder, hide from its handle, or add hidden widgets back.")}
        </span>
      </div>
      <div
        id="dash-tray"
        phx-hook="DashboardTray"
        class="mt-3 flex min-h-9 flex-wrap items-center gap-2"
      >
        <div
          :for={w <- @board.available}
          id={"tray-#{w.id}"}
          data-id={w.id}
          phx-click="add"
          phx-value-id={w.id}
          title={Settings.text(w.description)}
          class="flex cursor-grab touch-none select-none items-center gap-1.5 rounded-[10px] border border-[#dcdbf5] bg-white px-[13px] py-2 text-[12.5px] font-semibold text-[#4f4bcc] transition hover:bg-[#eeedfb] active:cursor-grabbing"
        >
          <.icon name="hero-plus" class="size-3" />{Settings.text(w.title)}
        </div>
        <p :if={@board.available == []} class="text-[12.5px] font-semibold text-[#5b57d6]">
          {gettext("Every widget is on your board.")}
        </p>
      </div>
    </div>
    """
  end

  @doc """
  The six-column grid of the person's cards, or `empty` when they have none on it and are not
  arranging it.
  """
  attr :board, :map, required: true
  attr :current_user, :map, required: true
  attr :empty, :string, default: nil, doc: "\"No widgets on your dashboard.\" unless given"

  def grid(assigns) do
    assigns = assign(assigns, :shown, shown(assigns.board))

    ~H"""
    <div
      id="dash-grid"
      phx-hook="DashboardGrid"
      data-customize={to_string(@board.customize?)}
      class={[
        "grid grid-cols-6 items-start gap-4 max-[980px]:grid-cols-1!",
        @board.customize? && "min-h-28"
      ]}
    >
      <div
        :for={w <- @shown}
        id={"dash-#{w.id}"}
        data-id={w.id}
        data-always={w.id in @board.always}
        class={Widget.col_span_class(Widget.span(w, @board.layout))}
      >
        <Widget.card
          widget={w}
          state={Map.get(@board.data, w.id, :loading)}
          current_user={@current_user}
          customize?={@board.customize?}
          always?={w.id in @board.always}
          span={Widget.span(w, @board.layout)}
          config={Widget.config(w, @current_user, @board.layout)}
        />
      </div>
    </div>

    <p :if={@shown == [] and not @board.customize?} class="text-[#7c7a75]">
      {empty_text(@board, @empty)}
    </p>
    """
  end

  defp empty_text(%{lens: lens, widgets: [_card | _rest]}, _empty) when is_binary(lens),
    do: gettext("None of the cards on your board belong here.")

  defp empty_text(_board, empty), do: empty || gettext("No widgets on your dashboard.")
end
