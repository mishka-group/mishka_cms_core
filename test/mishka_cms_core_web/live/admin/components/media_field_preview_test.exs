# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.MediaFieldPreviewTest do
  @moduledoc """
  The media field's preview loads only an address a record would keep (`MediaField.previewable?/1`):
  a path of the site or an `https://` address with a host. What is typed and refused is never asked
  for by the admin's browser, so a refused `javascript:` or `http://` address draws the placeholder
  icon and no image (and no Content-Security-Policy refusal in the console).
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCoreWeb.Live.Admin.Components.MediaField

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
end
