# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.PageLanguageOptionsTest do
  @moduledoc """
  The languages the page form's Language box offers: a site admin their own site's, in the site's
  order; a master who picked a site in the top bar that site's; a master on All sites every site's,
  or the site the form's Site field names. Read from the sites' settings, never from other sites'
  rows, and with no query.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.Page
  alias MishkaCmsCore.Runtime.Resources.Helpers.Languages, as: LanguageOptions
  alias MishkaCmsCore.Runtime.States.SiteState

  setup do
    site_a = create_site_in!(["fr", "en"])
    site_b = create_site_in!(["de", "en"])

    for site <- [site_a, site_b] do
      :ok = SiteState.save(Map.take(site, [:id, :name, :host, :priority, :active, :master]))
      on_exit(fn -> SiteState.delete(site.id) end)
    end

    # A page of site B, in "de": the rows the old query read from every site.
    create_page!(site_id: site_b.id, language: "de")

    %{
      site_a: site_a,
      site_b: site_b,
      master: create_user_with_permissions!(["*"]),
      admin_a: create_user_with_permissions!(["*"], site_id: site_a.id)
    }
  end

  defp field_offers(user, field_values \\ %{}) do
    state =
      "languages"
      |> MishkaGervaz.Form.Web.State.init(Page, user)
      |> MishkaGervaz.Form.Web.State.update(field_values: field_values)

    field = Enum.find(state.static.fields, &(&1.name == :language))
    Enum.map(field.options.(state), &elem(&1, 1))
  end

  test "a site admin's box offers their site's languages, in its order, never another site's",
       ctx do
    assert field_offers(ctx.admin_a) == ["fr", "en"]
    refute "de" in field_offers(ctx.admin_a)
    refute "de" in field_offers(ctx.admin_a, %{site_id: ctx.site_b.id})
  end

  test "a master who picked a site is offered that site's languages", ctx do
    assert field_offers(AdminSite.acting(ctx.master, ctx.site_b.id)) == ["de", "en"]
    assert field_offers(AdminSite.acting(ctx.master, ctx.site_a.id)) == ["fr", "en"]
  end

  test "a master on All sites is offered every site's languages, or the form's site's", ctx do
    assert Enum.all?(["fr", "de", "en"], &(&1 in field_offers(ctx.master)))
    assert field_offers(ctx.master, %{site_id: ctx.site_b.id}) == ["de", "en"]
    assert field_offers(ctx.master, %{site_id: ctx.site_a.id}) == ["fr", "en"]
  end

  test "an empty or Global site on the form is every site's languages", ctx do
    for unpicked <- [nil, "", "__nil__"] do
      assert Enum.all?(
               ["fr", "de", "en"],
               &(&1 in field_offers(ctx.master, %{site_id: unpicked}))
             )
    end
  end

  test "the options are labelled with the upper-cased code", ctx do
    assert LanguageOptions.options(%{current_user: %{site_id: ctx.site_a.id}}) ==
             [{"FR", "fr"}, {"EN", "en"}]
  end

  test "the options read the caches: no database query", ctx do
    site_admin = %{current_user: %{site_id: ctx.site_a.id}}
    all_sites = %{current_user: %{site_id: nil}, field_values: %{}}
    form_site = %{current_user: %{site_id: nil}, field_values: %{site_id: ctx.site_b.id}}
    _warm = Enum.map([site_admin, all_sites, form_site], &LanguageOptions.options/1)

    queries =
      count_queries(fn ->
        for state <- [site_admin, all_sites, form_site], do: LanguageOptions.options(state)
      end)

    assert queries == 0
  end

  defp count_queries(fun) do
    ref = make_ref()
    parent = self()
    handler = "page-language-options-#{inspect(ref)}"

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms_core, :repo, :query],
        fn _event, _measurements, _meta, _config -> send(parent, {:query, ref}) end,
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
