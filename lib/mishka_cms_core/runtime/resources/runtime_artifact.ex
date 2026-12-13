# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.RuntimeArtifact do
  @moduledoc """
  What a runtime record runs as, and building it now: the Pipeline tab and the Compile now button
  of a record's preview as Ash actions, so the page and an agent ask the same question. No table of
  its own: the record is read through its own resource as the actor, so a site user reaches only
  their own site's records and the global ones that site reads.

  | Action | Master twin | Answers |
  |---|---|---|
  | `:status` | `:master_status` | `MishkaCmsCore.Runtime.RuntimeStatus.compute/2` as plain data |
  | `:compile` | `:master_compile` | the compiled module and the status after it |

  `source` names the runtime type: `:page`, `:layout`, `:component`, `:error_page`, `:stylesheet`
  or `:js_hook`. Only an active page, layout, component or error page compiles; a stylesheet or a
  hook is built into its site's bundle and has nothing of its own to compile.

  ## Who may

  The actor holds what writing that type takes (`MishkaCmsCore.Runtime.Resources.Checks.WritesSource`),
  and the record's own read lets them see it. A compile is waited out: every caller asking for the
  same module shares one build (`MishkaCmsCore.Runtime.Handlers.ModuleCompilerHandler`), which
  announces the module it built to every open page.
  """
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Runtime,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Runtime.Resources.Actions.RuntimeArtifacts
  alias MishkaCmsCore.Runtime.Resources.Checks.WritesSource
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @sources [:page, :layout, :component, :error_page, :stylesheet, :js_hook]

  actions do
    action :status, :map do
      description "How one runtime record of the site runs now: its state (live, lazy, compiling, failed, inactive, archived and so on), a label and message saying why, whether its module or bundle is loaded, and its last compile job. source is page, layout, component, error_page, stylesheet or js_hook."
      argument :source, :atom, allow_nil?: false, constraints: [one_of: @sources]
      argument :id, :uuid, allow_nil?: false
      validate {TenantContext, require_master: false}
      run {RuntimeArtifacts, step: :status}
    end

    action :master_status, :map do
      description "How one runtime record of any site runs now, as status answers (master only)."
      argument :source, :atom, allow_nil?: false, constraints: [one_of: @sources]
      argument :id, :uuid, allow_nil?: false
      validate {TenantContext, require_master: true}
      run {RuntimeArtifacts, step: :status}
    end

    action :compile, :map do
      description "Builds one active page, layout, component or error page of the site now and loads it, waiting for the build. Answers the module and the record's status after it; a build that fails says why."
      argument :source, :atom, allow_nil?: false, constraints: [one_of: @sources]
      argument :id, :uuid, allow_nil?: false
      validate {TenantContext, require_master: false}
      run {RuntimeArtifacts, step: :compile}
    end

    action :master_compile, :map do
      description "Builds one active page, layout, component or error page of any site now, as compile does (master only)."
      argument :source, :atom, allow_nil?: false, constraints: [one_of: @sources]
      argument :id, :uuid, allow_nil?: false
      validate {TenantContext, require_master: true}
      run {RuntimeArtifacts, step: :compile}
    end
  end

  policies do
    policy always() do
      access_type :strict
      authorize_if {WritesSource, argument: :source}
    end

    policy action([:master_status, :master_compile]) do
      authorize_if actor_attribute_equals(:site_id, nil)
    end
  end

  multitenancy do
    strategy :context
    global? true
  end
end
