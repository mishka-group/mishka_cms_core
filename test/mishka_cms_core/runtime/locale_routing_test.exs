# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.LocaleRoutingTest do
  @moduledoc """
  The language an admin first reads the dashboard in, and the languages a master and a site admin
  may choose from. The master's list is a global setting, so the module is not async.
  """
  use MishkaCmsCore.DataCase, async: false

  import Plug.Conn
  import Plug.Test

  alias MishkaCmsCore.Runtime.{Languages, LocaleRouting}
  alias MishkaCmsCore.Settings

  @moduletag :global_state

  setup do
    site = create_site!()
    forget_settings(~w(site.languages), [site.id])
    forget_settings(~w(site.allowed_languages), [nil])
    {:ok, _} = Settings.put("site.languages", ["en", "ar"], site_id: site.id)
    {:ok, _} = Settings.put("site.allowed_languages", ["en", "ar", "fr", "he"])

    %{site: site, tenant: create_user_with_permissions!([], site_id: site.id), master: master!()}
  end

  defp master!, do: create_user_with_permissions!([])

  defp admin_conn(site, user, session \\ %{}, header \\ nil) do
    conn =
      :get
      |> conn("/admin/dashboard")
      |> assign(:current_site, %{id: site.id, name: site.name})
      |> assign(:current_user, user)
      |> init_test_session(session)

    if header, do: put_req_header(conn, "accept-language", header), else: conn
  end

  describe "admin_session/1" do
    test "a first visit reads the browser's language among the admin's choices", %{
      site: site,
      tenant: tenant
    } do
      assert LocaleRouting.admin_session(admin_conn(site, tenant, %{}, "ar,en;q=0.5")) ==
               %{"admin_language" => "ar"}

      assert LocaleRouting.admin_session(admin_conn(site, tenant, %{}, "de")) ==
               %{"admin_language" => "en"}

      assert LocaleRouting.admin_session(admin_conn(site, tenant)) == %{"admin_language" => "en"}
    end

    test "a chosen language wins over the browser's", %{site: site, tenant: tenant} do
      conn = admin_conn(site, tenant, %{"admin_language" => "en"}, "ar")

      assert LocaleRouting.admin_session(conn) == %{"admin_language" => "en"}
    end

    test "a chosen language the site no longer offers falls back to the site's first", %{
      site: site,
      tenant: tenant,
      master: master
    } do
      {:ok, _} = Settings.put("site.languages", ["fr", "en"], site_id: site.id)

      assert LocaleRouting.admin_session(admin_conn(site, tenant, %{"admin_language" => "ar"})) ==
               %{"admin_language" => "fr"}

      assert LocaleRouting.admin_session(admin_conn(site, master, %{"admin_language" => "ar"})) ==
               %{"admin_language" => "ar"}

      assert LocaleRouting.admin_session(admin_conn(site, master, %{"admin_language" => "ja"})) ==
               %{"admin_language" => "fr"}
    end

    test "a master's browser may pick any language the master allows; a site admin's may not", %{
      site: site,
      tenant: tenant,
      master: master
    } do
      assert LocaleRouting.admin_session(admin_conn(site, master, %{}, "he")) ==
               %{"admin_language" => "he"}

      assert LocaleRouting.admin_session(admin_conn(site, tenant, %{}, "he")) ==
               %{"admin_language" => "en"}
    end
  end

  test "admin_choices/2 lists the site's and English, and for a master every allowed one", %{
    site: site
  } do
    assert Languages.admin_choices(site.id) == ["en", "ar"]
    assert Languages.admin_choices(site.id, master: true) == ["en", "ar", "fr", "he"]
  end

  test "the language lists come from the settings cache, not a query", %{site: site} do
    conn = admin_conn(site, nil, %{}, "ar")
    _warm = LocaleRouting.locales(conn)

    queries =
      count_queries(fn ->
        for _ <- 1..5, do: {LocaleRouting.locales(conn), LocaleRouting.url_mode(conn)}
      end)

    assert queries == 0
  end

  defp count_queries(fun) do
    ref = make_ref()
    parent = self()
    handler = "locale-routing-#{inspect(ref)}"

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms_core, :repo, :query],
        fn _event, _m, _meta, _c ->
          send(parent, {:query, ref})
        end,
        nil
      )

    fun.()
    :telemetry.detach(handler)
    count(ref, 0)
  end

  defp count(ref, n) do
    receive do
      {:query, ^ref} -> count(ref, n + 1)
    after
      0 -> n
    end
  end
end
