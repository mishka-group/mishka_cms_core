# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.RuntimeSectionSiteRulesTest do
  @moduledoc """
  Who writes a site, on each surface: the site section writes it, and the wildcards above it. Code
  writes none of it, and a name of one surface writes nothing on the other.

  A site is a master's to write, and a site written through its action lands in `SiteState`, the
  node's, so these tests are not async. The other sections' rules are in the async
  `MishkaCmsCore.Runtime.RuntimeSectionRulesTest`.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Site

  @moduletag :capture_log
  @moduletag :global_state

  @api %{shared: %{admin_surface: :api}}

  for {names, surface, writes?} <- [
        {["admin:dashboard:runtime:site"], :dashboard, true},
        {["admin:dashboard:runtime:*"], :dashboard, true},
        {["admin:dashboard:*"], :dashboard, true},
        {["admin:dashboard:code"], :dashboard, false},
        {["admin:dashboard:runtime:page"], :dashboard, false},
        {["admin:api:runtime:site"], :dashboard, false},
        {["admin:api:runtime:site"], :api, true},
        {["admin:api:*"], :api, true},
        {["admin:api:code"], :api, false},
        {["admin:dashboard:runtime:site"], :api, false}
      ] do
    @names names
    @surface surface
    @expected if(writes?, do: :allowed, else: :refused)

    test "#{Enum.join(names, " + ")} on the #{surface}: every write is #{@expected}" do
      site = create_site!()
      opts = [actor: create_user_with_permissions!(@names)] ++ on(@surface)

      assert answer(create(%{name: "s#{n()}", host: "s#{n()}.test"}, opts)) == @expected
      assert answer(edit(site, %{priority: 3}, opts)) == @expected
      assert answer(destroy(site, opts)) == @expected
    end
  end

  defp on(:dashboard), do: []
  defp on(:api), do: [context: @api]

  defp answer({:ok, _result}), do: :allowed
  defp answer({:error, %Ash.Error.Forbidden{}}), do: :refused
  defp answer(other), do: other

  # Six digits at least, so a name made from it is as long as a name must be.
  defp n,
    do:
      [:positive] |> System.unique_integer() |> Integer.to_string() |> String.pad_leading(6, "0")

  defp create(attrs, opts) do
    Site
    |> Ash.Changeset.for_create(:create, attrs, opts)
    |> Ash.create()
  end

  defp edit(site, attrs, opts) do
    site
    |> Ash.Changeset.for_update(:update, attrs, opts)
    |> Ash.update()
  end

  defp destroy(site, opts) do
    site
    |> Ash.Changeset.for_destroy(:destroy, %{}, opts)
    |> Ash.destroy(return_destroyed?: true)
  end
end
