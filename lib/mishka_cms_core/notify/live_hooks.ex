# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Notify.LiveHooks do
  @moduledoc """
  `on_mount` hook that makes the topbar bell live for the current user — with zero per-page wiring.

  It never blocks the page: mount assigns an empty bell (`notification_count: 0`, `notification_recent:
  []`) and reads it in a task of its own once connected (`MishkaGervaz.Messages.start_read/3`, two
  queries: the unread count and the dropdown's rows, unread first), so the page's own reads and
  renders never wait behind it. It subscribes to the user's own `notification:<user_id>:*` PubSub
  topics and attaches three hooks: a `:handle_info` hook that reads the bell again on any of those
  broadcasts, a `:handle_async` hook that draws what it read, and a `:handle_event` hook so the
  dropdown's actions — open a notification, mark one read, mark all read — work on every admin page.

  A burst of notifications (a producer that tells many at once) costs the page at most two reads of
  the bell, not two per notification: a broadcast that arrives while the bell is being read only
  asks for one more read once that one answers.

  What it counts and lists is `MishkaCmsCore.Notify.shown/2`, the same as the page opens and on each
  broadcast: this hook runs before `MishkaCmsCore.Accounts.AdminSite` hands the page a master as the
  picked site's admin, so it asks for the pick and not for the page user's `site_id`.

  The badge counts **unread** notifications (`read_at IS NULL`); reading (per row, all, or by opening)
  decrements it live.

  The hook halts the account's broadcasts, and hands each one on to the page's gervaz tables over
  `MishkaCmsCore.Notify.Notification`: a row's change as its Ash notification through
  `MishkaGervaz.Table.Realtime.forward/1`, which hands it by resource to the tables that follow
  `Notification` (the account's topics are none a table subscribes to, so a forward by topic would
  reach none) and places that row alone, and "mark all read"
  (`MishkaCmsCore.Notify.mark_all_read/1`, one broadcast for all its rows) as one reload of their
  first page. A page names no table for it.

  Attached right after `MishkaCmsCore.Layouts.Nav` in
  `MishkaCmsCore.ExtensionLiveView`, so it overrides Nav's placeholder count. Subscribes on
  `MishkaCmsCore.PubSub`, matching the resource's `Ash.Notifier.PubSub` topics.
  """

  import Phoenix.LiveView,
    only: [
      connected?: 1,
      attach_hook: 4,
      navigation_type: 2,
      push_navigate: 2,
      redirect: 2,
      send_update: 2
    ]

  import Phoenix.Component, only: [assign: 2]

  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification
  alias MishkaGervaz.Table.Realtime

  @recent_limit 6

  def on_mount(:default, _params, _session, socket) do
    socket = assign(socket, notification_count: 0, notification_recent: [])

    socket =
      if connected?(socket) && socket.assigns[:current_user] do
        user = socket.assigns.current_user
        Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "notification:#{user.id}:created")
        Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "notification:#{user.id}:updated")
        refresh(socket)
      else
        socket
      end

    {:cont,
     socket
     |> attach_hook(:notify_bell, :handle_info, &handle_message/2)
     |> attach_hook(:notify_bell_read, :handle_async, &handle_read/3)
     |> attach_hook(:notify_bell_actions, :handle_event, &handle_action/3)}
  end

  defp handle_read(:notify_bell, result, socket) do
    case MishkaGervaz.Messages.read_answered(socket, :notify_bell) do
      {:fresh, new_socket} -> {:halt, bell(new_socket, result)}
      {:stale, new_socket} -> {:halt, new_socket}
    end
  end

  defp handle_read(_name, _result, socket), do: {:cont, socket}

  defp bell(socket, {:ok, {count, recent}}),
    do: assign(socket, notification_count: count, notification_recent: recent)

  defp bell(socket, _failed), do: socket

  # The bell owns the user's notification topics; halt so a page without a matching handle_info
  # clause never sees them.
  defp handle_message(%Phoenix.Socket.Broadcast{topic: "notification:" <> _} = broadcast, socket),
    do: {:halt, socket |> refresh() |> forward(broadcast)}

  defp handle_message(_msg, socket), do: {:cont, socket}

  defp forward(socket, %{payload: %Ash.Notifier.Notification{} = notification}) do
    Realtime.forward(notification)
    socket
  end

  defp forward(socket, %{event: "mark_all_read"}) do
    for {id, %{resources: resources}} <- Realtime.tables(), Notification in resources do
      send_update(MishkaGervaz.Table.Web.Live, id: id, gervaz_refresh: true)
    end

    socket
  end

  defp forward(socket, _broadcast), do: socket

  # Bell-dropdown actions, available on every admin page. Opening a notification reads it then
  # navigates to its link; the per-row check reads it in place (no redirect); "mark all read" clears
  # every unread row, and its broadcast counts the bell again. Non-bell events fall through untouched.
  defp handle_action("notify_open", %{"id" => id} = params, socket) do
    read_one(socket.assigns[:current_user], id)
    {:halt, socket |> refresh() |> open_link(params["link"])}
  end

  defp handle_action("notify_read", %{"id" => id}, socket) do
    read_one(socket.assigns[:current_user], id)
    {:halt, refresh(socket)}
  end

  defp handle_action("notify_read_all", _params, socket) do
    :ok = Notify.mark_all_read(socket.assigns[:current_user])
    {:halt, socket}
  end

  defp handle_action(_event, _params, socket), do: {:cont, socket}

  # A NOTIFICATION LINKS WHEREVER ITS PRODUCER POINTED IT, and the bell is on every admin page.
  # LiveView navigates live only inside the page's own live_session: the visual editor, for one,
  # is in a session of its own, and a live navigation into it from the bell was refused by the
  # server and retried by the browser as a page load, logging "unauthorized live_redirect" on the
  # way. The router answers which kind of link it is, so a page outside the session gets a plain
  # redirect and one inside keeps the live navigation. A link that is not a path of this app goes
  # nowhere: it arrives from the browser, and `link` is documented as an internal path.
  defp open_link(socket, "/" <> _path = link) do
    cond do
      String.starts_with?(link, "//") or String.contains?(link, "\\") -> socket
      navigation_type(socket, link) == :href -> redirect(socket, to: link)
      true -> push_navigate(socket, to: link)
    end
  end

  defp open_link(socket, _link), do: socket

  defp refresh(socket) do
    case socket.assigns[:current_user] do
      nil ->
        socket

      user ->
        MishkaGervaz.Messages.start_read(socket, :notify_bell, fn ->
          {unread_count(user), recent(user)}
        end)
    end
  end

  # Read only if still unread, so re-clicking never rewrites an existing read timestamp.
  defp read_one(nil, _id), do: :ok

  defp read_one(user, id) do
    case Ash.get(Notification, id, actor: user) do
      {:ok, %{read_at: nil} = record} ->
        record
        |> Ash.Changeset.for_update(:mark_read, %{}, actor: user, tenant: record.site_id)
        |> Ash.update!()

      _ ->
        :ok
    end
  end

  @doc "How many unread notifications the current user is shown (0 when signed out)."
  def unread_count(nil), do: 0

  def unread_count(user) do
    Notification
    |> Notify.shown(user)
    |> Ash.Query.for_read(:unread_count)
    |> Ash.count!(actor: user)
  end

  @doc """
  The notifications the current user is shown in the bell dropdown (empty when signed out), in one
  read.
  Unread rows take priority — the newest unread first, then recent already-read rows only fill the
  remaining slots.
  """
  def recent(nil), do: []

  def recent(user) do
    Notification
    |> Notify.shown(user)
    |> Ash.Query.sort(read?: :asc)
    |> Ash.Query.for_read(:feed)
    |> Ash.read!(actor: user, page: [limit: @recent_limit])
    |> Map.get(:results)
  end
end
