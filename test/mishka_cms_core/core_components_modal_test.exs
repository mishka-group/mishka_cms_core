# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.CoreComponentsModalTest do
  @moduledoc """
  Where the focus goes as a modal opens and closes: `show_modal/2` marks what had it, and
  `hide_modal/2` gives it back there, so closing one (a discarded edit included) never leaves the
  keyboard on the page's body.
  """

  use ExUnit.Case, async: true

  import MishkaCmsCore.CoreComponents, only: [hide_modal: 1, show_modal: 1]

  @opener ~s([data-opened-modal="user-modal"])

  test "opening marks the one element that has the focus, before the modal takes it" do
    ops = show_modal("user-modal").ops

    forget = at(ops, ["remove_attr", %{attr: "data-opened-modal", to: @opener}])
    mark = at(ops, ["set_attr", %{attr: ["data-opened-modal", "user-modal"], to: ":focus"}])
    into = at(ops, ["focus", %{to: "#user-modal-container"}])

    assert forget < mark and mark < into
  end

  test "closing gives the focus back to the marked element, and forgets it" do
    ops = hide_modal("user-modal").ops

    back = at(ops, ["focus", %{to: @opener}])
    forget = at(ops, ["remove_attr", %{attr: "data-opened-modal", to: @opener}])

    assert back < forget
  end

  test "closing a modal that is not open moves the focus nowhere of its own" do
    focused = for ["focus", %{to: to}] <- hide_modal("other").ops, do: to
    assert focused == [~s([data-opened-modal="other"])]
  end

  defp at(ops, op), do: Enum.find_index(ops, &(&1 == op)) || flunk("no #{inspect(op)}")
end
