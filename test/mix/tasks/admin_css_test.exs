# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.AdminCssTest do
  use ExUnit.Case, async: false

  @moduletag :integration
  @moduletag :tmp_dir

  @assets Path.expand("../../../priv/admin_assets", __DIR__)
  @generic ~w(-apple-system system-ui ui-sans-serif ui-serif ui-monospace sans-serif serif monospace)

  # The stylesheet Tailwind makes of the core's own sources, and `more`.
  defp built(dir, more) do
    input = Path.join(dir, "in.css")
    output = Path.join(dir, "out.css")

    File.write!(input, """
    @import "tailwindcss" source(none);
    @source "#{Path.expand("../../../lib", __DIR__)}/**/*.{ex,heex,eex}";
    #{more}
    """)

    args = ["--input=#{input}", "--output=#{output}"]
    assert 0 = Tailwind.install_and_run(:mishka_cms_core_css, args)
    File.read!(output)
  end

  test "the core's own sources compile no rule for a picture they only mention", %{tmp_dir: dir} do
    css = built(dir, "")

    assert css =~ "flex"
    refute css =~ "hero.jpg"
    refute css =~ "a\\.png"
  end

  defp all(regex, text), do: regex |> Regex.scan(text, capture: :all_but_first) |> List.flatten()

  defp declared,
    do: all(~r/font-family: '([^']+)'/, File.read!(Path.join(@assets, "fonts/fonts.css")))

  # The first of a list is the font that is wanted; the system's own come after it.
  defp families(css) do
    ~r/font-family:\s*([^,;}]+)/
    |> all(css)
    |> Enum.map(&(&1 |> String.trim() |> String.trim("'") |> String.trim("\"")))
    |> Enum.reject(&(&1 in @generic or &1 =~ ~r/^(var\(|--theme|inherit)/))
    |> Enum.uniq()
  end

  test "every font family the admin's stylesheet names is declared", %{tmp_dir: dir} do
    named = dir |> built(File.read!(Path.join(@assets, "admin.css"))) |> families()

    assert "JetBrains Mono" in named and "Space Grotesk" in named
    assert named -- declared() == []
  end

  test "every font file is one fonts.css loads, and the licence is beside them" do
    fonts = Path.join(@assets, "fonts")

    loaded =
      ~r/url\(\/fonts\/([^)]+)\)/ |> all(File.read!(Path.join(fonts, "fonts.css"))) |> Enum.uniq()

    assert Enum.sort(loaded) ==
             fonts |> File.ls!() |> Enum.filter(&(&1 =~ ".woff2")) |> Enum.sort()

    licence = File.read!(Path.join(fonts, "OFL.txt"))
    assert licence =~ "SIL OPEN FONT LICENSE Version 1.1"
    for family <- Enum.uniq(declared()), do: assert(licence =~ family)
  end
end
