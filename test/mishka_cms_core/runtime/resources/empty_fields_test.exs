# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.EmptyFieldsTest do
  @moduledoc """
  An empty field of a new runtime record is refused with a plain sentence of its own, on that field
  alone, for a site's admin and for a master.
  """
  use MishkaCmsCore.DataCase, async: true

  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.{ErrorPage, JsHook, Layout, Media, MediaCategory, Stylesheet}

  @sentences [
    {ErrorPage, name: "Give the error page a name."},
    {JsHook, name: "Give the JS hook a name.", content: "Write the JS hook's code."},
    {Layout, name: "Give the layout a name.", path: "Give the layout a path."},
    {Media, name: "Give the file a name."},
    {MediaCategory, name: "Give the folder a name."},
    {Stylesheet, name: "Give the stylesheet a name.", content: "Write some CSS."}
  ]

  # What the form of `resource` says under each of its fields, with every one of `fields` empty.
  defp said(resource, action, fields, tenant) do
    params = Map.new(fields, &{Atom.to_string(&1), ""})

    resource
    |> AshPhoenix.Form.for_create(action, tenant: tenant, authorize?: false)
    |> AshPhoenix.Form.validate(params)
    |> AshPhoenix.Form.errors()
    |> Keyword.take(fields)
  end

  test "each empty field says what to write in it" do
    site = create_site!(active: true)

    for {resource, sentences} <- @sentences,
        {action, tenant} <- [create: site.id, master_create: nil] do
      said = said(resource, action, Keyword.keys(sentences), tenant)
      assert Enum.sort(said) == Enum.sort(sentences), inspect({resource, action, said})
    end
  end

  test "a record a master makes for one site says to pick the site" do
    for resource <- [ErrorPage, Media, MediaCategory],
        do: assert(said(resource, :master_create, [:site_id], nil) == [site_id: "Pick a site."])
  end
end
