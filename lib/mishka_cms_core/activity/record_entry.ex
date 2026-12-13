# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.RecordEntry do
  @moduledoc """
  One record's story: the activity log narrowed to one record, or to the emails sent to one
  address, as a short gervaz table any page of a record mounts. It is the log's own read
  (`MishkaCmsCore.Activity.ActivityEntry.read/4`, one `UNION ALL` query a page), narrowed by
  `MishkaCmsCore.Activity.Query`'s scope, never a query of its own.

  Mount it with the record in the path params; each param narrows the read:

      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="order-history-table"
        resource={MishkaCmsCore.Activity.RecordEntry}
        current_user={@current_user}
        url_state={%{path_params: %{about_id: order.id, about_resource: "Elixir.MyShop.Order", site_id: order.site_id}}}
      />

    * `about_id` — the record's uuid: its versions, its events, the emails about it and the rows a
      union source files about it (`UnionSource` "One record's story");
    * `about_resource` — the record's module, a hint that keeps the read to that resource's tables;
    * `recipient` — an address: the emails sent to it (with `kind: "email"`, those alone);
    * `kind` — `"content"`, `"job"` or `"email"`;
    * `site_id` — the record's site: a master reads that site, a site's admin only its own.

  It lists ten lines a page; a mount sets its own page size with `page_size` in its `url_state`
  (`url_state={%{path_params: %{...}, page_size: 14}}`), gervaz's own per-mount size, up to the
  read's `max_page_size` of 50.

  A read with neither `about_id` nor `recipient` shows nothing: the table is one record's, never the
  whole log. Who sees a line is the log's rule: a viewer's sites (`Helpers.reach/1`) and areas
  (`Helpers.resources_for/1`), so an email about an order shows to whoever may see orders. It lists
  ten lines a page, newest first, with Show older (`MishkaCmsCoreWeb.Templates.RecordActivity`), and
  each line opens the drawer of the Activity page
  (`MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer`). The page that mounts it reads it again
  when it hears the record change: `send_update(MishkaGervaz.Table.Web.Live, id: id, gervaz_refresh: true)`.
  """

  use MishkaCmsCore.Activity.EntryResource

  alias MishkaCmsCore.Activity.ActivityEntry
  alias MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer

  @scope_keys [:about_id, :about_resource, :recipient, :kind, :site_id]

  mishka_gervaz do
    table do
      identity do
        name :record_activity
        route "/admin/dashboard/runtime/activity"
        stream_name :record_activity
      end

      source do
        actions do
          read :read
          get :read
        end
      end

      columns do
        column_order [:message]

        column :message do
          static true
          label fn -> dgettext("mishka_gervaz", "What happened") end
        end
      end

      row_actions do
        action :open do
          type :drawer
          open &ActivityDrawer.body/1

          drawer ActivityDrawer.head()
        end
      end

      pagination do
        type :load_more
        page_size 10

        ui do
          show_total false
          load_more_at :footer
          load_more_label dgettext_noop("mishka_gervaz", "Show older")
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nothing happened yet."),
                  icon: "hero-clock"

      error_state message: dgettext_noop("mishka_gervaz", "The history could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Retry")

      presentation do
        template MishkaCmsCoreWeb.Templates.RecordActivity
        ui_adapter MishkaCmsCoreWeb.UIAdapters.Admin
        features [:paginate]
        template_options switcher: false
      end
    end
  end

  actions do
    default_accept []

    read :read do
      primary? true
      description "The history of one record the reader may see, newest first."
      manual fn query, _data_layer_query, context -> manual_read(query, context) end

      pagination offset?: true, default_limit: 10, max_page_size: 50, required?: false
    end
  end

  # Whose lines a viewer sees is decided in the read, as the Activity page's are; any signed-in
  # viewer may ask, and one who reaches no site or area gets nothing.
  policies do
    policy always() do
      authorize_if actor_present()
    end
  end

  attributes do
    attribute :about_id, :uuid, public?: true, description: "The record the story is of"

    attribute :about_resource, :string,
      public?: true,
      description: "The record's module, as `\"Elixir.MyShop.Order\"`"

    attribute :recipient, :string, public?: true, description: "The address its emails went to"
  end

  @doc false
  def manual_read(query, context) do
    case scope(query.filter) do
      %{about_id: _} = scope -> ActivityEntry.read(query, context, scope, __MODULE__)
      %{recipient: _} = scope -> ActivityEntry.read(query, context, scope, __MODULE__)
      _no_record -> by_id(query, context)
    end
  end

  # The drawer's read names only the line's id, which the log's read finds on its own.
  defp by_id(query, context) do
    case Ash.Filter.fetch_simple_equality_predicate(query.filter, :id) do
      {:ok, _id} -> ActivityEntry.read(query, context, %{}, __MODULE__)
      _none -> {:ok, []}
    end
  end

  # The path params gervaz turned into the query's filter (`attribute == value`), as the log's opts.
  defp scope(filter) do
    for key <- @scope_keys,
        {:ok, value} <- [Ash.Filter.fetch_simple_equality_predicate(filter, key)],
        value not in [nil, ""],
        into: %{},
        do: {key, to_string(value)}
  end
end
