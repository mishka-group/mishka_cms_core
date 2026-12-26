# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.DeepCssTest do
  @moduledoc """
  CSS nested deeper than the parser reads, or broken in many places, is refused with a message, at
  every place CSS comes in: a stylesheet row, a kit's stylesheet, an element's box, a page's draft,
  the builder's reusable classes and the build of a site's CSS.

  `async: false`: it runs the Tailwind binary and installs a kit, which writes global rows.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaCmsCore.Runtime.Authoring.Drafts
  alias MishkaCmsCore.Runtime.Authoring.ElementCss
  alias MishkaCmsCore.Runtime.Compilers.TailwindCompiler
  alias MishkaCmsCore.Runtime.Handlers.UiKitHandler
  alias MishkaCmsCore.Runtime.Stylesheet

  @moduletag :integration

  @scope "pb-11112222"

  @nested String.duplicate("@layer a{", 300) <> String.duplicate("}", 300)
  @broken String.duplicate(".a{color red;}\n", 400)

  setup do
    TailwindCompiler.ensure_installed()
    %{site: create_site!(), master: create_user_with_permissions!(["*"])}
  end

  defp create(site, content) do
    Stylesheet
    |> Ash.Changeset.for_create(
      :create,
      %{name: "deep-#{System.unique_integer([:positive])}", content: content},
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create(authorize?: false)
  end

  test "a stylesheet row says so on its content", %{site: site} do
    for {content, message} <- [
          {@nested, "nested 300 levels deep"},
          {@broken, "Invalid declaration: `color red`"}
        ] do
      assert {:error, %Ash.Error.Invalid{errors: [error]}} = create(site, content)
      assert error.field == :content
      assert error.message =~ message
    end

    assert {:ok, row} = create(site, ".a { color: red }")

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :content}]}} =
             row
             |> Ash.Changeset.for_update(:update, %{content: @nested},
               tenant: site.id,
               authorize?: false
             )
             |> Ash.update(authorize?: false)
  end

  test "a kit with one is not installed" do
    dir = Path.join(System.tmp_dir!(), "deep_css_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    path = Path.join(dir, "deep_css.json")

    for content <- [@nested, @broken] do
      bundle = %{
        "$schema" => "mishka.ui_kit.bundle.v3",
        "name" => "deep_css",
        "components" => [],
        "stylesheets" => [%{"name" => "deep-css-theme", "content" => content}]
      }

      File.write!(path, JSON.encode!(bundle))

      assert_raise Ash.Error.Invalid, fn -> UiKitHandler.install_kit!(path, site_id: nil) end

      assert %{results: []} =
               Stylesheet
               |> Ash.Query.filter(name == "deep-css-theme")
               |> Ash.read!(authorize?: false, action: :read_any, page: [limit: 1])
    end
  end

  test "an element's box and a page's draft say so before anything is written", %{
    site: site,
    master: master
  } do
    page = create_page!(site_id: site.id)

    for {body, reason} <- [{@nested, "nested 300 levels deep"}, {@broken, "`color`"}] do
      assert {:error, message} = ElementCss.place(%{}, @scope, body, site.id)
      assert message =~ reason
      assert ElementCss.put(master, site.id, "page-deep", @scope, body) == {:error, message}
      assert ElementCss.all(master, site.id, "page-deep") == %{}

      assert {:error, error} =
               Drafts.autosave("page", page, "<p>one</p>", master, nil, nil, nil,
                 element_css: %{@scope => body}
               )

      assert Exception.message(error) =~ message
    end
  end

  test "the builder's classes are refused with the parser's reason", %{site: site} do
    assert {:error, message} = TailwindCompiler.verify_css(@nested, site.id)
    assert message =~ "nested 300 levels deep"
    assert {:error, _message} = TailwindCompiler.verify_css(@broken, site.id)
  end

  test "a build leaves a stored one out whole and reads a broken one" do
    assert {"", [reason]} = TailwindCompiler.author_css(@nested)
    assert reason =~ "nested 300 levels deep"
    assert TailwindCompiler.author_css(@broken) == {@broken, []}
  end
end
