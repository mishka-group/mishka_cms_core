# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.UIAdapters.AdminCodeCompletionsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaCmsCoreWeb.UIAdapters.Admin

  @completions [
    %{label: "input", type: "variable", detail: "map", info: "What the step was handed."},
    %{label: "json.encode", type: "function", detail: "(value)", info: "A value as JSON."}
  ]

  defp box(extra) do
    html = render_component(&Admin.textarea/1, name: "form[code]", id: "form_code", extra: extra)

    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[phx-hook=PbCodeEditor]")
  end

  test "a code field's completions reach the box as JSON the hook reads" do
    [completions] =
      %{code: "lua", completions: @completions}
      |> box()
      |> LazyHTML.attribute("data-completions")

    labels = completions |> Jason.decode!() |> Enum.map(& &1["label"])

    assert labels == ["input", "json.encode"]
  end

  test "a code field with no completions carries no attribute" do
    assert %{code: "lua"} |> box() |> LazyHTML.attribute("data-completions") == []
  end
end
