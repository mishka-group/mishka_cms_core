# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.MediaFieldTest do
  @moduledoc """
  The media field's preview loads only an address a record would keep (`MediaField.previewable?/1`):
  a path of the site or an `https://` address with a host. What is typed and refused is never asked
  for by the admin's browser, so a refused `javascript:` or `http://` address draws the placeholder
  icon and no image (and no Content-Security-Policy refusal in the console).

  Rendered, the preview of a media picture is its `tiny` variant
  (`MishkaCmsCore.Runtime.Media.Derivatives.url/3`), never the original upload.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Runtime.Media.Derivatives
  alias MishkaCmsCoreWeb.Live.Admin.Components.MediaField

  @site "0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11"

  doctest MediaField, only: [previewable?: 1]

  test "loads a path of the site and an https address with a host" do
    for value <- ["/uploads/a.png", "/images/logo.svg", "https://cdn.example.com/a.png"],
        do: assert(MediaField.previewable?(value), value)
  end

  test "loads nothing typed that a record refuses" do
    for value <- [
          "javascript:alert(1)",
          "http://x",
          "//evil.com/x.png",
          "data:image/png;base64,AAAA",
          "https://",
          "/a b.png",
          ~s(/a".png),
          "",
          nil
        ],
        do: refute(MediaField.previewable?(value), inspect(value))
  end

  describe "the preview" do
    defp preview(value) do
      MediaField
      |> render_component(
        id: "cover",
        input_id: "cover-input",
        name: "form[cover]",
        field: "cover",
        form: "#form",
        value: value,
        placeholder: nil,
        disabled: false,
        debounce: nil,
        class: nil,
        library: false,
        select: fn _value -> Phoenix.LiveView.JS.push("pick") end
      )
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#cover-preview img")
      |> LazyHTML.attribute("src")
    end

    test "draws a media picture from its tiny variant, never the original" do
      original = "/uploads/#{@site}/media/covers/harbour.jpg"

      assert [src] = preview(original)
      assert src == Derivatives.url(original, :tiny)
      assert src =~ ~r{\A/uploads/#{@site}/variants/covers/harbour\.jpg/tiny\.webp\z}
      refute src == original
    end

    test "draws an SVG, another path and an https address as they are, and nothing it refuses" do
      for value <- [
            "/uploads/#{@site}/media/brand/logo.svg",
            "/images/logo.png",
            "https://cdn.example.com/a.png"
          ],
          do: assert(preview(value) == [value], value)

      for value <- ["javascript:alert(1)", "//evil.com/x.png", ""],
          do: assert(preview(value) == [], inspect(value))
    end
  end
end
