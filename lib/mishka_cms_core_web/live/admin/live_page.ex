# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.LivePage do
  @moduledoc """
  What an extension's admin LiveView needs to stay live with its site's changes: follow the site's
  topics, hand a changed row to the gervaz table that lists it, and read the rest of the page again
  once for a burst of changes.

      def mount(_params, _session, socket) do
        {:ok, LivePage.follow(socket, &MyExtension.Orders.topics/1)}
      end

      def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
        tables = %{MyExtension.Order => "orders-table"}
        {:noreply, LivePage.heard_row(socket, message, tables, &load_counts/1)}
      end

  The page mounts `on_mount MishkaCmsCore.Accounts.AdminSite` first, so `current_user` and
  `:all_sites` say which sites it shows.

    * `follow/3` subscribes the page, once it is connected, to the topics of the site it shows (the
      user's `site_id`, a master's picked site included), or of every active site for a master on
      All sites. `topics` is the extension's own function of a site id, so the core names no
      extension's topic.
    * `heard_row/4` takes a broadcast the page heard. A row a gervaz table with `realtime` follows is
      handed to it by gervaz (`MishkaGervaz.Table.Realtime.forward/1`); a row of a resource named in
      `tables` is handed to that table (`send_update/2` with `pubsub_notification:`), so it slides
      in, is placed again or leaves without the table reading again. Either way, and for any other
      broadcast, the page's `refresh` runs through `soon/2`, for its counts and tiles.
    * `soon/2` runs `refresh` once for the changes that come together: the first change sends the
      page a message of its own, behind every message already waiting, and each change heard before
      it is read joins it. A sale that is ten broadcasts arriving together is one read of the
      counts. `refresh` is the page's own named function (`&load_counts/1`), so it is held once.
      `follow/3` with `every:` also keeps the reads apart: the first change is read at once, and what
      changes within that many milliseconds after a read waits for the end of them and is one read.
      So a page of costly counts reads them at most once in that time, however busy the site is.

  ## Pause live

  A person reading a list that moves under them can hold it: `hold/1` keeps every broadcast
  `heard_row/4` is handed from then on, counts it, and changes nothing on the page; `release/1`
  applies the held ones once, as if they had just arrived, and the page reads its counts once,
  without waiting for `every:`. A read that was waiting for it when the page was held waits too.
  `follow/3` puts the hook that answers the page's own buttons, `live_hold` and `live_release`
  (`live_toggle/1` and `live_band/1` draw them), so a page writes no handler. `held/1` is the
  number of changes waiting, nil while live.

      <LivePage.live_toggle held={@live_held} />
      <LivePage.live_band held={@live_held} />

  ## Countdown and copy

  `countdown/1` draws an end time the server sends once; the core's `Countdown` hook ticks it in the
  browser. `copy/2` is the `Phoenix.LiveView.JS` of a Copy button: the browser copies the text
  (the `mishka:copy` listener of the core's admin script) and the page shows "Copied." through
  gervaz's toast, when the page attached `MishkaGervaz.Toast`.

  ## Telemetry

    * `[:mishka_cms, :live_page, :row_handed]` when a row is handed to a table named in `tables`,
      with the measurement `:count` (`1`) and the metadata `:page` (the LiveView module), `:table`
      (its id) and `:resource`.
    * `[:mishka_cms, :live_page, :released]` when a held page is released, with the measurement
      `:changes` (the broadcasts it applied) and the metadata `:page`.
    * `[:mishka_cms, :live_page, :settled]` when the held reads ran, with the measurements
      `:changes` (how many changes they were held for), `:reads` (how many functions ran) and
      `:wait` (the milliseconds `every:` put them off, 0 when they ran at once), and the metadata
      `:page`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, put_private: 3, send_update: 2]

  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaGervaz.Table.Realtime
  alias Phoenix.LiveView.JS

  @held :mishka_cms_live_page
  @hold :mishka_cms_live_hold
  @every :mishka_cms_live_every
  @released [:mishka_cms, :live_page, :released]
  @handed [:mishka_cms, :live_page, :row_handed]
  @settled [:mishka_cms, :live_page, :settled]

  @typedoc "A function of the page's socket that reads part of the page again."
  @type refresh :: (Phoenix.LiveView.Socket.t() -> Phoenix.LiveView.Socket.t())

  @doc "The telemetry event of a row handed to a table, see the moduledoc."
  @spec row_handed_event() :: [atom()]
  def row_handed_event, do: @handed

  @doc "The telemetry event of a held page released, see the moduledoc."
  @spec released_event() :: [atom()]
  def released_event, do: @released

  @doc "The telemetry event of the held reads having run, see the moduledoc."
  @spec settled_event() :: [atom()]
  def settled_event, do: @settled

  @doc """
  Subscribes the page, once connected, to `topics.(site_id)` of the site it shows, or of every
  active site for a master on All sites (`:all_sites`). Nothing for a page with neither, nor before
  the page is connected. `opts`:

    * `pubsub:` - the PubSub server (`MishkaCmsCore.PubSub`)
    * `every:` - the least time between two reads of `soon/2`, in milliseconds (`0`)
  """
  @spec follow(Phoenix.LiveView.Socket.t(), (String.t() -> [String.t()]), keyword()) ::
          Phoenix.LiveView.Socket.t()
  def follow(socket, topics, opts \\ []) when is_function(topics, 1) do
    pubsub = Keyword.get(opts, :pubsub, MishkaCmsCore.PubSub)

    socket
    |> followed_sites(connected?(socket))
    |> Enum.flat_map(topics)
    |> Enum.uniq()
    |> Enum.each(&Phoenix.PubSub.subscribe(pubsub, &1))

    socket
    |> put_private(@every, {Keyword.get(opts, :every, 0), nil})
    |> assign(:live_held, nil)
    |> attach_hook(@hold, :handle_event, &hold_event/3)
  end

  defp hold_event("live_hold", _params, socket), do: {:halt, hold(socket)}
  defp hold_event("live_release", _params, socket), do: {:halt, release(socket)}

  defp hold_event("mishka_copied", _params, socket) do
    MishkaGervaz.Toast.send_toast(:ok, gettext("Copied."))
    {:halt, socket}
  end

  defp hold_event(_event, _params, socket), do: {:cont, socket}

  @doc "Holds the page: every broadcast `heard_row/4` is handed waits, counted, until `release/1`."
  @spec hold(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def hold(%{private: %{@hold => {_tables, _refresh, _messages}}} = socket), do: socket

  def hold(socket) do
    socket
    |> put_private(@hold, {%{}, nil, []})
    |> assign(:live_held, 0)
  end

  @doc """
  Applies every broadcast held since `hold/1`, in the order heard, to the tables and the page's
  refresh, once, and follows live again.
  """
  @spec release(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def release(%{private: %{@hold => {tables, refresh, messages}}} = socket) do
    live =
      socket
      |> put_private(@hold, nil)
      |> assign(:live_held, nil)
      |> without_waiting()

    applied =
      messages
      |> Enum.reverse()
      |> Enum.reduce(live, &heard_row(&2, &1, tables, refresh))

    :telemetry.execute(@released, %{changes: length(messages)}, %{page: socket.view})
    applied
  end

  def release(socket), do: socket

  @doc "How many changes wait while the page is held, or nil while it follows live."
  @spec held(Phoenix.LiveView.Socket.t()) :: non_neg_integer() | nil
  def held(%{private: %{@hold => {_tables, _refresh, messages}}}), do: length(messages)
  def held(_socket), do: nil

  defp followed_sites(_socket, false), do: []

  defp followed_sites(%{assigns: %{current_user: %{site_id: site_id}}}, true)
       when is_binary(site_id),
       do: [site_id]

  defp followed_sites(%{assigns: %{all_sites: true}}, true),
    do: Enum.map(SiteState.get_active_sites(), & &1.id)

  defp followed_sites(_socket, true), do: []

  @doc """
  Takes the broadcast `message` the page heard: a row gervaz's `realtime` tables follow goes to
  them, a row of a resource in `tables` (`%{resource => table_id}`) goes to that table as its
  `pubsub_notification`, and the page's `refresh` runs once for the burst (`soon/2`) whatever it was.
  """
  @spec heard_row(Phoenix.LiveView.Socket.t(), term(), %{module() => String.t()}, refresh()) ::
          Phoenix.LiveView.Socket.t()
  def heard_row(
        %{private: %{@hold => {_tables, _refresh, messages}}} = socket,
        message,
        tables,
        refresh
      ) do
    socket
    |> put_private(@hold, {tables, refresh, [message | messages]})
    |> assign(:live_held, length(messages) + 1)
  end

  def heard_row(
        socket,
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{} = notification} =
          message,
        tables,
        refresh
      ) do
    case Realtime.forward(message) do
      [] -> hand(socket, notification, Map.get(tables, notification.resource))
      _followed -> :ok
    end

    soon(socket, refresh)
  end

  def heard_row(socket, _message, _tables, refresh), do: soon(socket, refresh)

  defp hand(_socket, _notification, nil), do: :ok

  defp hand(socket, %{resource: resource} = notification, table_id) do
    send_update(MishkaGervaz.Table.Web.Live, id: table_id, pubsub_notification: notification)

    :telemetry.execute(@handed, %{count: 1}, %{
      page: socket.view,
      table: table_id,
      resource: resource
    })
  end

  @doc """
  Runs `refresh` once for the changes that come together (see the moduledoc). Returns the socket
  with the read held; the read runs when the page reads its own message.
  """
  @spec soon(Phoenix.LiveView.Socket.t(), refresh()) :: Phoenix.LiveView.Socket.t()
  def soon(%{private: %{@held => %{reads: reads, changes: changes} = held}} = socket, refresh)
      when is_function(refresh, 1) do
    joined = %{held | reads: Enum.uniq([refresh | reads]), changes: changes + 1}
    put_private(socket, @held, joined)
  end

  def soon(socket, refresh) when is_function(refresh, 1) do
    wait = wait(socket)
    held = %{reads: [refresh], changes: 1, wait: wait, timer: read_after(wait)}

    socket
    |> hear_settled()
    |> put_private(@held, held)
  end

  defp wait(%{private: %{@every => {every, read_at}}}) when is_integer(read_at),
    do: max(read_at + every - now(), 0)

  defp wait(_never_read), do: 0

  defp now, do: System.monotonic_time(:millisecond)

  defp read_after(0) do
    send(self(), @held)
    nil
  end

  defp read_after(wait), do: Process.send_after(self(), @held, wait)

  defp without_waiting(%{private: %{@every => {every, _read_at}}} = socket),
    do: socket |> put_private(@every, {every, nil}) |> read_now()

  defp without_waiting(socket), do: read_now(socket)

  defp read_now(%{private: %{@held => %{timer: timer} = held}} = socket) do
    if timer, do: Process.cancel_timer(timer)
    put_private(socket, @held, %{held | timer: read_after(0)})
  end

  defp read_now(socket), do: socket

  defp hear_settled(%{private: %{@held => :quiet}} = socket), do: socket
  defp hear_settled(socket), do: attach_hook(socket, @held, :handle_info, &settled/2)

  defp settled(@held, %{private: %{@hold => {_tables, _refresh, _messages}}} = socket),
    do: {:halt, socket}

  defp settled(@held, %{private: %{@held => %{reads: reads} = held}} = socket) do
    read =
      reads
      |> Enum.reverse()
      |> Enum.reduce(put_private(socket, @held, :quiet), & &1.(&2))

    :telemetry.execute(
      @settled,
      %{changes: held.changes, reads: length(reads), wait: held.wait},
      %{page: socket.view}
    )

    {:halt, just_read(read)}
  end

  defp settled(@held, socket), do: {:halt, socket}
  defp settled(_message, socket), do: {:cont, socket}

  defp just_read(%{private: %{@every => {every, _read_at}}} = socket),
    do: put_private(socket, @every, {every, now()})

  defp just_read(socket), do: socket

  @doc """
  The Live button: "Live updates" with a moving dot while the page follows, "Updates paused" while it is held. The words name
  the updates, so on a page of one record nobody reads that the record is live.
  `held` is the page's `@live_held`.
  """
  attr(:held, :any, default: nil)
  attr(:testid, :string, default: "live-toggle")

  @spec live_toggle(map()) :: Phoenix.LiveView.Rendered.t()
  def live_toggle(assigns) do
    ~H"""
    <button
      type="button"
      phx-click={if @held, do: "live_release", else: "live_hold"}
      aria-pressed={to_string(is_nil(@held))}
      data-testid={@testid}
      class="inline-flex h-9 items-center gap-2 rounded-[10px] border border-[#ecebe6] bg-white px-3 text-[12px] font-bold text-[#3a382f] hover:bg-[#f7f6f3]"
    >
      <span class={[
        "size-2 rounded-full",
        is_nil(@held) && "animate-pulse bg-[#2f8a5b]",
        @held && "bg-[#a5691a]"
      ]} />
      {if @held, do: gettext("Updates paused"), else: gettext("Live updates")}
    </button>
    """
  end

  @doc "The band a held page shows: how many changes wait, and Resume."
  attr(:held, :any, default: nil)
  attr(:testid, :string, default: "live-band")

  @spec live_band(map()) :: Phoenix.LiveView.Rendered.t()
  def live_band(assigns) do
    ~H"""
    <div
      :if={@held}
      role="status"
      data-testid={@testid}
      class="flex flex-wrap items-center justify-between gap-3 rounded-[13px] border border-[#f1e3c4] bg-[#fdf7ea] px-4 py-2.5 text-[12.5px] font-semibold text-[#7a5410]"
    >
      <span>
        {gettext("Live updates are paused.")}
        {gettext(
          ".input {$count :number}\n.match $count\none {{{$count} change waits.}}\n* {{{$count} changes wait.}}",
          count: @held
        )}
      </span>
      <button
        type="button"
        phx-click="live_release"
        data-testid={@testid <> "-resume"}
        class="h-8 rounded-[9px] bg-[#17161a] px-3 text-[12px] font-bold text-white"
      >
        {gettext("Resume")}
      </button>
    </div>
    """
  end

  @doc """
  An end time ticking down in the browser (the core's `Countdown` hook): `at` is sent once, and
  the server never writes over the text. `done` is what it says once the end has passed.

  `warn` is a number of seconds: while less than that is left the `<time>` carries
  `data-warning`, so its `data-warning:` classes turn on live as it ticks, with no message from
  the server.

      <LivePage.countdown id="card-ends" at={card.until} warn={3600}
        class="text-[#5c5a54] data-warning:text-[#cf8a24]" />

  It says the time in English ("2d 3h", "2h 14m", "3m 05s", "45s") unless the page gives its own
  words: `days`, `hours`, `minutes` and `seconds` are templates with `%{d}`, `%{h}`, `%{m}` and
  `%{s}` where the numbers go, and `%{hh}`, `%{mm}`, `%{ss}` for two digits. The biggest unit with
  words that fits the time left is used, else the smallest one with words, and it counts all the
  time above it: given no `days`, two days read "50 h 3 min". `text` is the sentence the time sits
  in, `%{time}` where it goes, so only the time changes and the page's word order stays; `done`
  is said alone. The server draws the same words first, so a page with no JavaScript says them
  too.

      <LivePage.countdown id="card-ends" at={card.until}
        seconds={Localized.plain("default", gettext_noop("{$n} s"), n: "%{s}")}
        minutes={Localized.plain("default", gettext_noop("{$n} min"), n: "%{m}")}
        hours={Localized.plain("default", gettext_noop("{$h} h {$m} min"), h: "%{h}", m: "%{m}")}
        text={Localized.plain("default", gettext_noop("Ends in {$time}"), time: "%{time}")} />

  The inner block, when given, is the first words in place of the server's own, for a time no
  template can say (a plural such as "3 days"); `within` (seconds) then keeps them until less than
  that is left, after which the hook ticks in the templates' words.
  """
  attr(:id, :string, required: true)
  attr(:at, DateTime, required: true)
  attr(:done, :string, default: nil)
  attr(:warn, :integer, default: nil, doc: "seconds left under which it carries `data-warning`")
  attr(:days, :string, default: nil, doc: "the words of days, `%{d}` and smaller units in it")
  attr(:hours, :string, default: nil, doc: "the words of hours, `%{h}` and smaller units in it")
  attr(:minutes, :string, default: nil, doc: "the words of minutes, `%{m}` and `%{s}`/`%{ss}`")
  attr(:seconds, :string, default: nil, doc: "the words of seconds, `%{s}` in it")

  attr(:text, :string,
    default: nil,
    doc: "the sentence the time sits in, `%{time}` where it goes"
  )

  attr(:within, :integer,
    default: nil,
    doc: "seconds left over which the first words stay as they are"
  )

  attr(:class, :any, default: nil)
  attr(:rest, :global)
  slot(:inner_block, doc: "the first words, in place of the server's own")

  @spec countdown(map()) :: Phoenix.LiveView.Rendered.t()
  def countdown(assigns) do
    ~H"""
    <time
      id={@id}
      datetime={@at |> DateTime.truncate(:millisecond) |> DateTime.to_iso8601()}
      data-done={@done}
      data-warn={@warn}
      data-warning={warning?(@at, @warn)}
      data-days={@days}
      data-hours={@hours}
      data-minutes={@minutes}
      data-seconds={@seconds}
      data-text={@text}
      data-within={@within}
      phx-hook="Countdown"
      phx-update="ignore"
      class={@class}
      {@rest}
    >{if @inner_block == [], do: first_words(assigns), else: render_slot(@inner_block)}</time>
    """
  end

  @countdown_words [
    days: "%{d}d %{h}h",
    hours: "%{h}h %{m}m",
    minutes: "%{m}m %{ss}s",
    seconds: "%{s}s"
  ]
  @countdown_units [
    days: {86_400, "d"},
    hours: {3600, "h"},
    minutes: {60, "m"},
    seconds: {1, "s"}
  ]

  defp warning?(_at, nil), do: false
  defp warning?(at, warn), do: DateTime.diff(at, DateTime.utc_now()) < warn

  defp first_words(%{at: at, done: done} = assigns) do
    case DateTime.diff(at, DateTime.utc_now()) do
      left when left <= 0 and is_binary(done) -> done
      left -> left |> max(0) |> time_words(countdown_words(assigns)) |> in_text(assigns.text)
    end
  end

  defp countdown_words(assigns) do
    words = Keyword.new(@countdown_words, fn {unit, _english} -> {unit, assigns[unit]} end)

    case Enum.any?(words, fn {_unit, template} -> template end) do
      true -> words
      false -> @countdown_words
    end
  end

  defp time_words(left, words) do
    given = Enum.filter(@countdown_units, fn {unit, _size} -> words[unit] end)

    {unit, {size, key}} =
      Enum.find(given, List.last(given), fn {_unit, {size, _key}} -> left >= size end)

    values =
      %{"d" => div(left, 86_400), "h" => div(rem(left, 86_400), 3600)}
      |> Map.merge(%{"m" => div(rem(left, 3600), 60), "s" => rem(left, 60)})
      |> Map.put(key, div(left, size))

    two_digits = Map.new(~w(h m s), &{&1 <> &1, String.pad_leading("#{values[&1]}", 2, "0")})

    values
    |> Map.merge(two_digits)
    |> Enum.reduce(words[unit], fn {name, value}, text ->
      String.replace(text, "%{#{name}}", to_string(value))
    end)
  end

  defp in_text(time, nil), do: time
  defp in_text(time, text), do: String.replace(text, "%{time}", time, global: false)

  @doc """
  The `Phoenix.LiveView.JS` of a Copy button: the browser copies `text` and the page says
  "Copied." in a toast (see the moduledoc).
  """
  @spec copy(JS.t(), String.t()) :: JS.t()
  def copy(js \\ %JS{}, text) when is_binary(text) do
    js
    |> JS.dispatch("mishka:copy", detail: %{text: text})
    |> JS.push("mishka_copied")
  end
end
