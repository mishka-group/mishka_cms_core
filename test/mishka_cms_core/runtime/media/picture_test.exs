# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.PictureTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.Media.Picture.picture/1`: the `<img>` a media picture is drawn with, from
  its named variants, and its placeholder under the page's CSP nonce.
  """
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias MishkaCmsCore.Runtime.Media.{Derivatives, Picture}

  @site "0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11"
  @path "/uploads/#{@site}/media/news/a.jpg"
  @placeholder "data:image/webp;base64,UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoQAAwAAsBMJaQAA3AA/vgfgAA="

  defp render(media, opts \\ []) do
    assigns = %{
      media: media,
      id: opts[:id],
      nonce: opts[:nonce],
      sizes: Keyword.get(opts, :sizes, "100vw")
    }

    rendered_to_string(~H"""
    <Picture.picture
      media={@media}
      alt="A harbour"
      id={@id}
      nonce={@nonce}
      sizes={@sizes}
      class="w-full"
    />
    """)
  end

  defp img(html) do
    [tag] = Regex.run(~r/<img[^>]*>/, html)
    Map.new(Regex.scan(~r/([a-z-]+)="([^"]*)"/, tag, capture: :all_but_first), &List.to_tuple/1)
  end

  test "writes src, srcset with the true widths, sizes, width and height" do
    attrs =
      img(
        render(%{relative_path: @path, dimensions: %{width: 4000, height: 3000}}, sizes: "50vw")
      )

    assert attrs["src"] == Derivatives.url(@path, :medium)

    assert attrs["srcset"] ==
             "#{Derivatives.url(@path, :small)} 480w, #{Derivatives.url(@path, :medium)} 960w, " <>
               "#{Derivatives.url(@path, :large)} 1920w"

    assert %{"sizes" => "50vw", "width" => "4000", "height" => "3000", "alt" => "A harbour"} =
             attrs

    assert %{"loading" => "lazy", "decoding" => "async", "class" => "w-full"} = attrs
  end

  test "a picture above the fold may load eagerly, saying so once" do
    assigns = %{path: @path}

    html =
      rendered_to_string(~H"""
      <Picture.picture
        media={%{relative_path: @path, dimensions: %{width: 4000, height: 3000}}}
        alt="A harbour"
        loading="eager"
        decoding="sync"
        fetchpriority="high"
      />
      """)

    [tag] = Regex.run(~r/<img[^>]*>/, html)

    assert Regex.scan(~r/ loading="([^"]*)"/, tag, capture: :all_but_first) == [["eager"]]
    assert Regex.scan(~r/ decoding="([^"]*)"/, tag, capture: :all_but_first) == [["sync"]]
    assert %{"fetchpriority" => "high"} = img(html)
  end

  test "a picture narrower than a variant names its own width once" do
    attrs = img(render(%{relative_path: @path, dimensions: %{"width" => 700, "height" => 500}}))

    assert attrs["srcset"] ==
             "#{Derivatives.url(@path, :small)} 480w, #{Derivatives.url(@path, :medium)} 700w"
  end

  test "a row with no dimensions gets src only; an SVG and an external address their own" do
    assert %{"src" => src} = attrs = img(render(%{relative_path: @path, dimensions: %{}}))
    assert src == Derivatives.url(@path, :medium)
    refute Map.has_key?(attrs, "srcset") or Map.has_key?(attrs, "width")

    svg = "/uploads/#{@site}/media/logos/l.svg"

    assert %{"src" => ^svg} =
             attrs = img(render(%{relative_path: svg, dimensions: %{width: 10, height: 10}}))

    refute Map.has_key?(attrs, "srcset")

    assert %{"src" => "https://cdn.example.com/a.jpg"} =
             img(render(%{relative_path: "https://cdn.example.com/a.jpg"}))
  end

  test "a missing row renders nothing, and never raises" do
    refute render(nil) =~ "<img"
    refute render(%{relative_path: nil}) =~ "<img"
  end

  test "the placeholder is a style element under the nonce, never a style attribute" do
    media = %{
      relative_path: @path,
      dimensions: %{width: 800, height: 600},
      placeholder: @placeholder
    }

    html = render(media, id: "cover", nonce: "n0nce")

    assert [[css]] =
             Regex.scan(~r{<style nonce="n0nce">\s*(.*?)\s*</style>}s, html,
               capture: :all_but_first
             )

    assert css == "#cover{background:url(#{@placeholder}) center/cover no-repeat}"

    refute html =~ ~r/<img[^>]*\sstyle=/
    assert img(html)["id"] == "cover"
  end

  test "no placeholder without an id and a nonce, or for a value that is not a plain data URI" do
    media = %{
      relative_path: @path,
      dimensions: %{width: 800, height: 600},
      placeholder: @placeholder
    }

    refute render(media, id: "cover") =~ "<style"
    refute render(media, nonce: "n0nce") =~ "<style"

    for bad <- [
          "data:image/webp;base64,AAAA) } body{display:none",
          ~s(data:image/webp;base64,AA"AA),
          "https://evil.example/x.webp",
          "data:text/html;base64,PHNjcmlwdD4="
        ] do
      refute render(%{media | placeholder: bad}, id: "cover", nonce: "n") =~ "<style", bad
    end

    refute render(media, id: "x}{body", nonce: "n") =~ "<style"
  end
end
