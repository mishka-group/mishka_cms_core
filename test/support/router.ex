# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.TestRouter do
  @moduledoc """
  The routes this library's tests drive, mirroring the two scopes the CMS puts it in.

  `/api/json` is the CMS's `:api` pipeline — the tenant lookup that resolves a request's site from
  its host, CORS, the address the sign-in limit counts, then the bearer token and the actor it
  names, the admin surface (the API's, so an area is held by its `admin:api:` name), and the gate
  that closes an offline site to all but its admins. Dropping any of them changes
  what the API does, since tenancy and authorization are enforced through them.

  `/admin/dashboard` is the CMS's `:browser` pipeline, and mounts this library's own admin LiveViews
  through `extension_routes(:admin)` — the same macro the CMS uses, reading
  `config :mishka_cms_core, :extensions`, which here lists only `MishkaCmsCoreWeb`. The `on_mount`
  hooks are `MishkaCmsCore.LiveUserAuth`, standing in for the host's.

  It mounts `extension_routes(:admin_standalone)` in a SECOND `live_session`, as the CMS does. The
  boundary is the point of that list — LiveView will not live-navigate across one, so the page
  builder is always entered on a fresh document with the head it asks for — and a harness that put
  both lists in one session would let a test pass where a browser would not.

  See `MishkaCmsCore.TestJsonApiRouter` for which domains the API mounts.
  """

  use Phoenix.Router

  # `extension_routes/1` expands to `live/3` calls; `use MishkaCmsWeb, :router` gives the CMS these.
  import Phoenix.LiveView.Router
  use AshAuthentication.Phoenix.Router

  import MishkaCmsCore.ExtensionRouter
  import MishkaCmsCore.Runtime.Plugs.SiteLookupPlug, only: [confirm_tenant: 2]
  import MishkaCmsCore.Runtime.Plugs.ApiTenantLookupPlug, only: [confirm_bearer_tenant: 2]

  pipeline :api do
    plug :accepts, ["json"]
    plug MishkaCmsCore.Runtime.Plugs.ApiTenantLookupPlug
    plug MishkaCmsCore.Runtime.Plugs.ApiCorsPlug
    plug MishkaCmsCore.Runtime.Plugs.AuthRateLimitPlug
    plug :load_from_bearer
    plug :confirm_bearer_tenant
    plug :set_actor, :user
    plug MishkaCmsCore.Runtime.Plugs.AdminSurfacePlug, surface: :api
    plug MishkaCmsCore.Runtime.Plugs.ApiAvailabilityPlug, api: :json_api
  end

  pipeline :browser do
    plug :route_accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MishkaCmsCore.TestLayouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug MishkaCmsCore.Runtime.Plugs.SiteLookupPlug
    plug :load_from_session
    plug :confirm_tenant
    plug :set_actor, :user
    plug MishkaCmsCore.Runtime.Plugs.LanguagePlug, live_view: MishkaCmsWeb.RuntimeLive
  end

  # A page of its own, with no site behind it.
  pipeline :page do
    plug :route_accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MishkaCmsCore.TestLayouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  # The CMS's `:extension_api` pipeline, less its host-only install and offline gates: the site
  # from the host, a session read and never written, no CSRF check and no sign-in.
  # sobelow_skip ["Config.CSRF"]
  pipeline :extension_api do
    plug :route_accepts, ["json"]
    plug :fetch_session
    plug :put_secure_browser_headers
    plug MishkaCmsCore.Runtime.Plugs.SiteLookupPlug
  end

  scope "/api/json" do
    pipe_through [:api]

    forward "/", MishkaCmsCore.TestJsonApiRouter
  end

  # The /auth routes this library owns, mounted exactly as the CMS mounts them: the
  # AshAuthentication controller routes and the DELETE the sign-out page posts to. The sign-in pages
  # are the CMS's runtime pages, which this harness has no catch-all to serve.
  scope "/" do
    pipe_through [:browser]

    auth_routes MishkaCmsCoreWeb.AuthController, MishkaCmsCore.Accounts.User, path: "/api/auth"

    delete "/auth/sign-out", MishkaCmsCoreWeb.AuthController, :sign_out, as: :auth
  end

  # Every extension's API routes, each behind `MishkaCmsCore.Runtime.Plugs.ExtensionGatePlug`.
  scope "/" do
    pipe_through [:extension_api]

    extension_routes(:api)
  end

  # The public extension routes the CMS also mounts outside `/admin` — the per-site asset bundles,
  # robots.txt and the sitemap. A router that mounted only the admin routes could not exercise them.
  scope "/" do
    pipe_through [:browser]

    extension_routes(:public)
  end

  # A public page behind the CMS's live session for runtime pages: no user is read at mount, and the
  # cookie's session is the only one, since a key signed into the page would be in its markup.
  scope "/_visitor" do
    pipe_through [:browser]

    live_session :test_visitor, on_mount: {MishkaCmsCore.LiveUserAuth, :live_user_lazy} do
      live "/", MishkaCmsCore.Test.VisitorHostLive
      live "/next", MishkaCmsCore.Test.VisitorHostLive
    end
  end

  # An admin page with a board whose lens is in its address.
  scope "/_board" do
    pipe_through [:browser]

    ash_authentication_live_session :test_board,
      session: {MishkaCmsCore.Runtime.LocaleRouting, :admin_session, []},
      on_mount: {MishkaCmsCore.LiveUserAuth, :live_user_required} do
      live "/", MishkaCmsCore.Test.BoardLensHostLive
    end
  end

  # A page with forms that asks before it is left; it needs no site and nobody signed in.
  scope "/_leave" do
    pipe_through [:page]

    live_session :test_leave do
      live "/:kind", MishkaCmsCore.Test.LeaveHostLive
    end
  end

  # Two admin pages under the core's hook: one hears that the languages changed, one
  # hears nothing.
  scope "/_languages" do
    pipe_through [:browser]

    ash_authentication_live_session :test_languages,
      session: {MishkaCmsCore.Runtime.LocaleRouting, :admin_session, []},
      on_mount: {MishkaCmsCore.LiveUserAuth, :live_user_required} do
      live "/", MishkaCmsCore.Test.LanguagesHostLive
      live "/still", MishkaCmsCore.Test.StillHostLive
    end
  end

  scope "/admin/dashboard" do
    pipe_through [:browser]

    ash_authentication_live_session :test_authenticated_routes,
      session: {MishkaCmsCore.Runtime.LocaleRouting, :admin_session, []},
      on_mount: [
        {MishkaCmsCore.LiveUserAuth, :live_user_required},
        {MishkaCmsCore.LiveUserAuth, {:require_permission, [{:under, "admin:dashboard"}]}}
      ] do
      extension_routes(:admin)
    end

    # The second session, mirroring the CMS again: the page builder is routed apart from the rest of
    # the admin so that reaching it is a full page load and the root layout is re-rendered with the
    # head it needs. Omitting it here does not fail quietly — every builder route 404s — which is
    # how a harness should react to a router it no longer mirrors.
    ash_authentication_live_session :test_authenticated_standalone_routes,
      session: {MishkaCmsCore.Runtime.LocaleRouting, :admin_session, []},
      on_mount: [
        {MishkaCmsCore.LiveUserAuth, :live_user_required},
        {MishkaCmsCore.LiveUserAuth, {:require_permission, [{:under, "admin:dashboard"}]}}
      ] do
      extension_routes(:admin_standalone)
    end
  end
end
