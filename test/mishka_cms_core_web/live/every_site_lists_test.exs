# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.EverySiteListsTest do
  @moduledoc """
  The admin lists of records that hold every site's for a master on All sites: each row says whose it
  is and a Site filter narrows the list. A master with a site picked and a site's admin are shown no
  site, and another site's id from an admin, in the address or in an event, finds nothing of it.
  """
  use MishkaCmsCore.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  import MishkaCmsCore.Test.Factory,
    only: [create_component!: 1, create_media!: 1, create_media_category!: 1, create_site!: 1]

  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Activity.ActivityEntry
  alias MishkaCmsCore.Mail.Delivery
  alias MishkaCmsCore.Notify

  @inbox "/admin/dashboard/notifications"
  @media "/admin/dashboard/runtime/medias"
  @activity "/admin/dashboard/runtime/activity"
  @email "/admin/dashboard/settings?tab=email"
  @timeline ".mishka-gervaz-activity-timeline"
  @await 5_000

  setup :serve_localhost!

  setup %{site: site} do
    other = create_site!(name: "second-site", host: "second.test", active: true)
    cache_site(other)
    master = create_admin("lists-master@example.com")
    admin = create_admin("lists-admin@example.com", site.id)

    %{
      conn: log_in(build_conn_for_host(), master),
      admin_conn: log_in(build_conn_for_host(), admin),
      master: master,
      admin: admin,
      other: other
    }
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settle(view)
  end

  defp settle(view) do
    _handled = :sys.get_state(view.pid)
    render_async(view, @await)
    render_async(view, @await)
    view
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
    |> Enum.sort()
  end

  defp set_filter(view, table, value) do
    view
    |> with_target(table)
    |> render_change("set_filter", %{"name" => "site_id", "value" => value})

    settle(view)
  end

  describe "notifications" do
    setup ctx do
      for {site, title} <- [{ctx.site, "Here"}, {ctx.other, "There"}, {nil, "Nowhere"}],
          do: tell(ctx.master, site, title)

      :ok
    end

    defp tell(user, site, title) do
      {:ok, %{delivered: 1}} =
        Notify.deliver(%{type: "test:x", title: title}, user: user.id, site_id: site && site.id)
    end

    defp sites_named(view), do: texts(view, "[data-role=notification-site]")

    test "say their site on All sites, and a site's filter keeps its own", ctx do
      view = open(ctx.conn, @inbox)
      assert sites_named(view) == ["localhost", "second-site"]

      view = open(ctx.conn, @inbox <> "?notifs_filter_site_id=" <> ctx.other.id)
      assert sites_named(view) == ["second-site"]
      assert has_element?(view, "[data-role=nrow]", "There")
      refute has_element?(view, "[data-role=nrow]", "Here")
    end

    test "say no site to a master with one picked", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      view = open(ctx.conn, @inbox)
      assert has_element?(view, "[data-role=nrow]", "Here")
      assert sites_named(view) == []
    end

    test "of another site never reach a site's admin", ctx do
      tell(ctx.admin, ctx.site, "For the admin")

      for query <- ["", "?notifs_filter_site_id=" <> ctx.other.id] do
        view = open(ctx.admin_conn, @inbox <> query)
        assert has_element?(view, "[data-role=nrow]", "For the admin")
        refute has_element?(view, "[data-role=nrow]", "There")
        assert sites_named(view) == []
      end
    end
  end

  describe "the media library" do
    setup ctx do
      folder = create_media_category!(site_id: ctx.other.id, name: "Photos")

      %{
        here: create_media!(site_id: ctx.site.id, name: "here-file"),
        there:
          create_media!(
            site_id: ctx.other.id,
            name: "there-file",
            media_category_id: folder.id
          )
      }
    end

    defp card(media), do: "#media-table_media-#{media.id}"

    test "names a file's site on its card and in its row on All sites", ctx do
      view = open(ctx.conn, @media)
      assert has_element?(view, card(ctx.here), "localhost")
      assert has_element?(view, card(ctx.there), "second-site · photos")

      view
      |> element("button[phx-click='switch_template'][phx-value-template='table']")
      |> render_click()

      settle(view)
      assert has_element?(view, card(ctx.here), "localhost")
      assert has_element?(view, card(ctx.there), "second-site")
    end

    test "names no site to a site's admin, who never has another's", ctx do
      for query <- ["", "?media_filter_site_id=" <> ctx.other.id] do
        view = open(ctx.admin_conn, @media <> query)
        refute has_element?(view, card(ctx.there))
        refute has_element?(view, card(ctx.here), "localhost")
      end

      assert ctx.admin_conn |> open(@media) |> has_element?(card(ctx.here))
    end
  end

  describe "the activity" do
    setup ctx do
      create_component!(site_id: ctx.site.id, name: "near-component", active: true)
      create_component!(site_id: ctx.other.id, name: "far-component", active: true)
      :ok
    end

    defp log(view),
      do: view |> texts(@timeline) |> Enum.join() |> String.replace(~r/\s+/, " ")

    test "is narrowed to one site on All sites, its total with it", ctx do
      view = open(ctx.conn, @activity)
      assert log(view) =~ "near-component"
      assert log(view) =~ "far-component"
      assert render(view) =~ ~s(placeholder="Search sites...")

      view = open(ctx.conn, @activity <> "?activity_filter_site_id=" <> ctx.other.id)
      assert log(view) =~ "far-component"
      refute log(view) =~ "near-component"
    end

    test "of another site is not there for a site's admin, by address, event or count", ctx do
      view = open(ctx.admin_conn, @activity <> "?activity_filter_site_id=" <> ctx.other.id)
      refute log(view) =~ "far-component"

      view = open(ctx.admin_conn, @activity)
      assert log(view) =~ "near-component"
      refute render(view) =~ ~s(placeholder="Search sites...")
      set_filter(view, @timeline, ctx.other.id)
      refute log(view) =~ "far-component"
    end

    test "answers a site's admin nothing for another site, and a master that site's", ctx do
      filters = %{site_id: ctx.other.id}

      assert read(ctx.admin, filters) == []
      assert total(ctx.admin, filters) == 0

      assert [_one | _more] = entries = read(ctx.master, filters)
      assert Enum.uniq(Enum.map(entries, &to_string(&1.site_id))) == [ctx.other.id]
      assert total(ctx.master, filters) == length(entries)
      assert total(ctx.master, filters) < total(ctx.master, %{})

      assert read(ctx.admin, %{site_id: ctx.site.id}) == read(ctx.admin, %{})
    end

    defp read(actor, filters) do
      ActivityEntry
      |> Ash.Query.for_read(:read, %{gervaz_filters: filters})
      |> Ash.read!(actor: actor, page: [offset: 0, limit: 100])
      |> Map.fetch!(:results)
    end

    defp total(actor, filters),
      do: ActivityEntry.total(%{current_user: actor, filter_values: filters})
  end

  describe "the email history" do
    setup ctx do
      for {site, name} <- [{ctx.site, :here}, {ctx.other, :there}, {nil, :masters}],
          into: %{},
          do: {name, delivery!(site, "#{name}@example.com")}
    end

    defp delivery!(site, recipient) do
      Delivery
      |> Ash.Changeset.for_create(
        :record,
        %{site_id: site && site.id, purpose: "test", recipient: recipient, status: :sent},
        tenant: site && site.id,
        authorize?: false
      )
      |> Ash.create!(authorize?: false)
    end

    defp sent(ctx, view) do
      for name <- [:here, :masters, :there],
          has_element?(view, ~s(#mail-deliveries [id$="-#{ctx[name].id}"])),
          do: name
    end

    test "is narrowed to a site, or to the masters' own", ctx do
      view = open(ctx.conn, @email)
      assert sent(ctx, view) == [:here, :masters, :there]

      assert sent(ctx, set_filter(view, "#mail-deliveries", ctx.other.id)) == [:there]
      assert sent(ctx, set_filter(view, "#mail-deliveries", "__nil__")) == [:masters]
      assert sent(ctx, set_filter(view, "#mail-deliveries", "")) == [:here, :masters, :there]
    end

    test "of another site is not there for a site's admin, who has no such filter", ctx do
      view = open(ctx.admin_conn, @email)
      assert sent(ctx, view) == [:here]
      assert :there not in sent(ctx, set_filter(view, "#mail-deliveries", ctx.other.id))
      assert :masters not in sent(ctx, set_filter(view, "#mail-deliveries", "__nil__"))
    end
  end
end
