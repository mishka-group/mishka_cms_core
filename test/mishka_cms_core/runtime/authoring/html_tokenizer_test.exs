# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.HtmlTokenizerTest do
  @moduledoc """
  The tokens `HtmlTokenizer.build_tokenize/1` reads from Phoenix's tokenizer. The tokenizer is
  internal to phoenix_live_view and changed its continuation and `finalize` in 1.2.17, so these
  pin what the editor's tree is built from for each state it carries between EEx chunks: text,
  `<style>`, `<script>`, a comment, and curly interpolation.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.Authoring.HtmlTokenizer
  alias MishkaCmsCore.Runtime.Authoring.Tree

  describe "build_tokenize/1" do
    test "text alone is one text token" do
      assert {:ok, [{:text, "hello world", _}]} = HtmlTokenizer.build_tokenize("hello world")
    end

    test "leading and trailing HTML whitespace is dropped, a non-breaking space stays" do
      assert {:ok, [{:tag_block, "p", [], [{:text, "a", _}], _}]} =
               HtmlTokenizer.build_tokenize("  \n<p>a</p>\n  ")

      assert {:ok, [{:text, " ", _}, {:tag_block, "p", [], [{:text, "a", _}], _}]} =
               HtmlTokenizer.build_tokenize(" <p>a</p>")
    end

    test "a style keeps its braces as text" do
      assert {:ok, [{:tag_block, "style", [], [{:text, ".a { color: red; }", _}], _}]} =
               HtmlTokenizer.build_tokenize("<style>.a { color: red; }</style>")
    end

    test "a style carries on after an EEx tag inside it" do
      assert {:ok,
              [
                {:tag_block, "style", [],
                 [{:text, ".a { color: ", _}, {:eex, "@c", _}, {:text, "; }", _}], _}
              ]} = HtmlTokenizer.build_tokenize("<style>.a { color: <%= @c %>; }</style>")
    end

    test "a script keeps its braces as text, and curly interpolation is back after it" do
      assert {:ok, [{:tag_block, "script", [], [{:text, "if (a) { b() }", _}], _}]} =
               HtmlTokenizer.build_tokenize("<script>if (a) { b() }</script>")

      assert {:ok,
              [
                {:tag_block, "script", [],
                 [{:text, "let x = ", _}, {:eex, "@x", _}, {:text, ";", _}], _},
                {:tag_block, "p", [], [{:body_expr, "@y", _}], _}
              ]} = HtmlTokenizer.build_tokenize("<script>let x = <%= @x %>;</script><p>{@y}</p>")
    end

    test "an HTML comment is its own node" do
      assert {:ok, [{:html_comment, [{:text, "<!-- note -->", _}]}]} =
               HtmlTokenizer.build_tokenize("<!-- note -->")
    end

    test "a comment with an EEx tag inside it spans the chunks, and the text after it is apart" do
      assert {:ok,
              [
                {:tag_block, "div", [],
                 [
                   {:html_comment,
                    [{:text, "<!-- a ", _}, {:eex, "@x", _}, {:text, " b -->", _}]},
                   {:text, " after", _}
                 ], _}
              ]} = HtmlTokenizer.build_tokenize("<div><!-- a <%= @x %> b --> after</div>")
    end

    test "curly interpolation is a body expression" do
      assert {:ok,
              [
                {:tag_block, "p", [],
                 [{:body_expr, "@name", _}, {:text, " and ", _}, {:body_expr, "1 + 1", _}], _}
              ]} = HtmlTokenizer.build_tokenize("<p>{@name} and {1 + 1}</p>")
    end

    test "phx-no-curly-interpolation keeps braces as text inside its tag only" do
      assert {:ok,
              [
                {:tag_block, "p", [{"phx-no-curly-interpolation", nil, _}],
                 [{:text, "{@name}", _}], _},
                {:tag_block, "p", [], [{:body_expr, "@x", _}], _}
              ]} =
               HtmlTokenizer.build_tokenize(
                 "<p phx-no-curly-interpolation>{@name}</p><p>{@x}</p>"
               )
    end

    test "an EEx tag left open is reported at its line and column" do
      assert {:error, 1, 6, "expected closing '%>' for EEx expression"} =
               HtmlTokenizer.build_tokenize("<div><%= foo")
    end
  end

  describe "Tree.parse/1 on a source the tokenizer refuses" do
    test "a comment left open is refused at its opening" do
      assert {:error, %{line: 1, column: 9, message: message}} = Tree.parse("<p>a</p><!-- open")
      assert message =~ "-->"
    end

    test "a comment left open across an EEx tag is refused at its opening" do
      assert {:error, %{line: 2, column: 3}} = Tree.parse("<p>a</p>\n  <!-- a <%= @x %> b")
    end
  end
end
