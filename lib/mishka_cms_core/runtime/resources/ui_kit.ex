# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.UiKit do
  @moduledoc """
  The UI kits a site's components come from, as Ash actions: which kits there are, where a site's
  components stand against one, and taking its newer components. No table of its own: a kit is a
  bundle on disk (`MishkaCmsCore.Runtime.Handlers.UiKitHandler`), compared and written by
  `MishkaCmsCore.Runtime.Handlers.UiKitUpgrade`, and every component written is written as the actor
  through the `MishkaCmsCore.Runtime.Component` actions their role may use, which announce it.

  | Action | Master twin | Answers |
  |---|---|---|
  | `:kits` | | each kit's `kit` and `app` |
  | `:plan` | `:master_plan` | each component's standing, writing nothing |
  | `:upgrade` | `:master_upgrade` | what was updated, added and left |
  | `:install` | `:master_install` | the components installed, each with those it needs |

  ## Kits by name only

  A kit is named, never given as a path: `kit` is a bundle's file name without `.json`, from the
  kits directory, or with `app` the bundle an installed extension ships
  (`MishkaCmsCore.Runtime.ExtensionKit`). Both are looked up among the bundles that exist; a name
  that matches none is refused.

  ## Who may

  The actor writes components: `admin:dashboard:runtime:component`, `admin:dashboard:code` or
  `admin:api:runtime:component`, on their own site. A master's twins take `site_id`, or none for the
  global components.
  """
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Runtime,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Actions.UiKits
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers [
    "admin:dashboard:runtime:component",
    "admin:dashboard:code",
    "admin:api:runtime:component"
  ]

  actions do
    action :kits, {:array, :map} do
      description "The UI kits there are to compare a site's components with: each kit's name, and the app that ships it when an extension does."
      run {UiKits, step: :kits}
    end

    action :plan, :map do
      description "Where each component of a kit stands on the site, writing nothing: current, outdated, needing a choice (edited here, or of unknown origin), archived (with the components and pages here that still need it) or absent, each with a note saying why. kit names the kit; app the extension shipping it, if one does."
      argument :kit, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      argument :app, :string, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: false}
      run {UiKits, step: :plan}
    end

    action :master_plan, :map do
      description "Where each component of a kit stands on one site (site_id) or among the global components (no site_id), as plan answers (master only)."
      argument :site_id, :uuid
      argument :kit, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      argument :app, :string, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: true}
      run {UiKits, step: :plan}
    end

    action :upgrade, :map do
      description "Writes a kit's newer components onto the site: with include safe (the default) only the outdated ones nobody edited, with all also the edited ones, replacing those edits. include needed updates neither: it brings back the archived components that what the site draws needs, switched on again if they were on. The pieces an updated component needs come with it. Answers what was updated, added and left, and a sentence saying so."
      argument :kit, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      argument :app, :string, constraints: [min_length: 1, max_length: 100]
      argument :include, :atom, default: :safe, constraints: [one_of: [:safe, :all, :needed]]
      validate {TenantContext, require_master: false}
      run {UiKits, step: :upgrade}
    end

    action :master_upgrade, :map do
      description "Writes a kit's newer components onto one site (site_id) or the global components (no site_id), as upgrade does (master only)."
      argument :site_id, :uuid
      argument :kit, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      argument :app, :string, constraints: [min_length: 1, max_length: 100]
      argument :include, :atom, default: :safe, constraints: [one_of: [:safe, :all, :needed]]
      validate {TenantContext, require_master: true}
      run {UiKits, step: :upgrade}
    end

    action :install, :map do
      description "Installs components of the kits on this server onto the site by name (components: such as [\"card\"]), each with the components it needs, as the editor's registry Install does. A component already on the site is written again from its kit. Answers every component installed."

      argument :components, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 50, items: [min_length: 1, max_length: 100]]

      validate {TenantContext, require_master: false}
      run {UiKits, step: :install}
    end

    action :master_install, :map do
      description "Installs kit components onto one site (site_id) or among the global components (no site_id), as install does (master only)."
      argument :site_id, :uuid

      argument :components, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 50, items: [min_length: 1, max_length: 100]]

      validate {TenantContext, require_master: true}
      run {UiKits, step: :install}
    end
  end

  policies do
    policy always() do
      access_type :strict
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action([:master_plan, :master_upgrade, :master_install]) do
      authorize_if actor_attribute_equals(:site_id, nil)
    end
  end

  multitenancy do
    strategy :context
    global? true
  end
end
