# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Admin.ScrollbarTest do
  @moduledoc """
  The admin's scrolling surfaces show the admin's thin bar (`scroll-thin`, declared in
  `priv/admin_assets/admin.css`) instead of hiding it: the main area, the sidebar, menus, modal
  bodies and version history. A strip that scrolls sideways (tabs, pills) may still hide its bar;
  a surface that scrolls up and down may not.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaCmsCoreWeb.Templates.CardChrome

  @hidden "[scrollbar-width:none]"

  test "a modal body scrolls with the thin bar the admin stylesheet declares, shown on hover" do
    html = render_component(&CardChrome.modal_body/1, inner_block: [])
    css = File.read!("priv/admin_assets/admin.css")

    assert html =~ "scroll-thin"
    refute html =~ @hidden
    assert css =~ "@utility scroll-thin"
    assert css =~ "scrollbar-width: thin"
    assert css =~ ~r/&:hover,\s*&:focus-within\s*\{\s*scrollbar-color: var\(--scroll-thumb/
  end

  test "no surface of the code that scrolls up and down hides its bar" do
    hiding =
      for file <- Path.wildcard("lib/**/*.{ex,heex}"),
          classes <- class_lists(File.read!(file)),
          prefix <- vertical_prefixes(classes),
          (prefix <> @hidden) in classes,
          uniq: true,
          do: "#{file}: #{prefix}overflow-y-auto"

    assert hiding == [], "hides a vertical bar:\n" <> Enum.join(hiding, "\n")
  end

  defp class_lists(source) do
    ~r/"([^"\n]*overflow-(?:y-)?auto[^"\n]*)"/
    |> Regex.scan(source, capture: :all_but_first)
    |> Enum.map(fn [classes] -> String.split(classes) end)
  end

  defp vertical_prefixes(classes) do
    for class <- classes,
        [_whole, prefix] <- [Regex.run(~r/^(.*?)overflow-(?:y-)?auto$/, class)],
        do: prefix
  end
end
