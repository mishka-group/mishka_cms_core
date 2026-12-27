# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Layouts.TopbarNeeds do
  @moduledoc """
  What needs a person, listed in the top bar's bell under "What needs you", on the `"topbar:needs"`
  mishka_installer event. An extension adds its own items there, as it adds a top bar item on
  `"topbar:items"` (`MishkaCmsCore.Layouts.TopbarItems`): open disputes, refund requests, events
  not handled.

  The core adds the background jobs that failed itself, for whoever may open the activity log,
  under whoever runs them (`MishkaCmsCore.Activity.Sources.Oban.failed_by_owner/2`): the core's,
  the host's and the libraries' under "CMS", and each extension's under its own group, labelled as
  it registered on `installer:extension:install` and with its OTP app as the `group_id`
  (`"mishka_automation"`). Registering there is all an extension does to have its failed jobs
  listed apart; an extension that lists more items in the same group gives them that `group_id`.
  Each owner has up to two items, counted in one query for every owner: the jobs given up on
  (`"jobs-<owner>"`, `:error`) and the ones waiting for another try (`"jobs-<owner>-retrying"`,
  `:warn`), each opening the activity log on that owner's jobs and the matching tab.

  A row opens the tab its tone names (`tab_link/2`): an item that links to the activity log or to
  the notifications inbox without a severity opens its errors when its tone is `:error`, its
  warnings when `:warn`, never every row. The bell's notification rows follow the same rule.

  The bell's badge counts the items' `count`s, plus the viewer's unread notifications
  (`MishkaCmsCore.Notify.LiveHooks`).

  An item is a map:

    * `id`: a string, unique and stable: part of the DOM id of its row, `topbar-need-<id>`;
    * `title`: what needs the person, already translated: "A dispute needs your answer";
    * `count`: how many, an integer; an item of 0 is not listed;
    * `detail`: optional, the line under the title: "MS-4795 · 5 days left";
    * `tone`: optional, `:info` (the default), `:warn`, `:error` or `:success`: the colour of its dot;
    * `link`: optional, a path of this app the row opens (`"/admin/dashboard/shop/refunds"`); an
      address of another site, or one starting `//`, is refused and the row opens nothing;
    * `permission`: optional, one name or a list where holding ANY is enough, checked as a dashboard
      widget's is (`MishkaCmsCore.Settings.permitted?/2`); without one, every signed-in admin sees it;
    * `priority`: optional, an integer, 50 by default: low comes first, `id` breaks a tie;
    * `group`: optional, already translated, the header the item is listed under: "Shop".
      Without one the item is listed under the core's own group, "CMS", with the core's failed jobs;
    * `group_id`: optional, a stable string naming the group: part of the DOM id of its list,
      `topbar-needs-<group_id>`, and the key the bell remembers its fold by, so it stays the same in
      every language. Without one the `group` label is the id.

  The bell lists the items under one header per group, with what the group's counts add up to, and
  the header folds its list with `Phoenix.LiveView.JS`. A group starts open; the `RememberFolds`
  hook keeps what the person folded, as the sidebar keeps its folded groups. The groups come in the
  order of their first item, and with one group the header is still drawn, so the person sees whose
  items they are.

  An item with no `id`, no `title`, a count that is not an integer, or an `id` already taken is
  dropped.

  ## What a plugin is handed

      %{
        needs: [item],           # the core's failed-job items are already there for a viewer who may see them
        current_user: user,      # with :permissions loaded; a master has the picked site's site_id, none on All sites
        current_site: site,      # the site the request resolved to, or nil
        current_path: "/admin/dashboard/...",
        view: module()
      }

  It answers `{:reply, %{data | needs: needs ++ mine}}`, counting for the viewer's own site (a
  master reads every site):

      defmodule MyShop.Needs do
        use MishkaInstaller.Event.Hook, event: "topbar:needs"
        use Gettext, backend: MyShop.Gettext

        @impl true
        def call(%{needs: needs, current_user: user} = data) do
          item = %{
            id: "shop-refunds",
            title: gettext("A buyer asks for a refund"),
            count: MyShop.Refunds.open_count(user),
            tone: :warn,
            link: "/admin/dashboard/shop/refunds",
            permission: "admin:dashboard:shop",
            group: gettext("Shop"),
            group_id: "shop"
          }

          {:reply, %{data | needs: needs ++ [item]}}
        end
      end

  ## When it is called

  `MishkaCmsCore.Layouts.Nav` asks once when an admin page opens, again when the page's path
  changes, and again when an extension calls `changed/1`; a render of the bell calls no plugin. A
  plugin that raises is logged by mishka_installer and the event answers what it was seeded with, so
  the bell keeps the core's items and the page still opens.

  Call `changed/1` from wherever the numbers move (an order is refunded, an event fails), with the
  site they belong to: the open pages of that site's admins and of the masters ask again, the
  changes of one moment once. `changed(nil)` reaches every open page.

  ## Telemetry

    * `[:mishka_cms, :topbar_needs, :refreshed]`: emitted from the page's process each time a
      `changed/1` makes it ask again. Measurements: `%{total: integer}`, what the badge adds. Metadata:
      `%{view: module}`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Activity.Sources.Oban, as: ObanActivity
  alias MishkaCmsCore.Runtime.Redirects
  alias MishkaCmsCore.Settings

  @type tone :: :info | :warn | :error | :success

  @type item :: %{
          required(:id) => String.t(),
          required(:title) => String.t(),
          required(:count) => pos_integer(),
          required(:detail) => String.t() | nil,
          required(:tone) => tone(),
          required(:link) => String.t() | nil,
          required(:priority) => integer(),
          required(:group) => String.t(),
          required(:group_id) => String.t(),
          optional(:permission) => String.t() | [String.t()]
        }

  @type group :: %{
          id: String.t(),
          label: String.t(),
          count: pos_integer(),
          needs: [item()]
        }

  @type context :: %{
          current_user: map() | nil,
          current_site: map() | nil,
          current_path: String.t() | nil,
          view: module() | nil
        }

  @event "topbar:needs"
  @topic "topbar:needs"
  @tones [:info, :warn, :error, :success]
  @priority 50
  @jobs_permission "admin:dashboard:runtime:activity"
  @core_group "cms"
  @activity "/admin/dashboard/runtime/activity"
  @tabs %{
    @activity => {"activity", %{error: "error", warn: "warn", info: "info", success: "info"}},
    "/admin/dashboard/notifications" =>
      {"notifs", %{error: "error", warn: "warn", info: "info", success: "success"}}
  }

  @doc "The mishka_installer event extensions add their items to the bell on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The `MishkaCmsCore.PubSub` topic `changed/1` speaks on and open admin pages listen to."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc """
  The items to list for `context`, low priority first, each one the context's `current_user` may see
  and with a count above 0, every optional field filled in. The core's items come first in the
  payload, so a plugin that raises leaves them listed.
  """
  @spec collect(context()) :: [item()]
  def collect(%{current_user: user} = context) do
    case MishkaInstaller.Event.Hook.call(@event, Map.put(context, :needs, core_items(user))) do
      %{needs: needs} when is_list(needs) ->
        needs
        |> Enum.flat_map(&item/1)
        |> Enum.filter(&Settings.permitted?(&1, user))
        |> Enum.uniq_by(& &1.id)
        |> Enum.sort_by(&{&1.priority, &1.id})

      _nothing ->
        []
    end
  end

  @doc "What the items add to the bell's badge."
  @spec total([item()]) :: non_neg_integer()
  def total(needs), do: Enum.sum_by(needs, & &1.count)

  @doc """
  The items of `collect/1` under their groups, in the order of each group's first item, each group
  with its `id`, `label`, the `count` its items add up to and its `needs`.
  """
  @spec groups([item()]) :: [group()]
  def groups(needs) do
    by_group = Enum.group_by(needs, & &1.group_id)

    for id <- needs |> Enum.map(& &1.group_id) |> Enum.uniq(),
        [first | _rest] = items = Map.fetch!(by_group, id),
        do: %{id: id, label: first.group, count: total(items), needs: items}
  end

  @doc """
  Tells the open admin pages that the numbers of `site_id` moved, so they ask the plugins again:
  the pages of that site's admins and of every master. `nil` reaches every open page.
  """
  @spec changed(String.t() | nil) :: :ok | {:error, term()}
  def changed(site_id \\ nil),
    do: Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, @topic, {:topbar_needs_changed, site_id})

  @doc """
  Whether a `changed/1` of `site_id` concerns `user`'s pages: always for a master and for a change
  of every site, otherwise only for the user's own site.
  """
  @spec concerns?(map() | nil, String.t() | nil) :: boolean()
  def concerns?(_user, nil), do: true
  def concerns?(%{site_id: nil}, _site_id), do: true
  def concerns?(%{site_id: site_id}, site_id), do: true
  def concerns?(_user, _site_id), do: false

  defp core_items(user) do
    case Settings.permitted?(%{permission: @jobs_permission}, user) do
      true ->
        owners = ObanActivity.owners()
        failed = ObanActivity.failed_by_owner(user, owners)

        for %{id: owner} = whose <- owners,
            Map.has_key?(failed, owner),
            item <- job_items(whose, Map.fetch!(failed, owner)),
            do: item

      false ->
        []
    end
  end

  defp job_items(whose, %{discarded: failed, retryable: retrying}) do
    for {count, tone, suffix} <- [{failed, :error, ""}, {retrying, :warn, "-retrying"}],
        count > 0,
        do: job_item(whose, count, tone, suffix)
  end

  defp job_item(%{id: owner} = whose, count, tone, suffix) do
    query = [activity_filter_kind: "job", activity_filter_owner: owner]

    %{
      id: "jobs-" <> owner <> suffix,
      title: job_title(tone, count),
      detail: gettext("Open the activity log to see why"),
      count: count,
      tone: tone,
      link: @activity <> "?" <> URI.encode_query(query),
      permission: @jobs_permission,
      priority: 90,
      group: group_label(whose),
      group_id: owner
    }
  end

  defp job_title(:error, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} job failed}}\n* {{{$count} jobs failed}}",
        count: count
      )

  defp job_title(:warn, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} job waits for another try}}\n* {{{$count} jobs wait for another try}}",
        count: count
      )

  defp group_label(%{app: nil}), do: nil
  defp group_label(%{label: label}), do: label

  @doc """
  `link` opening the tab of the activity log or of the notifications inbox that matches `tone`, so
  an error opens the errors and a warning the warnings, never every row: the log's and the inbox's
  severity filter set (`activity_filter_severity`, `notifs_filter_severity`) when the link names
  none. A success opens the inbox's successes and the log's information, which has no success. A
  link to any other page, or one that already names a severity, is answered as it is.
  """
  @spec tab_link(String.t() | nil, tone() | atom() | nil) :: String.t() | nil
  def tab_link("/" <> _rest = link, tone) do
    uri = URI.parse(link)

    with {prefix, tabs} <- Map.get(@tabs, uri.path),
         tab when is_binary(tab) <- Map.get(tabs, tone),
         query = URI.decode_query(uri.query || ""),
         key = prefix <> "_filter_severity",
         false <- Map.has_key?(query, key) do
      URI.to_string(%{uri | query: URI.encode_query(Map.put(query, key, tab))})
    else
      _as_it_is -> link
    end
  end

  def tab_link(link, _tone), do: link

  defp item(%{id: id, title: title, count: count} = item)
       when is_binary(id) and id != "" and is_binary(title) and title != "" and
              is_integer(count) and count > 0 do
    [
      Map.merge(item, %{
        detail: text(item[:detail]),
        tone: tone(item[:tone]),
        link: item[:link] |> local_path() |> tab_link(tone(item[:tone])),
        priority: priority(item[:priority]),
        group: text(item[:group]) || gettext("CMS"),
        group_id: text(item[:group_id]) || text(item[:group]) || @core_group
      })
    ]
  end

  defp item(_other), do: []

  defp text(detail) when is_binary(detail) and detail != "", do: detail
  defp text(_none), do: nil

  defp tone(tone) when tone in @tones, do: tone
  defp tone(_other), do: :info

  defp priority(priority) when is_integer(priority), do: priority
  defp priority(_none), do: @priority

  @doc """
  `path` when it is a path of this app a row may open, else `nil`: never another site's address, a
  scheme-relative `//host`, nor one that decodes to either (`MishkaCmsCore.Runtime.Redirects.safe_target?/1`).
  The top bar's search rows (`MishkaCmsCore.Layouts.TopbarSearch`) are held to it too.
  """
  @spec local_path(term()) :: String.t() | nil
  def local_path("/" <> _rest = path) do
    if Redirects.safe_target?(path), do: path
  end

  def local_path(_other), do: nil
end
