# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.UiKits do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.UiKit`'s actions.

  ## Answers

    * `:kits` — `[%{kit: name, app: app | nil}]`, read from the file names alone: no bundle is
      opened.
    * `:plan` — `%{kit, version, site_id, components: [%{name, standing, version, note}]}`,
      `standing` one of `:current`, `:outdated`, `:edited`, `:unknown`, `:archived`, `:absent`.
    * `:upgrade` — `MishkaCmsCore.Runtime.Handlers.UiKitUpgrade.upgrade!/3`'s report, with
      `site_id` and `message`, its sentence.

  A kit no bundle answers to is an `Ash.Error.Changes.InvalidArgument` on `:kit`, and one whose
  bundle says no version on `:kit` too.

  ## Telemetry

    * `[:mishka_cms, :ui_kits, :upgrade]` — a span around a write. Metadata: `kit`, `site_id`,
      `include`; the stop event adds `updated` (count).
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Runtime.ExtensionKit
  alias MishkaCmsCore.Runtime.Handlers.{UiKitHandler, UiKitUpgrade}

  @unknown dgettext_noop("errors", "is not a UI kit there is")
  @no_version dgettext_noop("errors", "says no version, so nothing can be compared with it")

  @impl true
  def run(input, opts, context) do
    site_id = scope(input.arguments, context.tenant)
    step(Keyword.fetch!(opts, :step), input.arguments, site_id, context.actor)
  end

  defp scope(_arguments, tenant) when is_binary(tenant), do: tenant
  defp scope(arguments, _no_tenant), do: Map.get(arguments, :site_id)

  defp step(:kits, _arguments, _site_id, _actor) do
    answered = core_kits() ++ extension_kits()
    {:ok, answered}
  end

  defp step(:plan, arguments, site_id, actor) do
    with {:ok, path} <- bundle(arguments),
         {:ok, plan} <- path |> UiKitUpgrade.plan(site_id, actor) |> planned() do
      answered = %{
        kit: plan.kit,
        version: plan.version,
        site_id: site_id,
        components: Enum.map(entries(plan), &entry/1)
      }

      {:ok, answered}
    end
  end

  defp step(:upgrade, arguments, site_id, actor) do
    include = Map.get(arguments, :include, :safe)

    with {:ok, path} <- bundle(arguments) do
      metadata = %{kit: arguments.kit, site_id: site_id, include: include}

      :telemetry.span([:mishka_cms, :ui_kits, :upgrade], metadata, fn ->
        result =
          path
          |> UiKitUpgrade.upgrade!(site_id, include: include, actor: actor)
          |> upgraded(site_id)

        {result, Map.put(metadata, :updated, updated(result))}
      end)
    end
  end

  defp core_kits,
    do:
      for(path <- UiKitHandler.bundle_files(), do: %{kit: Path.basename(path, ".json"), app: nil})

  defp extension_kits,
    do:
      for(
        {app, _description, _version} <- Application.loaded_applications(),
        ExtensionKit.available?(app),
        do: %{kit: Atom.to_string(app), app: Atom.to_string(app)}
      )

  defp bundle(%{kit: kit} = arguments) do
    case path(kit, Map.get(arguments, :app)) do
      nil -> {:error, InvalidArgument.exception(field: :kit, value: kit, message: @unknown)}
      path -> {:ok, path}
    end
  end

  defp path(kit, nil),
    do: Enum.find(UiKitHandler.bundle_files(), &(Path.basename(&1, ".json") == kit))

  defp path(kit, app) do
    case Enum.find(Application.loaded_applications(), fn {name, _d, _v} ->
           Atom.to_string(name) == app
         end) do
      {name, _description, _version} -> extension_path(name, kit)
      nil -> nil
    end
  end

  defp extension_path(app, kit) do
    case Atom.to_string(app) == kit do
      true -> ExtensionKit.bundle_path(app)
      false -> app |> extension_bundles() |> Enum.find(&(Path.basename(&1, ".json") == kit))
    end
  end

  defp extension_bundles(app) do
    case ExtensionKit.bundle_path(app) do
      nil -> []
      path -> path |> Path.dirname() |> Path.join("*.json") |> Path.wildcard()
    end
  end

  defp planned({:ok, plan}), do: {:ok, plan}

  defp planned({:error, :kit_has_no_version}),
    do: {:error, InvalidArgument.exception(field: :kit, message: @no_version)}

  defp planned({:error, error}), do: {:error, error}

  defp entries(plan),
    do: plan.current ++ plan.outdated ++ plan.choice ++ plan.archived ++ plan.absent

  defp entry(entry),
    do: %{
      name: entry.name,
      standing: entry.standing,
      version: entry.version,
      note: UiKitUpgrade.note(entry)
    }

  defp upgraded({:ok, report}, site_id) do
    answered =
      report |> Map.put(:site_id, site_id) |> Map.put(:message, UiKitUpgrade.message(report))

    {:ok, answered}
  end

  defp upgraded({:error, :kit_has_no_version}, _site_id),
    do: {:error, InvalidArgument.exception(field: :kit, message: @no_version)}

  defp upgraded({:error, error}, _site_id), do: {:error, error}

  defp updated({:ok, %{updated: updated}}), do: length(updated)
  defp updated(_error), do: 0
end
