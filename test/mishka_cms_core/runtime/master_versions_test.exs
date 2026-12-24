# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.MasterVersionsTest do
  @moduledoc "A master's read of the versions of one record, `:master_list_versions`."
  # A warning of the read goes to the node's stderr.
  use MishkaCmsCore.DataCase, async: false

  import ExUnit.CaptureIO

  alias MishkaCmsCore.Runtime.{
    Component,
    ErrorPage,
    JsHook,
    Layout,
    Media,
    MediaCategory,
    Page
  }

  for {resource, argument} <- [
        {Component, :component_id},
        {ErrorPage, :error_page_id},
        {JsHook, :js_hook_id},
        {Layout, :layout_id},
        {Media, :media_id},
        {MediaCategory, :category_id},
        {Page, :page_id}
      ] do
    test "of #{inspect(resource)} without its record says which argument is missing, and warns of nothing" do
      said =
        capture_io(:stderr, fn ->
          query = Ash.Query.for_read(unquote(resource), :master_list_versions, %{})
          send(self(), {:errors, query.errors})
        end)

      assert said == ""
      assert_received {:errors, errors}
      assert Enum.any?(errors, &match?(%{field: unquote(argument), type: :argument}, &1))
    end
  end

  test "answers the one record it names, with its versions" do
    site = create_site!()
    category = create_media_category!(site_id: site.id)
    create_media_category!(site_id: site.id)

    assert %{results: [%{id: id, sorted_versions: [_first | _more]}]} =
             MediaCategory
             |> Ash.Query.for_read(:master_list_versions, %{category_id: category.id},
               authorize?: false
             )
             |> Ash.read!()

    assert id == category.id
  end
end
