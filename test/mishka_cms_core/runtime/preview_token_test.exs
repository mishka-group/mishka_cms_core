# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.PreviewTokenTest do
  @moduledoc """
  A preview token opens a page, layout or error page, or a draft of one, to anybody who has it, so
  it is sensitive wherever it is held or asked for: an agent's answer and its `fields` leave out
  every sensitive attribute, and a record's `inspect` redacts it.
  """
  use MishkaCmsCore.DataCase, async: true

  alias MishkaCmsCore.Runtime.{ErrorPage, ErrorPageDraft, Layout, LayoutDraft, Page, PageDraft}

  @resources [Page, PageDraft, Layout, LayoutDraft, ErrorPage, ErrorPageDraft]

  test "the attribute and every argument that takes it are sensitive" do
    for resource <- @resources do
      assert %{sensitive?: true} = Ash.Resource.Info.attribute(resource, :preview_token),
             "#{inspect(resource)}.preview_token"

      arguments =
        for action <- Ash.Resource.Info.actions(resource),
            %{name: :preview_token} = argument <- Map.get(action, :arguments, []),
            do: {action.name, argument.sensitive?}

      assert arguments != [], "#{inspect(resource)} reads by no preview token"
      assert Enum.all?(arguments, &elem(&1, 1)), "#{inspect(resource)}: #{inspect(arguments)}"
    end
  end

  test "a page's inspect does not show its token" do
    page = create_page!()

    assert byte_size(page.preview_token) > 0
    refute inspect(page) =~ page.preview_token
  end
end
