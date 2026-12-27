# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Notify do
  @moduledoc """
  The notification center domain — one Ash resource, per-user real-time, pluggable through
  `mishka_installer` events, and the single public API extensions learn.

  Producers call `deliver/3` (or react to the existing `<app>:<resource>:after_<action>`
  firehose with a tiny hook plugin); the audience is resolved and rows are fanned out
  (inline for small audiences, an Oban job for large ones). Consumers are the topbar bell
  (`MishkaCmsCore.Notify.LiveHooks`), the `/admin/dashboard/notifications` page, and optional
  channels (email, …).

  Which notification types a site receives is admin-managed: each type is a per-site boolean Setting
  (`setting_key/1`), registered via the `settings:register` hook and checked once per delivery
  (default on). There is no bespoke type registry — the Settings page is the single control surface.

  See `MishkaCmsCore.Notify.Notification` (data), `MishkaCmsCore.Notify.Delivery` (who + how),
  and `MishkaCmsCore.Settings` (the per-type toggles).
  """

  use Ash.Domain, otp_app: :mishka_cms_core, validate_config_inclusion?: false
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaCmsCore.Accounts.AdminSite

  resources do
    resource MishkaCmsCore.Notify.Notification do
      define :get_notification, action: :read, get_by: :id
    end
  end

  @user_pref_description gettext_noop(
                           "Turns this off for you only — everyone else still gets theirs."
                         )

  @doc """
  `query` over the notifications `user` is shown, which the bell counts and lists, the inbox pages
  and `mark_all_read/1` reads:

    * a master with a site picked in the top bar (`MishkaCmsCore.Accounts.AdminSite.chosen/1`) has
      that site's and those of no site, on a page that follows the pick and on one that does not;
    * a master on All sites has every one of theirs;
    * a site user has their own site's.

  The actor's policy keeps each to their own rows. It runs no query.
  """
  @spec shown(Ash.Query.t() | module(), map() | nil) :: Ash.Query.t()
  def shown(query, user) do
    if AdminSite.master?(user),
      do: query |> Ash.Query.set_tenant(nil) |> of_pick(AdminSite.chosen(user), AdminSite.all()),
      else: Ash.Query.set_tenant(query, user && user.site_id)
  end

  defp of_pick(query, all, all), do: query

  defp of_pick(query, picked, _all),
    do: Ash.Query.filter(query, is_nil(site_id) or site_id == ^picked)

  @doc """
  Marks every unread notification `user` is shown (`shown/2`) read, in one `UPDATE`, then says so in
  one broadcast on the account's `notification:<user_id>:updated` topic, whatever the number of rows:
  the bell of every page the account has open counts again, and an open inbox loads its first page
  again (`MishkaCmsCore.Notify.LiveHooks`). No-op when signed out. Backs both the topbar bell's
  "Mark all read" and the inbox page's.
  """
  @spec mark_all_read(map() | nil) :: :ok
  def mark_all_read(nil), do: :ok

  def mark_all_read(user) do
    MishkaCmsCore.Notify.Notification
    |> shown(user)
    |> Ash.Query.for_read(:feed)
    |> Ash.Query.filter(is_nil(read_at))
    |> read_all(user)
    |> announce_all_read(user)
  end

  defp read_all(unread, user) do
    Ash.bulk_update(unread, :mark_read, %{},
      actor: user,
      tenant: unread.tenant,
      strategy: :atomic,
      return_errors?: true
    )
  end

  defp announce_all_read(%Ash.BulkResult{status: :error}, _user), do: :ok

  defp announce_all_read(_read, user) do
    topic = "notification:#{user.id}:updated"

    Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic, %Phoenix.Socket.Broadcast{
      topic: topic,
      event: "mark_all_read",
      payload: %{user_id: user.id}
    })

    :ok
  end

  @doc """
  Deliver a notification — the one call extensions learn. Producers use the plugin-friendly form
  (attrs first, audience as named opts):

      Notify.deliver(
        %{
          type: "blog:comment:created",
          title: "New comment awaiting moderation",
          link: "/admin/dashboard/blog/comments",
          source: "mishka_blog",
          metadata: %{"author" => comment.author_name}
        },
        tenant_permissions: "admin:dashboard:blog:comment",
        master_permissions: "admin:dashboard:blog:comment",
        site_id: comment.site_id,
        actor: comment.author
      )

  A producer that reminds people names what the notice is about with `replace_key:`, so a person has
  one unread row of it and not one more each time:

      Notify.deliver(%{type: "shop:order:waits", title: "3 orders wait for you"},
        users: [id],
        site_id: site_id,
        replace_key: "orders"
      )

  Small audiences are written inline; large / unbounded ones are streamed by an Oban job. See
  `MishkaCmsCore.Notify.Delivery` for both call forms, all audience opts, and `attrs`.
  """
  # Two explicit arities (not a defaulted one) so the arity-2 plugin form reaches
  # `Delivery.deliver/2` rather than being routed to `deliver/3` with a defaulted last arg.
  defdelegate deliver(attrs_or_audience, opts_or_attrs), to: MishkaCmsCore.Notify.Delivery
  defdelegate deliver(audience, attrs, opts), to: MishkaCmsCore.Notify.Delivery

  @doc """
  Gives the unread rows of a `replace_key` new words without telling anybody again: the row stays
  where it is in the bell, and who has read it hears nothing. `users:` narrows it to these
  recipients.

      Notify.restate(%{title: "2 orders wait for you"},
        type: "shop:order:waits",
        replace_key: "orders",
        site_id: site_id,
        users: [id]
      )
  """
  defdelegate restate(attrs, opts), to: MishkaCmsCore.Notify.Delivery

  @doc """
  Takes back the unread rows of a `replace_key` on one site, once the work they are about is done;
  open bells count again. Rows that were read stay. `users:` narrows it to these recipients.

      Notify.withdraw(type: "shop:order:waits", replace_key: "orders", site_id: site_id)
  """
  defdelegate withdraw(opts), to: MishkaCmsCore.Notify.Delivery

  @doc """
  Whether a notification's `link` is a file to download rather than a page to open: its
  `metadata` holds `"download" => true` (or `download: true` before it is stored).

  The bell and the inbox draw such a link as `<a href={link} download>`, so the browser saves the
  file and the page that was clicked keeps its live socket; the bell's click only marks it read.

      Notify.deliver(%{type: "x:export_ready", title: "Your export is ready",
                       link: "/admin/…/exports/1", metadata: %{"download" => true}}, user: id)
  """
  @spec download?(map()) :: boolean()
  def download?(%{link: "/" <> _path, metadata: %{"download" => true}}), do: true
  def download?(%{link: "/" <> _path, metadata: %{download: true}}), do: true
  def download?(_notification), do: false

  @doc """
  The Settings key that toggles a notification `type` on/off for a site (site-level, admin-managed).

  Extensions register a boolean Setting under this key via `settings:register` — it then appears as a
  normal toggle in the Settings page, and delivery checks it (default on). Colons become dots so the
  key is a clean settings/DOM id:

      Notify.setting_key("blog:post:published")  #=> "notify.blog.post.published"
  """
  def setting_key(type), do: "notify." <> String.replace(to_string(type), ":", ".")

  @doc """
  The per-USER preference key for a notification `type` (a `:user`-scoped Setting under
  Settings → Preferences). A recipient can turn their OWN copy of a type off without affecting the
  site toggle (`setting_key/1`) or anyone else; delivery honours it per recipient (default on).

      Notify.user_setting_key("blog:post:published")  #=> "notify.pref.blog.post.published"
  """
  def user_setting_key(type), do: "notify.pref." <> String.replace(to_string(type), ":", ".")

  @doc """
  The per-USER opt-out Setting definition for a notification `type` — a `:user`-scoped boolean
  (default on) under Settings → Preferences → Notifications. An extension registers this ALONGSIDE
  its own per-site toggle so a recipient can mute the type just for themselves. `description`
  defaults to the shared "only your own copy" wording every opt-out shares.

      Settings.define(...) # the site toggle (its own category)
      Notify.user_pref_definition("blog:post:published", "New posts published")
  """
  def user_pref_definition(type, label, description \\ @user_pref_description) do
    MishkaCmsCore.Settings.define(user_setting_key(type), :boolean,
      default: true,
      scope: :user,
      category: "preferences",
      group: gettext_noop("Notifications"),
      source: :plugin,
      label: label,
      description: description
    )
  end
end
