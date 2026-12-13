# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.TranslationWords do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.Translation`'s word-wide generic actions, the ones the
  translation page runs above its table and an agent runs the same way: `:sync` (Scan templates),
  `:purge_unused` (Remove unused) and `:add_language`, each with its `master_` twin.

  The tenant action works on the call's tenant, which `TenantContext` has held to the actor's own
  site. The master twin works on `site_id` (none for the global words), or on every site and the
  global words with `all: true`. The work is `MishkaCmsCore.Runtime.Translations`'s, which holds
  each write to the actor again (`Translations.may_write?/2`).

  ## Answers

    * `:sync` — `%{site_id: site_id | nil, all: boolean}`, the scope scanned.
    * `:purge_unused` — `%{removed: count, unused_ids: ids}`: with `dry_run: true` nothing is
      removed and `unused_ids` lists what would be; without it `unused_ids` is empty.
    * `:add_language` — `%{key: key, language: code, site_id: site_id | nil}`.

  `:add_language` is refused with a policy error for a word the actor may not write, and with an
  invalid `language` for a code that is not one (`invalid_language/0`) or one the master does not
  allow (`not_allowed/0`).

  ## Telemetry

    * `[:mishka_cms, :translations, :sync, :start | :stop | :exception]` — a scan. Metadata:
      `scope` (a site id, `nil` for the global words, or `:all`).
    * `[:mishka_cms, :translations, :purged]` — unused rows removed, or listed on a dry run.
      Measurements: `count`. Metadata: `scope`, `dry_run`.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Runtime.Translations

  @invalid_language dgettext_noop("errors", "is not a language code, try en, de or pt-BR")
  @not_allowed dgettext_noop("errors", "is not one of the languages a site may publish")

  @doc "The message an `:add_language` refusal carries for a code that is not a language."
  @spec invalid_language() :: String.t()
  def invalid_language, do: @invalid_language

  @doc "The message an `:add_language` refusal carries for a language the master does not allow."
  @spec not_allowed() :: String.t()
  def not_allowed, do: @not_allowed

  @impl true
  def run(input, opts, context) do
    scope = scope(input.arguments, context.tenant)
    step(Keyword.fetch!(opts, :step), input, scope, context)
  end

  defp scope(%{all: true}, _tenant), do: :all
  defp scope(arguments, nil), do: Map.get(arguments, :site_id)
  defp scope(_arguments, tenant), do: tenant

  defp step(:sync, _input, scope, _context) do
    :telemetry.span([:mishka_cms, :translations, :sync], %{scope: scope}, fn ->
      :ok = Translations.sync(scope)
      {:ok, %{scope: scope}}
    end)

    answered = %{site_id: site_of(scope), all: scope == :all}
    {:ok, answered}
  end

  defp step(:purge_unused, %{arguments: %{dry_run: true}}, scope, context) do
    ids = Translations.unused_ids(context.actor, scope)
    purged(length(ids), scope, true)

    answered = %{removed: 0, unused_ids: ids}
    {:ok, answered}
  end

  defp step(:purge_unused, _input, scope, context) do
    removed = Translations.purge_unused(context.actor, scope)
    purged(removed, scope, false)

    answered = %{removed: removed, unused_ids: []}
    {:ok, answered}
  end

  defp step(:add_language, %{arguments: arguments} = input, scope, context) do
    site_id = site_of(scope)

    case Translations.add_language(context.actor, site_id, arguments.key, arguments.language) do
      :ok ->
        answered = %{
          key: arguments.key,
          language: canonical(arguments.language),
          site_id: site_id
        }

        {:ok, answered}

      {:error, reason} ->
        {:error, refusal(reason, input, arguments.language)}
    end
  end

  defp purged(count, scope, dry_run),
    do:
      :telemetry.execute([:mishka_cms, :translations, :purged], %{count: count}, %{
        scope: scope,
        dry_run: dry_run
      })

  defp site_of(:all), do: nil
  defp site_of(site_id), do: site_id

  defp canonical(language) do
    case MishkaCmsCore.Runtime.Languages.canonical(language) do
      {:ok, code} -> code
      :error -> language
    end
  end

  defp refusal(:forbidden, input, _language),
    do: Ash.Error.Forbidden.Policy.exception(resource: input.resource, action: input.action.name)

  defp refusal(:not_allowed, _input, language),
    do: InvalidArgument.exception(field: :language, value: language, message: @not_allowed)

  defp refusal(_invalid, _input, language),
    do: InvalidArgument.exception(field: :language, value: language, message: @invalid_language)
end
