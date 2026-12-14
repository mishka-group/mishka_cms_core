# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.RuntimeArtifacts do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.RuntimeArtifact`'s actions, and `target/2`, the compile a
  record's preview offers, so the page and the action agree on what can be compiled.

  ## Answers

    * `:status` — `%{source, id, name, state, label, message, mode, active, archived,
      artifact_loaded, artifact_label, site_name, module, job_state}`: `name` is the record's,
      `module` the module's name as text, or
      `nil` for a stylesheet or a hook; `job_state` the last compile job's, or `nil`.
    * `:compile` — `%{source, id, module, status}`, `status` as `:status` answers it after the build.

  ## Refusals

  A record the actor cannot read is the read's own error. One with nothing to compile, an inactive
  record or a stylesheet or hook, and a build that fails are an `Ash.Error.Changes.InvalidArgument`
  on `:id`; the failed build's message says why, as `reason/1` words it.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.Compilers.Helpers, as: CompilerHelpers
  alias MishkaCmsCore.Runtime.Handlers.ModuleCompilerHandler
  alias MishkaCmsCore.Runtime.RuntimeStatus

  @resources %{
    page: Runtime.Page,
    layout: Runtime.Layout,
    component: Runtime.Component,
    error_page: Runtime.ErrorPage,
    stylesheet: Runtime.Stylesheet,
    js_hook: Runtime.JsHook
  }

  @globals [:layout, :component, :stylesheet, :js_hook]

  @nothing dgettext_noop(
             "errors",
             "has nothing to compile: only an active page, layout, component or error page compiles"
           )

  @impl true
  def run(%{arguments: %{source: source, id: id}}, opts, context) do
    resource = Map.fetch!(@resources, source)

    with {:ok, record} <- read(resource, source, id, context) do
      step(Keyword.fetch!(opts, :step), source, resource, record)
    end
  end

  defp read(resource, _source, id, %{tenant: nil, actor: actor}),
    do: Ash.get(resource, id, action: :master_get, actor: actor, load: [:site])

  defp read(resource, source, id, %{tenant: tenant, actor: actor}) when source in @globals,
    do:
      Ash.get(resource, id,
        action: :get_for_tenant_with_globals,
        actor: actor,
        tenant: tenant,
        load: [:site]
      )

  defp read(resource, _source, id, %{tenant: tenant, actor: actor}),
    do: Ash.get(resource, id, actor: actor, tenant: tenant, load: [:site])

  defp step(:status, source, resource, record) do
    answered = status(source, resource, record)
    {:ok, answered}
  end

  defp step(:compile, source, resource, record) do
    case target(record, resource) do
      nil ->
        {:error, InvalidArgument.exception(field: :id, value: record.id, message: @nothing)}

      target ->
        compiled(compile(target), source, resource, record)
    end
  end

  defp compiled({:ok, module}, source, resource, record) do
    answered = %{
      source: source,
      id: record.id,
      module: inspect(module),
      status: status(source, resource, record)
    }

    {:ok, answered}
  end

  defp compiled({:error, reason}, _source, _resource, record),
    do: {:error, InvalidArgument.exception(field: :id, value: record.id, message: reason(reason))}

  @doc "The `source` argument that names `resource`, such as `:js_hook` for `MishkaCmsCore.Runtime.JsHook`."
  @spec source(module()) :: atom()
  def source(resource),
    do: Enum.find_value(@resources, fn {source, named} -> named == resource && source end)

  @doc """
  What compiling `record` of `resource` takes, or `nil` when it has nothing to compile. Only a
  module-backed record compiles, and only an active one: the compile reads the row back through
  the query the runtime uses, which for a component filters on `active`.
  """
  @spec target(struct() | nil, module()) :: map() | nil
  def target(nil, _resource), do: nil

  def target(record, resource) do
    cfg = RuntimeStatus.config(resource)
    lookup = Map.get(record, Map.get(cfg, :lookup_field))

    if cfg.kind == :module and Map.get(record, :active, false) and is_binary(lookup) do
      site = site_name(record)

      %{
        module: CompilerHelpers.module_name(Map.get(record, cfg.key_field), site, cfg.type),
        lookup: lookup,
        site: site,
        site_id: Map.get(record, :site_id)
      }
    end
  end

  @doc "Builds `target/2`'s module now, waiting for the build: `{:ok, module}` or `{:error, reason}`."
  @spec compile(map()) :: {:ok, module()} | {:error, term()}
  def compile(target),
    do:
      ModuleCompilerHandler.compile_or_return_module(
        target.module,
        target.lookup,
        target.site,
        target.site_id,
        :update
      )

  @doc "Why a build failed, in words a reader has."
  @spec reason(term()) :: String.t()
  def reason({:compilation_error, message}) when is_binary(message), do: message
  def reason(:not_found), do: gettext("the record could not be read back for compilation")
  def reason(:compilation_timeout), do: gettext("it took too long and was given up on")
  def reason(reason), do: inspect(reason)

  defp site_name(%{site: %{name: name}}) when is_binary(name), do: name
  defp site_name(_record), do: "Global"

  defp status(source, resource, record) do
    status = RuntimeStatus.compute(record, resource)

    %{
      source: source,
      id: record.id,
      name: Map.get(record, :name),
      state: status.state,
      label: status.label,
      message: status.message,
      mode: status.mode,
      active: status.active?,
      archived: status.archived?,
      artifact_loaded: status.artifact_loaded?,
      artifact_label: status.artifact_label,
      site_name: status.site_name,
      module: status.module && inspect(status.module),
      job_state: status.job && status.job.state
    }
  end
end
