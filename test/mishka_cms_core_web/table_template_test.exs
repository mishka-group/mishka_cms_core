# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.TableTemplateTest.Plain do
  @moduledoc false
  use MishkaCmsCoreWeb.TableTemplate

  @impl true
  def name, do: :plain_rows

  @impl true
  def label, do: "Plain rows"

  @impl true
  def icon, do: "hero-list-bullet"

  @impl true
  def description, do: "Rows with the defaults."

  @impl true
  def render(assigns) do
    ~H"""
    <div>{dgettext("mishka_gervaz", "Site")}</div>
    """
  end

  @impl true
  def render_item(assigns), do: ~H"<div></div>"
end

defmodule MishkaCmsCoreWeb.TableTemplateTest.Filtered do
  @moduledoc false
  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
    default_options compact: true
  end

  @impl true
  def name, do: :filtered_rows

  @impl true
  def label, do: "Filtered rows"

  @impl true
  def icon, do: "hero-funnel"

  @impl true
  def description, do: "Rows with a filter bar."

  @impl true
  def render(assigns), do: ~H"<div></div>"

  @impl true
  def render_item(assigns), do: ~H"<div></div>"
end

defmodule MishkaCmsCoreWeb.TableTemplateTest do
  @moduledoc """
  An extension's table template starts from `MishkaCmsCoreWeb.TableTemplate`: gervaz's template
  behaviour with paging and no options by default, a `table_template` section to say otherwise, and
  a row that just arrived told apart from one placed again.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaCmsCoreWeb.TableTemplate.Info
  alias MishkaCmsCoreWeb.TableTemplateTest.{Filtered, Plain}
  alias MishkaGervaz.Table.Templates.Shared

  test "a template with no section pages its rows and takes no options" do
    assert Plain.features() == [:paginate]
    assert Plain.default_options() == []
    assert MishkaGervaz.Table.Behaviours.Template in behaviours(Plain)
  end

  test "a section replaces the defaults and is read back" do
    assert Filtered.features() == [:filter, :paginate]
    assert Filtered.default_options() == [compact: true]
    assert Info.table_template_features!(Filtered) == [:filter, :paginate]
  end

  test "a row is just arrived only when it came in live and is new" do
    now = ~U[2026-11-30 12:00:10Z]
    record = %{__metadata__: %{}, inserted_at: ~U[2026-11-30 12:00:08Z]}

    refute TableTemplate.just_arrived?(record, now: now)
    assert TableTemplate.just_arrived?(Shared.arrived(record), now: now)
    refute TableTemplate.just_arrived?(Shared.arrived(record), now: now, within: 1)

    old = Shared.arrived(%{record | inserted_at: ~U[2026-11-29 12:00:00Z]})
    refute TableTemplate.just_arrived?(old, now: now)
    refute TableTemplate.just_arrived?(%{__metadata__: %{gervaz_arrived: true}})
  end

  defp behaviours(module) do
    module.module_info(:attributes)
    |> Keyword.get_values(:behaviour)
    |> List.flatten()
  end
end
