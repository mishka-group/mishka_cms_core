# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.DoctorCheck do
  @moduledoc """
  An extension's "check and repair" window as Ash actions, so the window and an agent run the same
  checks (`MishkaCmsCore.Install.DoctorChecks`, the `"doctor:checks"` event): run every check of an
  extension on a site, and run one check's repair, for the whole check or for one problem it found.
  No table of its own.

  | Action | Master twin | The window's |
  |---|---|---|
  | `:checks` | `:master_checks` | opening it, and Check again |
  | `:repair` | `:master_repair` | a check's repair button, or one beside a problem |

  `app` names the extension, as its OTP app (`"mishka_blog"`), among the extensions there are to
  install (`MishkaCmsCore.Install.Extensions.installable/0`); any other name is refused.

  ## Who may

  Anyone under the request's admin surface reaches the actions, as anyone who opens a dashboard
  reaches its window; each check is then shown, run and repaired only for an actor holding the
  check's own permission, as the window does. A site action works on the call's tenant, a site
  user's own site; a master's twin takes `site_id`.

  ## Answers

    * `:checks` — `%{site_id, app, checks: [check]}`, each check `%{key, label, group, outcome,
      problems, repair}`: `outcome` one of `:ok`, `:problems`, `:timeout` or `:crashed`, `problems`
      each `%{id, text, repair}` (`repair` the label of the button that fixes it alone, or `nil`),
      and `repair` the label of the check's own repair, or `nil` when it has none.
    * `:repair` — `%{key, status: :ok | :started, message}`; `:started` for work the repair began
      in the background, whose end the next `:checks` shows. A repair that refused or failed is an
      `Ash.Error.Changes.InvalidArgument` on `key` with its sentence.
  """
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Runtime,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Actions.DoctorChecks
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    action :checks, :map do
      description "Runs every check of an extension's check and repair window on the site (app: the extension's app name, such as mishka_blog), writing nothing, and answers each check the actor may see with its outcome, the problems it found and the repairs it offers."
      argument :app, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: false}
      run {DoctorChecks, step: :checks}
    end

    action :master_checks, :map do
      description "Runs every check of an extension's window on one site (site_id), as checks does (master only)."
      argument :site_id, :uuid, allow_nil?: false
      argument :app, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: true}
      run {DoctorChecks, step: :checks}
    end

    action :repair, :map do
      description "Runs the repair of one check of an extension's window on the site (key: the check's key from checks), for the whole check, or with problem_id for the one problem whose own repair it is. Answers whether it is done or was started in the background, with its sentence."
      argument :app, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      argument :key, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]
      argument :problem_id, :string, constraints: [min_length: 1, max_length: 300]
      validate {TenantContext, require_master: false}
      run {DoctorChecks, step: :repair}
    end

    action :master_repair, :map do
      description "Runs the repair of one check of an extension's window on one site (site_id), as repair does (master only)."
      argument :site_id, :uuid, allow_nil?: false
      argument :app, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 100]
      argument :key, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]
      argument :problem_id, :string, constraints: [min_length: 1, max_length: 300]
      validate {TenantContext, require_master: true}
      run {DoctorChecks, step: :repair}
    end
  end

  policies do
    policy always() do
      access_type :strict
      authorize_if {AccessPermissions, under: :surface}
    end

    policy action([:master_checks, :master_repair]) do
      authorize_if actor_attribute_equals(:site_id, nil)
    end
  end

  multitenancy do
    strategy :context
    global? true
  end
end
