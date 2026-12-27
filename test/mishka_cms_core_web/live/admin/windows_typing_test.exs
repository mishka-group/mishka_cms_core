# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.WindowsTypingTest do
  @moduledoc """
  Escape and the close button of every kind of admin window first send what the focused field still
  waits to send, then ask the page to close.
  """
  use ExUnit.Case, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.CoreComponents
  alias MishkaCmsCoreWeb.Live.Admin.Components.DetailModal
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.UIAdapters.Tailwind

  defp draw(:modal) do
    assigns = %{request: Windows.ask_close("box", :modal)}

    rendered_to_string(~H"""
    <CoreComponents.modal id="box" request_close={@request}>
      <input name="name" />
    </CoreComponents.modal>
    """)
  end

  defp draw(:details) do
    assigns = %{request: Windows.ask_close("box", :modal)}

    rendered_to_string(~H"""
    <DetailModal.shell
      id="box"
      icon="hero-map-pin"
      title="A site"
      active_tab="one"
      tab_event="tab"
      request_close={@request}
    >
      <input name="name" />
    </DetailModal.shell>
    """)
  end

  defp draw(:window) do
    assigns = %{request: Windows.ask_close("box")}

    rendered_to_string(~H"""
    <Tailwind.window id="box" title="A price" request_close={@request}>
      <input name="name" />
    </Tailwind.window>
    """)
  end

  defp draw(:drawer) do
    assigns = %{}

    rendered_to_string(~H"""
    <Windows.drawer id="box" title="A price"><input name="name" /></Windows.drawer>
    """)
  end

  # Every command of the window that asks the page to close it.
  defp closing(html, attribute) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("[#{attribute}*=close_window]")
    |> LazyHTML.attribute(attribute)
    |> Enum.map(&JSON.decode!/1)
  end

  for kind <- [:modal, :details, :window, :drawer], way <- ["phx-window-keydown", "phx-click"] do
    test "a #{kind} sends the typing before it asks to close (#{way})" do
      commands = unquote(kind) |> draw() |> closing(unquote(way))
      assert commands != []

      for command <- commands do
        assert ["push", %{"event" => "close_window"}] = List.last(command)

        assert ["dispatch", %{"event" => "blur", "bubbles" => false, "to" => field}] =
                 Enum.find(command, &match?(["dispatch", %{"to" => "#box :is(input" <> _}], &1))

        assert String.ends_with?(field, ":focus")

        assert ["dispatch", %{"event" => "focusout", "to" => "#box [contenteditable]:focus"}] in command
      end
    end
  end
end
