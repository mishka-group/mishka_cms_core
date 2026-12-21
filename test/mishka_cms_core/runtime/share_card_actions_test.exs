# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.ShareCardActionsTest do
  @moduledoc """
  The share card buttons as actions an agent runs: `SiteSetting :redraw_share_cards`, the SEO
  tab's Redraw, for whoever may change the site's logo, a master on any site or every active one;
  and `Page :regenerate_share_card`, a page's Regenerate, for whoever writes pages, on their own
  site's page only.
  """
  use MishkaCmsCore.DataCase, async: false

  @repo Application.compile_env!(:mishka_cms_core, :repo)
  use Oban.Testing, repo: @repo

  alias MishkaCmsCore.Agent.{Actions, CoreActions}
  alias MishkaCmsCore.Runtime.{Page, SiteSetting}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Runtime.Workers.{ShareCardPlanWorker, ShareCardRefreshWorker}
  alias MishkaCmsCore.Settings

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()

    site = create_site!()
    other = create_site!()

    %{
      site: site,
      other: other,
      page: create_page!(site_id: site.id),
      foreign: create_page!(site_id: other.id),
      admin:
        create_user_with_permissions!(
          ["admin:dashboard:setting", "admin:dashboard:runtime:page"],
          site_id: site.id
        ),
      master: create_user_with_permissions!(["admin:dashboard:setting"]),
      reader: create_user_with_permissions!(["admin:dashboard:runtime:layout"], site_id: site.id)
    }
  end

  defp run(resource, action, arguments, opts) do
    resource
    |> Ash.ActionInput.for_action(action, arguments, opts)
    |> Ash.run_action()
  end

  test "a site admin redraws their own site's cards, and is refused another site's", ctx do
    site_id = ctx.site.id

    assert {:ok, %{sites: [^site_id]}} =
             run(SiteSetting, :redraw_share_cards, %{producer: "mishka_blog"},
               actor: ctx.admin,
               tenant: site_id
             )

    assert [_planned] =
             all_enqueued(
               worker: ShareCardPlanWorker,
               args: %{site_id: site_id, force: true, producer: "mishka_blog"}
             )

    assert {:error, %Ash.Error.Forbidden{}} =
             run(SiteSetting, :redraw_share_cards, %{}, actor: ctx.admin, tenant: ctx.other.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             run(SiteSetting, :redraw_share_cards, %{}, actor: ctx.reader, tenant: site_id)
  end

  test "a master redraws one site's cards with the twin", ctx do
    other_id = ctx.other.id

    assert {:ok, %{sites: [^other_id]}} =
             run(SiteSetting, :master_redraw_share_cards, %{site_id: other_id}, actor: ctx.master)
  end

  test "a page writer regenerates their own site's page card, never another site's", ctx do
    page_id = ctx.page.id

    assert {:ok, %{page_id: ^page_id}} =
             run(Page, :regenerate_share_card, %{page_id: page_id},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert [_look] = all_enqueued(worker: ShareCardRefreshWorker, args: %{force: true})

    assert {:error, _not_found} =
             run(Page, :regenerate_share_card, %{page_id: ctx.foreign.id},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert {:error, %Ash.Error.Forbidden{}} =
             run(Page, :regenerate_share_card, %{page_id: page_id},
               actor: ctx.reader,
               tenant: ctx.site.id
             )
  end

  test "a master regenerates a page card on any site" do
    site = create_site!()
    page = create_page!(site_id: site.id)
    master = create_user_with_permissions!(["admin:dashboard:runtime:page"])

    assert {:ok, _queued} =
             run(Page, :master_regenerate_share_card, %{site_id: site.id, page_id: page.id},
               actor: master
             )
  end

  test "an agent is served both, the redraw of every card asked first" do
    maps = Map.new(Actions.actions(CoreActions), &{&1.name, &1})

    assert %{open_to: :staff, rule: :ask, master_action: :master_redraw_share_cards} =
             maps["runtime:site_setting:redraw_share_cards"]

    assert %{open_to: :staff, rule: nil, master_action: :master_regenerate_share_card} =
             maps["runtime:page:regenerate_share_card"]
  end
end
