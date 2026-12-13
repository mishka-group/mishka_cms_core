# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Picture do
  @moduledoc """
  An `<img>` for a media picture, written from its named variants
  (`MishkaCmsCore.Runtime.Media.Derivatives.attributes/2`): `src`, `srcset` with the true width of
  each file, `sizes`, and the picture's `width` and `height`, so the browser picks a size and keeps
  the space. No template repeats the variant names or their widths.

      <MishkaCmsCore.Runtime.Media.Picture.picture media={@cover} alt="The harbour" sizes="(min-width: 960px) 50vw, 100vw" />

  It loads lazily and decodes off the main thread; a picture above the fold, such as the cover at the
  head of an article, passes `loading="eager"` and `fetchpriority="high"`.

  `media` is a Media row, or a map with `relative_path`, `dimensions` and, for the placeholder,
  `placeholder`. A row with no dimensions gets `src` only; an SVG or an external address gets its
  own address and nothing else; `nil` renders nothing.

  The placeholder (the row's tiny WebP) is drawn behind the picture while it loads, from a `<style>`
  element carrying the page's CSP nonce, never a `style` attribute, which the CSP refuses. It needs
  `id` and `nonce` (`assigns.csp_nonce`), and is left out without them or when the value is not a
  plain base64 `data:image/` URI.
  """
  use Phoenix.Component

  alias MishkaCmsCore.Runtime.Media.Derivatives

  @placeholder ~r/\Adata:image\/(?:webp|png|jpeg|gif|avif);base64,[A-Za-z0-9+\/]+={0,2}\z/

  @id ~r/\A[A-Za-z][A-Za-z0-9_-]*\z/

  attr :media, :map, required: true, doc: "a Media row, or `%{relative_path:, dimensions:}`"
  attr :alt, :string, required: true
  attr :sizes, :string, default: "100vw", doc: "the `sizes` the browser picks a file by"
  attr :id, :string, default: nil, doc: "needed only for the placeholder"

  attr :nonce, :string,
    default: nil,
    doc: "the page's `csp_nonce`; needed only for the placeholder"

  attr :loading, :string,
    default: "lazy",
    doc: "`\"eager\"` for a picture above the fold, with `fetchpriority=\"high\"`"

  attr :decoding, :string, default: "async"

  attr :rest, :global, include: ~w(fetchpriority)

  @doc "The `<img>` of `media`, see the moduledoc."
  def picture(assigns) do
    assigns =
      assigns
      |> assign(:img, img(assigns.media, assigns.sizes))
      |> assign(:background, background(assigns))

    ~H"""
    <style :if={@background} nonce={@nonce}>
      <%= @background %>
    </style>
    <img
      :if={@img}
      id={@id}
      alt={@alt}
      loading={@loading}
      decoding={@decoding}
      {@img}
      {@rest}
    />
    """
  end

  defp img(%{} = media, sizes) do
    case Derivatives.attributes(media, sizes: sizes) do
      %{"src" => src} = attributes when is_binary(src) and src != "" -> attributes
      _no_address -> nil
    end
  end

  defp img(_none, _sizes), do: nil

  defp background(%{id: id, nonce: nonce, media: %{} = media})
       when is_binary(id) and is_binary(nonce) do
    with placeholder when is_binary(placeholder) <- Map.get(media, :placeholder),
         true <- Regex.match?(@placeholder, placeholder),
         true <- Regex.match?(@id, id) do
      "##{id}{background:url(#{placeholder}) center/cover no-repeat}"
    else
      _none -> nil
    end
  end

  defp background(_assigns), do: nil
end
