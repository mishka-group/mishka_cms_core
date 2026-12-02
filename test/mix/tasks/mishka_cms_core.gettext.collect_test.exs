# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.MishkaCmsCore.Gettext.CollectTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.MishkaCmsCore.Gettext.Collect

  defp message(msgid, references, opts \\ []) do
    %Expo.Message.Singular{
      msgid: [msgid],
      msgctxt: opts[:msgctxt] && [opts[:msgctxt]],
      references: Enum.map(references, &[&1]),
      flags: [["elixir-autogen", "elixir-format"]]
    }
  end

  defp template(messages), do: %Expo.Messages{headers: [""], messages: messages}

  defp ids(%Expo.Messages{messages: messages}),
    do: Enum.map(messages, &IO.iodata_to_binary(&1.msgid))

  defp references_of(%Expo.Messages{messages: messages}, msgid) do
    messages
    |> Enum.find(&(IO.iodata_to_binary(&1.msgid) == msgid))
    |> Map.fetch!(:references)
    |> List.flatten()
  end

  test "adds a package's words after the site's own, sorted" do
    site = template([message("Home", [{"lib/my_app_web/home.ex", 3}])])

    merged =
      Collect.merge(site, [
        message("Order", [{"deps/my_shop/lib/order.ex", 9}]),
        message("Cart", [{"deps/my_shop/lib/cart.ex", 2}])
      ])

    assert ids(merged) == ["Home", "Cart", "Order"]
  end

  test "a word the site marks too stays the site's, as mix gettext.extract writes it" do
    site = template([message("Save", [{"lib/my_app_web/form.ex", 5}])])

    merged = Collect.merge(site, [message("Save", [{"deps/mishka_blog/lib/post.ex", 7}])])

    assert ids(merged) == ["Save"]
    assert references_of(merged, "Save") == [{"lib/my_app_web/form.ex", 5}]
  end

  test "a word of a package the site removed goes, the site's own words stay" do
    site =
      template([
        message("Home", [{"lib/my_app_web/home.ex", 3}]),
        message("Refund", [{"deps/my_shop/lib/refund.ex", 4}]),
        message("Save", [{"deps/my_shop/lib/form.ex", 1}, {"lib/my_app_web/form.ex", 5}])
      ])

    merged = Collect.merge(site, [])

    assert ids(merged) == ["Home", "Save"]
    assert references_of(merged, "Save") == [{"lib/my_app_web/form.ex", 5}]
  end

  test "a package's moved word replaces its old references" do
    site = template([message("Order", [{"deps/my_shop/lib/order.ex", 9}])])

    merged = Collect.merge(site, [message("Order", [{"deps/my_shop/lib/order.ex", 40}])])

    assert references_of(merged, "Order") == [{"deps/my_shop/lib/order.ex", 40}]
  end

  test "two packages marking the same word make one message" do
    merged =
      Collect.merge(template([]), [
        message("Delete", [{"deps/mishka_blog/lib/a.ex", 1}]),
        message("Delete", [{"deps/mishka_document/lib/b.ex", 2}])
      ])

    assert ids(merged) == ["Delete"]

    assert references_of(merged, "Delete") == [
             {"deps/mishka_blog/lib/a.ex", 1},
             {"deps/mishka_document/lib/b.ex", 2}
           ]
  end

  test "a word written by hand, with no reference, stays" do
    site = template([message("Dynamic label", [])])

    assert ids(Collect.merge(site, [])) == ["Dynamic label"]
  end

  test "the same words in another context are another message" do
    merged =
      Collect.merge(template([message("Open", [{"lib/a.ex", 1}])]), [
        message("Open", [{"deps/x/lib/b.ex", 1}], msgctxt: "door")
      ])

    assert length(merged.messages) == 2
  end

  test "a second run with the same words changes nothing" do
    collected = [message("Order", [{"deps/my_shop/lib/order.ex", 9}])]
    once = Collect.merge(template([message("Home", [{"lib/home.ex", 1}])]), collected)

    assert Collect.merge(once, collected) == once
  end

  test "refuses to run without the site's backend" do
    assert_raise Mix.Error, ~r/gettext_backend/, fn ->
      Collect.collect([], MishkaCmsCore.Gettext)
    end
  end
end
