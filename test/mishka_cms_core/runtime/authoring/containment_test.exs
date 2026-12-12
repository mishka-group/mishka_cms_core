# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.ContainmentTest do
  @moduledoc """
  The drop rules. Every case the React `containment.js` suite asserted is here, plus the pairwise
  content-model rules it never had — a `<ul>` that only takes `<li>`, a `<tr>` that only takes cells
  — and the slot rules for components.

  These run on the server, which is the point: the browser hint can be wrong or tampered with, and
  the answer that decides whether the tree mutates is this one.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text
  import Phoenix.Component, only: [sigil_H: 2, form: 1, link: 1, focus_wrap: 1]
  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  import MishkaCmsCore.CoreComponents,
    only: [
      input: 1,
      button: 1,
      icon: 1,
      select_chevron: 1,
      header: 1,
      table: 1,
      list: 1,
      flash: 1,
      tip: 1,
      roadmap_notice: 1,
      modal: 1,
      create_menu: 1,
      site_cell: 1
    ]

  alias MishkaCmsCore.Runtime.Authoring.Containment
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.Node
  alias MishkaCmsCore.Test.Factory
  alias MishkaCmsCore.Test.KitBundles

  # The real Chelekom form rows, and a renamed pair only their markup marks as forms; and the rows
  # two of the describes below draw with. One read of the bundle for the module, since the rows are
  # only read.
  setup_all do
    form = ~w(chelekom-card chelekom-form-wrapper chelekom-simple-form)
    element = ~w(chelekom-navbar chelekom-h1 chelekom-card chelekom-footer)
    table = ~w(chelekom-table chelekom-tr chelekom-td chelekom-card)

    by_name =
      (form ++ element ++ table)
      |> Enum.uniq()
      |> Factory.chelekom_rows()
      |> Map.new(&{&1.name, &1})

    rows = fn names -> Enum.map(names, &Map.fetch!(by_name, &1)) end

    {:ok,
     kit: rows.(form) ++ Factory.renamed_form_pair(rows.(form)),
     element_kit: rows.(element),
     table_kit: rows.(table)}
  end

  defp tree_of(heex), do: Tree.parse!(heex)

  # Each template and example of `rows` that `Containment.misplaced/2` refuses, by name and place.
  defp refused(rows, palette) do
    for row <- rows,
        {source, at} <- Enum.with_index([row["template"] | row["examples"]]),
        misplaced = Containment.misplaced(tree_of(source), components: palette),
        do: {row["name"], at, misplaced}
  end

  defp find(tree, tag), do: Enum.find(Tree.walk(tree), &(&1.tag == tag))
  defp block, do: Node.new(:tag, tag: "div")
  defp inline, do: Node.new(:tag, tag: "span")
  defp text, do: Node.new(:text, text: "hello")
  defp footer, do: Node.new(:tag, tag: "footer")

  defp component(name, inner \\ ""),
    do: ~s(<.component component_name="#{name}" site="Global">#{inner}</.component>)

  defp named(tree, name), do: Enum.find(Tree.walk(tree), &(Node.component_name(&1) == name))

  describe "accepts_children?/1 — ported from containment.js" do
    test "void elements reject children" do
      for tag <- Containment.void_tags() do
        refute Containment.accepts_children?(tag), "#{tag} should be void"
      end
    end

    test "phrasing-only elements can still hold children — just not block ones" do
      for tag <- ~w(span p h1 button pre label code) do
        assert Containment.accepts_children?(tag)
        assert Containment.phrasing_only?(tag)
      end
    end

    # HTML's `<a>` IS TRANSPARENT: it holds whatever its parent may hold. A card that is one link
    # around a heading and a paragraph is valid in a `<div>`, and the same `<p>` inside an `<a>`
    # inside a `<p>` is not.
    test "a link is neither phrasing-only nor a block: it is transparent" do
      assert Containment.accepts_children?("a")
      refute Containment.phrasing_only?("a")
      assert Containment.transparent?("a")
      assert Containment.transparent?("A")

      for tag <- ~w(span p div section button) do
        refute Containment.transparent?(tag)
      end
    end

    test "flow containers are not phrasing-only" do
      for tag <- ~w(div section article li td) do
        refute Containment.phrasing_only?(tag)
      end
    end

    test "flow containers accept children" do
      for tag <- ~w(div section article main aside nav form li td) do
        assert Containment.accepts_children?(tag)
      end
    end

    test "components and slots are permissive at this level" do
      assert Containment.accepts_children?(".card")
      assert Containment.accepts_children?(":item")
      assert Containment.accepts_children?(nil)
    end

    test "the check is case-insensitive" do
      refute Containment.accepts_children?("BR")
      refute Containment.accepts_children?("IMG")
    end
  end

  describe "can_drop?/4 — roots and voids" do
    test "the root always accepts" do
      assert Containment.can_drop?(tree_of("<div></div>"), block(), :root) == :ok
    end

    test "a void element refuses everything" do
      tree = tree_of(~s(<img src="a.png">))
      img = find(tree, "img")

      assert {:error, message} = Containment.can_drop?(tree, block(), img.id)
      assert unmarked(message) =~ "cannot contain"
      assert {:error, _msg} = Containment.can_drop?(tree, text(), img.id)
    end

    test "a text node is never a drop target" do
      tree = tree_of("<p>words</p>")
      node = Enum.find(Tree.walk(tree), &(&1.kind == :text))

      assert {:error, message} = Containment.can_drop?(tree, block(), node.id)
      assert unmarked(message) =~ "text only"
    end

    test "a missing target is refused rather than crashing" do
      assert {:error, message} =
               Containment.can_drop?(tree_of("<div></div>"), block(), "nzzzzzzzz")

      assert unmarked(message) =~ "no longer exists"
    end
  end

  describe "can_drop?/4 — phrasing content" do
    test "a phrasing-only element refuses a block child" do
      tree = tree_of("<span></span>")
      span = find(tree, "span")

      assert {:error, message} = Containment.can_drop?(tree, block(), span.id)
      assert unmarked(message) =~ "text and inline"
    end

    test "a phrasing-only element accepts text" do
      tree = tree_of("<span></span>")
      span = find(tree, "span")

      assert Containment.can_drop?(tree, text(), span.id) == :ok
    end

    test "a heading accepts an inline element" do
      tree = tree_of("<h1></h1>")
      h1 = find(tree, "h1")

      assert Containment.can_drop?(tree, inline(), h1.id) == :ok
    end

    test "a paragraph refuses a nested div" do
      tree = tree_of("<p></p>")
      p = find(tree, "p")

      assert {:error, _message} = Containment.can_drop?(tree, block(), p.id)
    end

    # A PARAGRAPH IS NOT INLINE BECAUSE IT HOLDS INLINE CONTENT. Reading the phrasing list both ways
    # put a Paragraph clicked in with a heading selected inside the heading.
    test "a heading, a paragraph and an inline tag refuse the text blocks" do
      tree = tree_of(~s(<div><h1>Title</h1><p>Copy</p><span>x</span></div>))

      for host <- ~w(h1 p span), arriving <- ~w(p h2 pre figcaption) do
        target = find(tree, host)

        assert {:error, message} =
                 Containment.can_drop?(tree, Node.new(:tag, tag: arriving), target.id),
               "<#{arriving}> must not go inside <#{host}>"

        assert unmarked(message) =~ "text and inline"
      end
    end

    test "while a text block still takes inline content, and a box still takes a text block" do
      tree = tree_of(~s(<div><h1>Title</h1></div>))

      assert Containment.can_drop?(tree, inline(), find(tree, "h1").id) == :ok
      assert Containment.can_drop?(tree, Node.new(:tag, tag: "p"), find(tree, "div").id) == :ok
    end

    test "a wrapper cannot be put around a paragraph in an inline tag either" do
      assert {:error, _message} = Containment.can_hold?(Node.new(:tag, tag: "p"), "span")
      assert Containment.can_hold?(Node.new(:tag, tag: "p"), "div") == :ok
    end
  end

  describe "can_drop?/4 — a link holds what its parent holds" do
    test "a link in a box takes the text blocks and the boxes a box takes" do
      tree = tree_of(~s(<div><a href="/">Go</a></div>))
      link = find(tree, "a")

      for arriving <- ~w(p h2 pre figcaption div section) do
        assert Containment.can_drop?(tree, Node.new(:tag, tag: arriving), link.id) == :ok,
               "<#{arriving}> may go inside an <a> inside a <div>"
      end
    end

    test "and at the top of a page, which is a body" do
      tree = tree_of(~s(<a href="/">Go</a>))

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "p"), find(tree, "a").id) == :ok
    end

    test "a link in a paragraph, a heading or an inline tag takes inline content only" do
      for host <- ~w(p h1 span) do
        tree = tree_of(~s(<div><#{host}><a href="/">Go</a></#{host}></div>))
        link = find(tree, "a")

        assert {:error, message} =
                 Containment.can_drop?(tree, Node.new(:tag, tag: "p"), link.id),
               "<p> must not go inside an <a> inside a <#{host}>"

        assert unmarked(message) =~ "sits in a `<#{host}>`"
        assert unmarked(message) =~ "text and inline"
        assert Containment.can_drop?(tree, inline(), link.id) == :ok
      end
    end

    test "the nearest parent that is not transparent decides, however deep" do
      tree = tree_of(~s(<p><b><a href="/">Go</a></b></p><section><a href="/">Go</a></section>))
      [in_bold, in_section] = Enum.filter(Tree.walk(tree), &(&1.tag == "a"))

      assert {:error, _message} = Containment.can_drop?(tree, block(), in_bold.id)
      assert Containment.can_drop?(tree, block(), in_section.id) == :ok
    end

    test "a link holding a block is a block where it arrives" do
      tree = tree_of(~s(<p>Copy</p><span>x</span><div></div><a href="/"><h2>Card</h2></a>))
      card = find(tree, "a")

      for host <- ~w(p span) do
        assert {:error, message} = Containment.can_drop?(tree, card, find(tree, host).id)
        assert unmarked(message) =~ "text and inline"
      end

      assert Containment.can_drop?(tree, card, find(tree, "div").id) == :ok
    end

    test "while a link holding words is inline wherever it goes" do
      tree = tree_of(~s(<p>Copy</p><a href="/"><em>Go</em></a>))

      assert Containment.can_drop?(tree, find(tree, "a"), find(tree, "p").id) == :ok
    end

    test "an arriving link is read off the tree it comes in" do
      tree = tree_of(~s(<p>Copy</p>))
      arriving = tree_of(~s(<a href="/"><p>Card</p></a>))
      link = Tree.get(arriving, hd(arriving.roots))

      assert {:error, _message} =
               Containment.can_drop?(tree, link, find(tree, "p").id, dragged_tree: arriving)
    end

    test "a link put around a paragraph takes the place the paragraph had" do
      boxed = tree_of(~s(<div><p>hello</p></div>))
      inline = tree_of(~s(<span><p>hello</p></span>))

      assert Containment.can_hold?(find(boxed, "p"), "a", tree: boxed) == :ok
      assert {:error, message} = Containment.can_hold?(find(inline, "p"), "a", tree: inline)
      assert unmarked(message) =~ "sits in a `<span>`"

      # With nothing to say where it lands, the pair alone is asked, and a link takes anything.
      assert Containment.can_hold?(Node.new(:tag, tag: "p"), "a") == :ok
    end

    test "a link holding a block cannot be boxed in an inline tag" do
      tree = tree_of(~s(<div><a href="/"><p>Card</p></a></div>))

      assert {:error, _message} = Containment.can_hold?(find(tree, "a"), "span", tree: tree)
      assert Containment.can_hold?(find(tree, "a"), "div", tree: tree) == :ok
    end

    test "accepts_map/3 gives the same answers" do
      tree = tree_of(~s(<div><a href="/">Go</a></div><p><a href="/">Go</a></p>))
      dragged = Node.new(:tag, tag: "p")
      accepts = Containment.accepts_map(tree, dragged)

      for {id, allowed?} <- accepts do
        assert allowed? == (Containment.can_drop?(tree, dragged, id) == :ok)
      end

      assert [true, false] ==
               tree |> Tree.walk() |> Enum.filter(&(&1.tag == "a")) |> Enum.map(&accepts[&1.id])
    end
  end

  describe "can_drop?/4 — landmarks" do
    test "a footer refuses to go inside a nav, a header or another footer, however deep" do
      tree =
        tree_of(
          ~s(<nav><div class="links"></div></nav><header><div></div></header><footer></footer>)
        )

      for host <- ~w(nav header footer) do
        assert {:error, message} = Containment.can_drop?(tree, footer(), find(tree, host).id)
        assert unmarked(message) =~ "cannot hold a `<footer>`"
      end

      for deep <- Enum.filter(Tree.walk(tree), &(&1.tag == "div")) do
        assert {:error, _message} = Containment.can_drop?(tree, footer(), deep.id)
      end
    end

    test "a main refuses an article, an aside and a nav" do
      tree = tree_of(~s(<article></article><aside></aside><nav></nav><section></section>))
      main = Node.new(:tag, tag: "main")

      for host <- ~w(article aside nav) do
        assert {:error, _message} = Containment.can_drop?(tree, main, find(tree, host).id)
      end

      assert Containment.can_drop?(tree, main, find(tree, "section").id) == :ok
    end

    # "Give this section its own footer" is still one click.
    test "a section, an article and a main still take a footer, and a nav still takes its links" do
      tree = tree_of(~s(<main><section></section><article></article></main><nav></nav>))

      for host <- ~w(main section article) do
        assert Containment.can_drop?(tree, footer(), find(tree, host).id) == :ok
      end

      link = Node.new(:tag, tag: "a")
      assert Containment.can_drop?(tree, link, find(tree, "nav").id) == :ok
    end

    test "a section carrying a footer is held to the footer's rule" do
      tree = tree_of(~s(<header></header>))
      block = tree_of(~s(<section><footer>bye</footer></section>))
      head = Tree.get(block, hd(block.roots))

      assert {:error, _message} =
               Containment.can_drop?(tree, head, find(tree, "header").id, dragged_tree: block)
    end
  end

  # A KIT COMPONENT IS THE ELEMENT ITS MARKUP OPENS WITH. Chelekom's navbar is one `<nav>`, so the
  # footer clicked in while it was selected became the navbar's own content.
  describe "can_drop?/4 — a component read as the element it renders" do
    setup %{element_kit: kit}, do: %{kit: kit}

    test "a navbar refuses a footer, in itself and in its slots", %{kit: kit} do
      tree = tree_of(component("chelekom-navbar", ~s(<:list><a href="/">Home</a></:list>)))
      navbar = named(tree, "chelekom-navbar")
      list = find(tree, ":list")

      assert {:error, message} = Containment.can_drop?(tree, footer(), navbar.id, components: kit)
      assert unmarked(message) =~ "`<nav>` cannot hold a `<footer>`"
      assert {:error, _message} = Containment.can_drop?(tree, footer(), list.id, components: kit)
    end

    test "and a kit footer is a footer on the arriving side too", %{kit: kit} do
      tree = tree_of(component("chelekom-navbar", "<span>x</span>"))
      navbar = named(tree, "chelekom-navbar")
      arriving = tree_of(component("chelekom-footer"))
      kit_footer = Tree.get(arriving, hd(arriving.roots))

      assert {:error, _message} =
               Containment.can_drop?(tree, kit_footer, navbar.id,
                 components: kit,
                 dragged_tree: arriving
               )
    end

    test "a kit heading refuses a paragraph and takes a span", %{kit: kit} do
      tree = tree_of(component("chelekom-h1", "Title"))
      heading = named(tree, "chelekom-h1")

      assert {:error, _message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "p"), heading.id, components: kit)

      assert Containment.can_drop?(tree, inline(), heading.id, components: kit) == :ok
    end

    test "a kit card, which is a box, still takes both", %{kit: kit} do
      tree = tree_of(component("chelekom-card", "<p>x</p>"))
      card = named(tree, "chelekom-card")

      assert Containment.can_drop?(tree, footer(), card.id, components: kit) == :ok

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "p"), card.id, components: kit) ==
               :ok
    end

    test "a component whose markup cannot be read is let through as before" do
      tree = tree_of(~s(<.card>existing</.card>))

      assert Containment.can_drop?(tree, footer(), find(tree, ".card").id, components: []) == :ok
    end

    test "accepts_map/3 gives the same answers from its memo", %{kit: kit} do
      tree =
        tree_of(~s(<main>) <> component("chelekom-navbar", "<span>x</span>") <> ~s(</main>))

      accepts = Containment.accepts_map(tree, footer(), components: kit)

      for {id, allowed?} <- accepts do
        assert allowed? == (Containment.can_drop?(tree, footer(), id, components: kit) == :ok)
      end

      refute accepts[named(tree, "chelekom-navbar").id]
      assert accepts[find(tree, "main").id]
    end
  end

  describe "can_drop?/4 — pairwise structural rules" do
    test "a list accepts only list items" do
      tree = tree_of("<ul></ul>")
      ul = find(tree, "ul")

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "li"), ul.id) == :ok
      assert {:error, message} = Containment.can_drop?(tree, block(), ul.id)
      assert unmarked(message) =~ "`<li>`"
    end

    test "an ordered list behaves like an unordered one" do
      tree = tree_of("<ol></ol>")
      ol = find(tree, "ol")

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "li"), ol.id) == :ok
      assert {:error, _message} = Containment.can_drop?(tree, Node.new(:tag, tag: "p"), ol.id)
    end

    test "a table row accepts only cells" do
      tree = tree_of("<table><tr></tr></table>")
      tr = find(tree, "tr")

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "td"), tr.id) == :ok
      assert Containment.can_drop?(tree, Node.new(:tag, tag: "th"), tr.id) == :ok
      assert {:error, _message} = Containment.can_drop?(tree, block(), tr.id)
    end

    test "a table body accepts only rows" do
      tree = tree_of("<table><tbody></tbody></table>")
      tbody = find(tree, "tbody")

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "tr"), tbody.id) == :ok
      assert {:error, _message} = Containment.can_drop?(tree, Node.new(:tag, tag: "td"), tbody.id)
    end

    test "a select accepts only options and groups" do
      tree = tree_of("<select></select>")
      select = find(tree, "select")

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "option"), select.id) == :ok
      assert Containment.can_drop?(tree, Node.new(:tag, tag: "optgroup"), select.id) == :ok
      assert {:error, _message} = Containment.can_drop?(tree, block(), select.id)
    end

    test "a definition list accepts terms, descriptions and wrappers" do
      tree = tree_of("<dl></dl>")
      dl = find(tree, "dl")

      for tag <- ~w(dt dd div) do
        assert Containment.can_drop?(tree, Node.new(:tag, tag: tag), dl.id) == :ok
      end

      assert {:error, _message} = Containment.can_drop?(tree, Node.new(:tag, tag: "p"), dl.id)
    end

    test "a structural parent still accepts text and expressions" do
      tree = tree_of("<tr></tr>")
      tr = find(tree, "tr")

      assert Containment.can_drop?(tree, text(), tr.id) == :ok
      assert Containment.can_drop?(tree, Node.new(:eex, text: "@cell"), tr.id) == :ok
    end

    test "a component is opaque and passes a structural gate" do
      tree = tree_of("<ul></ul>")
      ul = find(tree, "ul")

      assert Containment.can_drop?(tree, Node.new(:component, tag: ".row"), ul.id) == :ok
    end
  end

  # A browser reads everything up to `</textarea>` as text, so a heading dropped in one is shown as
  # `<h1>…</h1>` on the published page, and the next parse folds it into the textarea's text.
  describe "can_drop?/4 — a raw text element holds text only" do
    @raw_text ~w(textarea title script style)

    test "it refuses an element, and says why" do
      for tag <- @raw_text, arriving <- ~w(h1 span div) do
        tree = tree_of("<div><#{tag}>x</#{tag}></div>")

        assert {:error, message} =
                 Containment.can_drop?(tree, Node.new(:tag, tag: arriving), find(tree, tag).id)

        assert unmarked(message) == "A `<#{tag}>` holds text only.", "#{arriving} in #{tag}"
      end
    end

    test "and a component, a slot and a comment, which a structural gate lets through" do
      tree = tree_of(~s(<form><textarea name="note"></textarea></form>))
      textarea = find(tree, "textarea")

      for arriving <- [
            Node.new(:component, tag: ".row"),
            Node.new(:component, tag: ".input"),
            Node.new(:slot, tag: ":item"),
            Node.new(:html_comment, text: " note ")
          ] do
        assert {:error, message} =
                 Containment.can_drop?(tree, arriving, textarea.id, components: []),
               inspect(arriving)

        assert unmarked(message) == "A `<textarea>` holds text only.", inspect(arriving)
      end
    end

    test "while it takes text and expressions" do
      for tag <- @raw_text do
        tree = tree_of("<div><#{tag}></#{tag}></div>")
        target = find(tree, tag).id

        assert Containment.can_drop?(tree, text(), target) == :ok
        assert Containment.can_drop?(tree, Node.new(:eex, text: "@value"), target) == :ok
        assert Containment.can_drop?(tree, Node.new(:eex_comment, text: " x "), target) == :ok
      end
    end

    test "a wrapper of one takes the same" do
      for tag <- @raw_text do
        assert {:error, message} = Containment.can_hold?(Node.new(:tag, tag: "b"), tag)
        assert "A `<" <> _rest = unmarked(message)
        assert Containment.can_hold?(text(), tag) == :ok
      end
    end

    test "accepts_map/3 gives the same answers" do
      tree = tree_of("<div><textarea></textarea></div>")
      accepts = Containment.accepts_map(tree, inline())

      refute accepts[find(tree, "textarea").id]
      assert accepts[find(tree, "div").id]
    end
  end

  # A parser IGNORES a `<td>` outside a table: the words stay, the cell and everything the editor put
  # on it are gone. Dropped on a page, a kit cell left a layers row with nothing on the canvas to
  # select and a raw `<td>` on the published page.
  describe "can_drop?/4 — a table's own parts" do
    setup %{table_kit: kit}, do: %{kit: kit}

    defp kit_head(name, inner \\ "") do
      tree = tree_of(component(name, inner))
      {Tree.get(tree, hd(tree.roots)), tree}
    end

    test "a cell goes only in a row, a row only in a table or one of its sections" do
      tree = tree_of("<main><div></div><table><tbody><tr></tr></tbody></table></main>")
      td = Node.new(:tag, tag: "td")
      tr = Node.new(:tag, tag: "tr")

      assert Containment.can_drop?(tree, td, find(tree, "tr").id) == :ok
      assert Containment.can_drop?(tree, tr, find(tree, "tbody").id) == :ok
      assert Containment.can_drop?(tree, tr, find(tree, "table").id) == :ok

      for tag <- ~w(main div) do
        assert {:error, message} = Containment.can_drop?(tree, td, find(tree, tag).id)
        assert unmarked(message) == "A `<td>` goes only inside `<tr>` elements."
        assert {:error, _message} = Containment.can_drop?(tree, tr, find(tree, tag).id)
      end

      assert {:error, message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "thead"), find(tree, "div").id)

      assert unmarked(message) =~ "`<table>`"
    end

    test "nor at the top of a page, while a component's own markup may open with one" do
      tree = tree_of("<div></div>")
      td = Node.new(:tag, tag: "td")

      assert {:error, _message} = Containment.can_drop?(tree, td, :root)
      assert Containment.can_drop?(tree, td, :root, fragment?: true) == :ok
      assert Containment.can_drop?(tree, block(), :root) == :ok
    end

    test "a kit cell is the `<td>` its markup opens with", %{kit: kit} do
      tree = tree_of("<main></main>" <> component("chelekom-tr"))
      {cell, cell_tree} = kit_head("chelekom-td", "Cell")
      opts = [components: kit, dragged_tree: cell_tree]

      assert {:error, _message} = Containment.can_drop?(tree, cell, find(tree, "main").id, opts)
      assert {:error, _message} = Containment.can_drop?(tree, cell, :root, opts)
      assert Containment.can_drop?(tree, cell, named(tree, "chelekom-tr").id, opts) == :ok
    end

    test "and a kit table holds its rows in the `<tbody>` its markup renders them in", %{kit: kit} do
      tree = tree_of(component("chelekom-table") <> component("chelekom-card", "<p>x</p>"))
      table = named(tree, "chelekom-table")
      {row, row_tree} = kit_head("chelekom-tr")
      {cell, cell_tree} = kit_head("chelekom-td")

      assert Containment.content_element(table, components: kit) == "tbody"

      assert Containment.can_drop?(tree, row, table.id, components: kit, dragged_tree: row_tree) ==
               :ok

      assert {:error, _message} =
               Containment.can_drop?(tree, cell, table.id,
                 components: kit,
                 dragged_tree: cell_tree
               )

      assert {:error, _message} =
               Containment.can_drop?(tree, row, named(tree, "chelekom-card").id,
                 components: kit,
                 dragged_tree: row_tree
               )

      assert Containment.can_drop?(tree, block(), named(tree, "chelekom-card").id,
               components: kit
             ) == :ok
    end

    test "accepts_map/3 gives the same answers from its memo", %{kit: kit} do
      tree =
        tree_of(
          "<main>" <>
            component("chelekom-table", component("chelekom-tr")) <> "<tr></tr></main>"
        )

      {cell, cell_tree} = kit_head("chelekom-td")
      opts = [components: kit, dragged_tree: cell_tree]
      accepts = Containment.accepts_map(tree, cell, opts)

      for {id, allowed?} <- accepts do
        assert allowed? == (Containment.can_drop?(tree, cell, id, opts) == :ok)
      end

      assert accepts[named(tree, "chelekom-tr").id]
      assert accepts[find(tree, "tr").id]
      refute accepts[find(tree, "main").id]
      refute accepts[named(tree, "chelekom-table").id]
    end

    test "a cell cannot be put in a box either" do
      assert {:error, _message} = Containment.can_hold?(Node.new(:tag, tag: "td"), "div")
      assert Containment.can_hold?(Node.new(:tag, tag: "td"), "tr") == :ok
    end

    test "the parts' homes, and the elements a component draws", %{kit: kit} do
      assert Containment.table_homes("TD") == ["tr"]
      assert Containment.table_homes("tr") == ~w(table tbody tfoot thead)
      assert Containment.table_homes("li") == nil
      assert Containment.table_homes(nil) == nil

      {cell, _tree} = kit_head("chelekom-td")
      assert Containment.element(cell, components: kit) == "td"
      assert Containment.element(Node.new(:tag, tag: "TR")) == "tr"
      assert Containment.content_element(cell, components: kit) == "td"
      assert Containment.content_element(cell, components: []) == nil
    end
  end

  describe "can_drop?/4 — interactive nesting" do
    test "an anchor refuses another clickable element" do
      tree = tree_of(~s(<a href="#"></a>))
      a = find(tree, "a")

      assert {:error, message} = Containment.can_drop?(tree, Node.new(:tag, tag: "button"), a.id)
      assert unmarked(message) =~ "clickable"
    end

    test "an anchor refuses an inline subtree that merely contains a clickable element" do
      tree = tree_of(~s(<a href="#"></a><span><button>x</button></span>))
      a = find(tree, "a")
      span = find(tree, "span")

      assert {:error, message} = Containment.can_drop?(tree, span, a.id)
      assert unmarked(message) =~ "clickable"
    end

    test "a block subtree with a clickable element in it is refused for the clickable element" do
      tree = tree_of(~s(<a href="#"></a><section><button>x</button></section>))
      a = find(tree, "a")
      section = find(tree, "section")

      assert {:error, message} = Containment.can_drop?(tree, section, a.id)
      assert unmarked(message) =~ "clickable"
    end

    test "a block subtree is refused by the phrasing rule where the link is inline" do
      tree = tree_of(~s(<p><a href="#"></a></p><section><em>x</em></section>))

      assert {:error, message} =
               Containment.can_drop?(tree, find(tree, "section"), find(tree, "a").id)

      assert unmarked(message) =~ "text and inline"
    end

    # NO CLICKABLE ELEMENT ANYWHERE INSIDE A LINK OR A BUTTON, which is HTML's rule for both: a link
    # card holds a `<div>` now, and a button dropped in that `<div>` is still inside the link.
    test "a link and a button refuse a clickable element at any depth" do
      tree = tree_of(~s(<a href="#"><div></div></a><button><span></span></button>))

      assert {:error, message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "button"), find(tree, "div").id)

      assert unmarked(message) =~ "`<a>` cannot contain another clickable element"

      assert {:error, message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "a"), find(tree, "span").id)

      assert unmarked(message) =~ "`<button>` cannot contain another clickable element"
    end

    test "an arriving subtree is read off the tree it comes in" do
      tree = tree_of(~s(<a href="#"></a>))
      arriving = tree_of(~s(<span><button>x</button></span>))
      span = Tree.get(arriving, hd(arriving.roots))

      assert {:error, message} =
               Containment.can_drop?(tree, span, find(tree, "a").id, dragged_tree: arriving)

      assert unmarked(message) =~ "clickable"
    end

    test "while a disclosure still takes a button deep inside it" do
      tree = tree_of(~s(<details><summary>More</summary><div></div></details>))

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "button"), find(tree, "div").id) ==
               :ok
    end

    test "an anchor accepts a subtree with no clickable descendant" do
      tree = tree_of(~s(<a href="#"></a><span><em>x</em></span>))
      a = find(tree, "a")
      span = find(tree, "span")

      assert Containment.can_drop?(tree, span, a.id) == :ok
    end

    test "an anchor accepts plain inline content" do
      tree = tree_of(~s(<a href="#"></a>))
      a = find(tree, "a")

      assert Containment.can_drop?(tree, text(), a.id) == :ok
      assert Containment.can_drop?(tree, inline(), a.id) == :ok
    end
  end

  describe "can_drop?/4 — components and slots" do
    test "a component with declared slots accepts a child" do
      tree = tree_of(~s(<.card />))
      card = find(tree, ".card")
      meta = [%{name: "card", slots: [%{name: "inner_block"}]}]

      assert Containment.can_drop?(tree, block(), card.id, components: meta) == :ok
    end

    test "a component with no declared slots refuses a child" do
      tree = tree_of(~s(<.card />))
      card = find(tree, ".card")
      meta = [%{name: "card", slots: []}]

      assert {:error, message} = Containment.can_drop?(tree, block(), card.id, components: meta)
      assert unmarked(message) =~ "does not declare a slot"
    end

    test "a component that already holds children accepts more" do
      tree = tree_of(~s(<.card>existing</.card>))
      card = find(tree, ".card")

      assert Containment.can_drop?(tree, block(), card.id, components: []) == :ok
    end

    test "metadata with string keys is understood too" do
      tree = tree_of(~s(<.card />))
      card = find(tree, ".card")
      meta = [%{"name" => "card", "slots" => [%{"name" => "inner_block"}]}]

      assert Containment.can_drop?(tree, block(), card.id, components: meta) == :ok
    end

    test "a slot always accepts content" do
      tree = tree_of(~s(<.card><:item /></.card>))
      slot = find(tree, ":item")

      assert Containment.can_drop?(tree, block(), slot.id) == :ok
    end

    test "an unknown component with no children and no metadata is refused" do
      tree = tree_of(~s(<.mystery />))
      mystery = find(tree, ".mystery")

      assert {:error, _message} = Containment.can_drop?(tree, block(), mystery.id, components: [])
    end
  end

  # WHAT THE LAYERS RAIL ASKS WHILE IT RENDERS A ROW, before anything has been picked up. It used to
  # answer this itself, in `Panels.drop_target?/2`, and its reading was strictly narrower than the one
  # below: a component needed a PALETTE ROW to count as a container. So the `<.form>` this editor
  # wraps every loose field in — declared by Phoenix, shipped by no kit — was drawn as a row nothing
  # could be dropped inside, and a field aimed at the middle of it was pushed out beside it instead.
  #
  # These are the three cases where the two used to disagree, plus the two where they always agreed.
  describe "holds_children?/2 — the rail's question" do
    test "a component with no palette row still holds children when Phoenix declares its slot" do
      tree = tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}></.form>))

      assert Containment.holds_children?(find(tree, ".form"), components: [])
    end

    test "a component with no palette row holds children once something is in it" do
      tree = tree_of(~s(<.mystery>existing</.mystery>))

      assert Containment.holds_children?(find(tree, ".mystery"), components: [])
    end

    test "and a slot always holds children, which is what a slot is" do
      tree = tree_of(~s(<.card><:item /></.card>))

      assert Containment.holds_children?(find(tree, ":item"), components: [])
    end

    test "an empty component nothing declares a slot for does not" do
      tree = tree_of(~s(<.mystery />))

      refute Containment.holds_children?(find(tree, ".mystery"), components: [])
    end

    test "nor does a void tag, or anything that is not an element at all" do
      tree = tree_of(~s(<div><img src="a.png" />text</div>))

      assert Containment.holds_children?(find(tree, "div"))
      refute Containment.holds_children?(find(tree, "img"))
      refute Containment.holds_children?(Node.new(:text, text: "hello"))
      refute Containment.holds_children?(nil)
    end
  end

  describe "can_drop?/4 — a CMS-local function component" do
    test "an empty <.form> takes a child, because Phoenix declares its slot" do
      tree = tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}></.form>))
      form = find(tree, ".form")

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "input"), form.id, components: []) ==
               :ok
    end

    test "a dotted tag no module declares is still refused" do
      tree = tree_of(~s(<.mystery />))
      mystery = find(tree, ".mystery")

      assert {:error, _message} = Containment.can_drop?(tree, block(), mystery.id, components: [])
    end
  end

  # A `<.form>` or an `<.input>` dropped in a `<p>` is the form the browser takes out of the
  # paragraph: it closes the `<p>` in front of the block and leaves the words after it loose. Their
  # catalog rows carry no markup, so they were opaque and let in.
  describe "can_drop?/4 — the CMS's own function components are the element they render" do
    @form ~s(<.form :let={f} as={:q} for={assigns[:q_form]}><.input field={f[:email]} /></.form>)

    defp arriving(source) do
      tree = tree_of(source)
      {tree, Tree.get(tree, hd(tree.roots))}
    end

    test "a Form refuses a paragraph, and the box around the paragraph takes it" do
      tree = tree_of("<div><p>Words</p></div>")
      {template, form} = arriving(@form)
      opts = [components: [], dragged_tree: template]

      assert {:error, message} = Containment.can_drop?(tree, form, find(tree, "p").id, opts)
      assert unmarked(message) =~ "`<p>` can only hold text and inline elements"
      assert Containment.can_drop?(tree, form, find(tree, "div").id, opts) == :ok
    end

    test "so does an Input, however deep in the paragraph" do
      tree = tree_of("<div><p>Words <b>bold</b></p></div>")
      {_template, input} = arriving(~s(<.input name="email" />))

      for host <- ~w(p b) do
        assert {:error, _message} =
                 Containment.can_drop?(tree, input, find(tree, host).id, components: [])
      end

      assert Containment.can_drop?(tree, input, find(tree, "div").id, components: []) == :ok
    end

    test "a Form refuses a heading and an inline tag too" do
      tree = tree_of("<div><h2>Title</h2><span>x</span></div>")
      {template, form} = arriving(@form)

      for host <- ~w(h2 span) do
        assert {:error, _message} =
                 Containment.can_drop?(tree, form, find(tree, host).id,
                   components: [],
                   dragged_tree: template
                 )
      end
    end

    test "a <.link> is a link, a <.button> a button and an <.icon> inline" do
      tree = tree_of(~s(<div><p>Words</p><.button>Send</.button></div>))
      {boxed, link} = arriving(~s(<.link href="/"><div>Card</div></.link>))
      {_words, inline_link} = arriving(~s(<.link href="/">Read</.link>))
      {_icon, icon} = arriving(~s(<.icon name="hero-x-mark" />))
      p = find(tree, "p").id

      assert {:error, _message} =
               Containment.can_drop?(tree, link, p, components: [], dragged_tree: boxed)

      assert Containment.can_drop?(tree, inline_link, p, components: []) == :ok
      assert Containment.can_drop?(tree, icon, p, components: []) == :ok

      assert {:error, message} =
               Containment.can_drop?(tree, block(), find(tree, ".button").id, components: [])

      assert unmarked(message) =~ "`<button>` can only hold text and inline elements"
    end

    test "a kit row by the same name is still read off its own markup" do
      kit = [%{"name" => "input", "template" => ~s|<span>{render_slot(@inner_block)}</span>|}]
      tree = tree_of("<p>Words</p>")
      {_template, input} = arriving(~s(<.input name="email" />))

      assert Containment.can_drop?(tree, input, find(tree, "p").id, components: kit) == :ok
      assert Containment.element(input, components: kit) == "span"
    end

    test "accepts_map/3 gives the same answers" do
      tree = tree_of("<section><div><p>Words</p></div></section>")
      {template, form} = arriving(@form)
      opts = [components: [], dragged_tree: template]
      accepts = Containment.accepts_map(tree, form, opts)

      refute accepts[find(tree, "p").id]
      assert accepts[find(tree, "div").id]
      assert accepts[find(tree, "section").id]
    end

    # The element each one is read as is the one it puts on the page.
    test "each is read as the element it renders" do
      assigns = %{}

      rendered = %{
        "form" => ~H"""
        <.form for={%{}} as={:q}></.form>
        """,
        "link" => ~H"""
        <.link href="/">x</.link>
        """,
        "focus_wrap" => ~H"""
        <.focus_wrap id="wrap">x</.focus_wrap>
        """,
        "input" => ~H"""
        <.input name="email" value="" />
        """,
        "button" => ~H"""
        <.button>Send</.button>
        """,
        "icon" => ~H"""
        <.icon name="hero-x-mark" />
        """,
        "select_chevron" => ~H"""
        <.select_chevron />
        """,
        "header" => ~H"""
        <.header>Title</.header>
        """,
        "table" => ~H"""
        <.table id="rows" rows={[]}>
          <:col>x</:col>
        </.table>
        """,
        "list" => ~H"""
        <.list>
          <:item title="Title">x</:item>
        </.list>
        """,
        "flash" => ~H"""
        <.flash kind={:info}>Saved</.flash>
        """,
        "tip" => ~H"""
        <.tip>x</.tip>
        """,
        "roadmap_notice" => ~H"""
        <.roadmap_notice id="soon" title="Soon">x</.roadmap_notice>
        """,
        "modal" => ~H"""
        <.modal id="dialog">x</.modal>
        """,
        "create_menu" => ~H"""
        <.create_menu id="add" label="Add" modal="dialog" />
        """,
        "site_cell" => ~H"""
        <.site_cell global?={true} />
        """
      }

      for {name, html} <- rendered do
        [_whole, root] = Regex.run(~r/^\s*<([a-z][a-z0-9-]*)/, rendered_to_string(html))

        assert Containment.element(Node.new(:component, tag: "." <> name)) == root, name
      end
    end
  end

  # A kit component whose markup opens with another component is the element that one renders:
  # Chelekom's Form Wrapper opens with `<.form>` and its Simple Form with a call to the Form Wrapper,
  # so both are the `<form>` the browser takes out of a `<p>`, as a `<.form>` on its own is.
  describe "can_drop?/4 — a kit component whose markup opens with another component" do
    defp kit_node(name),
      do: Node.new(:component, tag: ".component", attrs: [{"component_name", {:string, name}}])

    test "a kit form is refused in a paragraph and welcome in a box", %{kit: kit} do
      tree = tree_of("<div><p>Words</p></div>")

      for name <- ~w(chelekom-form-wrapper chelekom-simple-form acme-wrapper acme-simple) do
        form = kit_node(name)

        assert Containment.element(form, components: kit) == "form", name

        assert {:error, message} =
                 Containment.can_drop?(tree, form, find(tree, "p").id, components: kit)

        assert unmarked(message) =~ "`<p>` can only hold text and inline elements", name
        assert Containment.can_drop?(tree, form, find(tree, "div").id, components: kit) == :ok
      end
    end

    test "accepts_map/3 gives the same answers", %{kit: kit} do
      tree = tree_of("<section><div><p>Words</p></div></section>")
      accepts = Containment.accepts_map(tree, kit_node("chelekom-simple-form"), components: kit)

      refute accepts[find(tree, "p").id]
      assert accepts[find(tree, "div").id]
      assert accepts[find(tree, "section").id]
    end

    test "components that open with each other are let through, not looped on" do
      kit = [
        %{name: "ping", template: ~s(<.component component_name="pong" />)},
        %{name: "pong", template: ~s(<.component component_name="ping" />)}
      ]

      tree = tree_of("<p>Words</p>")

      assert Containment.element(kit_node("ping"), components: kit) == nil

      assert Containment.can_drop?(tree, kit_node("ping"), find(tree, "p").id, components: kit) ==
               :ok
    end
  end

  # A document that is already written is asked the way a drop is: what a `<p>`, a heading or another
  # element that takes phrasing content may hold is the standard's list of phrasing content, a form
  # does not go in a form, and a text-only element holds text. `button` and `label` are held to a
  # form or a text block only, because the Chelekom kit's own templates put a `<div>` in them.
  describe "misplaced/2" do
    @doc_form ~s(<.form for={%{}} :let={_f}><.input name="email" value="" /></.form>)

    test "names a form in a paragraph, with the words a refused drop gives" do
      tree = tree_of(~s(<div><p>words #{@doc_form}</p></div>))

      assert {node, message} = Containment.misplaced(tree)
      assert node.tag == ".form"
      assert unmarked(message) == "A `<p>` can only hold text and inline elements."
    end

    test "names a kit form in a paragraph only where the kit's row is handed over", %{kit: kit} do
      tree = tree_of(~s(<p>words #{component("chelekom-form-wrapper")}</p>))

      assert {node, message} = Containment.misplaced(tree, components: kit)
      assert Node.component_name(node) == "chelekom-form-wrapper"
      assert unmarked(message) =~ "`<p>` can only hold text and inline elements"

      assert Containment.misplaced(tree) == nil
    end

    test "names a form in a heading or an inline element, and a block that is a text block", %{
      kit: kit
    } do
      for markup <- [
            ~s(<h2>words #{@doc_form}</h2>),
            ~s(<span>#{@doc_form}</span>),
            ~s(<h2>words <p>more</p></h2>),
            ~s(<p><a href="/x">#{component("acme-simple")}</a></p>)
          ] do
        assert {_node, message} = Containment.misplaced(tree_of(markup), components: kit), markup
        assert unmarked(message) =~ "can only hold text and inline elements", markup
      end
    end

    # What the standard lists as phrasing content (the standard's list, then a custom element).
    @phrasing_tags ~w(a abbr area audio b bdi bdo br button canvas cite code data datalist del dfn em
      embed i iframe img input ins kbd label link map mark math meta meter noscript object output
      picture progress q ruby s samp script select selectedcontent slot small span strong sub sup svg
      template textarea time u var video wbr my-el x-button)

    @flow_tags ~w(address article aside blockquote details dialog div dl fieldset figcaption figure
      footer form h1 h2 h3 h4 h5 h6 header hgroup hr main menu nav ol p pre search section table ul)

    @phrasing_hosts ~w(p h1 h2 h3 h4 h5 h6 span em strong code pre)

    test "a drop and a written document hold a phrasing host to the standard's list alike" do
      for host <- @phrasing_hosts, tag <- @phrasing_tags ++ @flow_tags do
        tree = tree_of("<#{host}>x<#{tag} /></#{host}>")
        dropped = Containment.can_drop?(tree, Node.new(:tag, tag: tag), find(tree, host).id)
        written = Containment.misplaced(tree)

        case tag in @phrasing_tags do
          true ->
            assert {dropped, written} == {:ok, nil}, "<#{host}><#{tag}>"

          false ->
            assert {{:error, _refusal}, {%Node{}, _message}} = {dropped, written},
                   "<#{host}><#{tag}>"
        end
      end
    end

    test "a div, a list, a section and a kit card are refused in a paragraph, at their own place",
         %{
           kit: kit
         } do
      for markup <- [
            "<p>x<div>y</div></p>",
            "<p>x<ul><li>y</li></ul></p>",
            "<p>x<section>y</section></p>",
            "<h3>x<div>y</div></h3>",
            "<p>x#{component("chelekom-card")}</p>"
          ] do
        tree = tree_of(markup)
        assert {node, message} = Containment.misplaced(tree, components: kit), markup

        assert unmarked(message) ==
                 "A `<#{(tree.roots |> hd() |> then(&Tree.get(tree, &1))).tag}>` can only hold text and inline elements.",
               markup

        assert Tree.get(tree, node.parent_id).tag in ~w(p h3), markup
      end
    end

    test "a paragraph's br, img, input, svg, select, del, button, a, label and custom element stay" do
      tree =
        tree_of("""
        <p>a<br />b <img src="a.png" /> <input name="q" /> <svg viewBox="0 0 1 1"><path d="M0 0" /></svg>
        <select><option>a</option></select> <del>x</del> <button>go</button> <a href="/x">link</a>
        <label>Name <input name="n" /></label> <my-el>custom</my-el> <span>s</span> {@name}
        <%= @other %> <!-- note --></p>
        """)

      assert Containment.misplaced(tree) == nil
    end

    test "a link is read as what it holds, in a paragraph" do
      assert {_node, _message} =
               Containment.misplaced(tree_of(~s(<p><a href="/x"><div>y</div></a></p>)))

      assert Containment.misplaced(tree_of(~s(<p><a href="/x"><img src="a.png" /></a></p>))) ==
               nil
    end

    test "a component that cannot be read is let through, as it always was" do
      tree = tree_of(~s(<p>x<.component component_name="nobody-knows-me" /></p>))

      assert Containment.misplaced(tree) == nil
      assert Containment.misplaced(tree, components: []) == nil
    end

    test "a button and a label are held to a form or a text block, which the kit's own templates need" do
      assert Containment.misplaced(tree_of("<button><div>x</div></button>")) == nil
      assert Containment.misplaced(tree_of("<label><div>x</div> <input /></label>")) == nil

      assert {_node, _message} = Containment.misplaced(tree_of("<button><p>x</p></button>"))
      assert {_node, _message} = Containment.misplaced(tree_of("<label>#{@doc_form}</label>"))

      # A drop keeps them to phrasing content, as it always has.
      tree = tree_of("<button>x</button>")

      assert {:error, _message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "div"), find(tree, "button").id)

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "img"), find(tree, "button").id) ==
               :ok
    end

    test "names the inner form of a form in a form, not the box that holds it" do
      tree = tree_of(~s(<form><div id="row"><form></form></div></form>))

      assert {node, message} = Containment.misplaced(tree)
      assert node.tag == "form"
      assert node.parent_id == find(tree, "div").id
      assert unmarked(message) =~ "inside another form"
    end

    test "names an element put into a text-only one" do
      tree = tree_of("<div><textarea></textarea></div>")
      assert {:ok, tree} = Tree.insert(tree, tree_of("<b>x</b>"), find(tree, "textarea").id, 0)

      assert {node, message} = Containment.misplaced(tree)
      assert unmarked(message) == "A `<textarea>` holds text only."
      assert node.tag == "b"
    end

    test "names the first in document order", %{kit: kit} do
      tree = tree_of(~s(<div><h2>a <p>b</p></h2><p>words #{@doc_form}</p></div>))

      assert {node, _message} = Containment.misplaced(tree, components: kit)
      assert node.tag == "p"
    end

    test "lets in what is ordinary markup", %{kit: kit} do
      tree =
        tree_of("""
        <div>
          <p>line<br>two <img src="a.png"> <a href="/x">link</a> <input name="q"> <del>old</del></p>
          <h2>Head <small>sub</small> <svg viewBox="0 0 1 1"><path d="M0 0" /></svg></h2>
          <label>Name <input name="n"></label>
          <span><img src="a.png"></span>
          <button><span>go</span></button>
          <div><p>box</p>#{@doc_form}</div>
          <form><label>Name <input name="n"></label></form>
          #{component("chelekom-form-wrapper")}
          <textarea>text <b>and</b> text</textarea>
        </div>
        """)

      assert Containment.misplaced(tree, components: kit) == nil
      assert Containment.misplaced(tree) == nil
    end

    test "has nothing to say about an empty document" do
      assert Containment.misplaced(Tree.new()) == nil
    end

    # The shipped templates keep applying. Asked with `can_drop?/4`'s block test, 24 of these are
    # refused, among them every kit field that wraps its `<input>` in a `<label>`.
    # The committed export (`test/fixtures/cms_ui_kits_export/`, copied from mishka_chelekom), since
    # `priv/cms_ui_kits/*.json` is downloaded at run time and not in the repository.
    # Each template is read on its own, so a share of the rows is read on each scheduler.
    test "refuses none of the Chelekom templates and examples the library ships" do
      dir = Path.expand("../../../fixtures/cms_ui_kits_export", __DIR__)

      for file <- ~w(chelekom.json chelekom_headless.json) do
        rows = dir |> Path.join(file) |> KitBundles.components()

        palette =
          for row <- rows,
              do: %{
                name: row["name"],
                attrs: row["attrs"] || [],
                slots: row["slots"] || [],
                template: row["template"] || ""
              }

        refused =
          rows
          |> Enum.chunk_every(div(length(rows), System.schedulers_online()) + 1)
          |> Task.async_stream(&refused(&1, palette), ordered: false, timeout: :infinity)
          |> Enum.flat_map(fn {:ok, refused} -> refused end)

        assert refused == [], "#{file}: #{inspect(refused)}"
      end
    end
  end

  describe "can_drop?/4 — forms" do
    test "a form refuses to go inside a form" do
      tree = tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}></.form>))
      form = find(tree, ".form")
      dragged = Node.new(:component, tag: ".form")

      assert {:error, message} = Containment.can_drop?(tree, dragged, form.id, components: [])
      assert unmarked(message) =~ "inside another form"
    end

    test "and refuses anywhere below one" do
      tree =
        tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>))

      row = find(tree, "div")

      assert {:error, _message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "form"), row.id, components: [])
    end

    test "a raw <form> element counts on both sides" do
      tree = tree_of(~s(<form><div id="row"></div></form>))
      row = find(tree, "div")

      assert {:error, _message} = Containment.can_drop?(tree, Node.new(:tag, tag: "form"), row.id)
    end

    test "a node is a form because it names a page assign, whatever it is called" do
      tree =
        tree_of(
          ~s(<.component component_name="kit-form" for={assigns[:q_form]}><div id="row"></div></.component>)
        )

      row = find(tree, "div")
      dragged = Node.new(:component, tag: ".form")

      assert {:error, _message} = Containment.can_drop?(tree, dragged, row.id, components: [])
    end

    test "a form is welcome beside another form" do
      tree =
        tree_of(~s(<div id="page"><.form :let={f} as={:q} for={assigns[:q_form]}></.form></div>))

      page = find(tree, "div")

      assert Containment.can_drop?(tree, Node.new(:component, tag: ".form"), page.id) == :ok
    end

    test "a field is welcome inside one" do
      tree =
        tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>))

      row = find(tree, "div")

      assert Containment.can_drop?(tree, Node.new(:tag, tag: "input"), row.id) == :ok
    end
  end

  # THIS MODULE USED TO ANSWER "is this a form" ON ITS OWN, and its answer was the narrowest of the
  # four in the editor: the tag, plus a `for=` naming a page assign. A kit's form wrapper is neither
  # — it is a `.component` node whose seeded `for` is `{%{}}` — so the drop this rule exists to
  # refuse went through, and the audit rail reported the nesting afterwards instead. It asks
  # `Fields.form_node?/2` now, which is what `FormPlacement` and `FormChecks` already asked.
  describe "can_drop?/4 — a form is whatever the kit says a form is" do
    @wrapper %{
      name: "kit-form",
      slots: [%{"name" => "inner_block"}],
      attrs: [%{"name" => "for", "type" => "any"}],
      template: ~S(<.form :let={f} for={@for}><div class="wrapper-form"></div></.form>)
    }

    defp wrapper_node do
      Node.new(:component,
        tag: ".component",
        attrs: [{"component_name", {:string, "kit-form"}}, {"for", {:expr, "%{}"}}]
      )
    end

    test "a kit wrapper refuses to go inside Phoenix's own form" do
      tree =
        tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>))

      row = find(tree, "div")

      assert {:error, message} =
               Containment.can_drop?(tree, wrapper_node(), row.id, components: [@wrapper])

      assert unmarked(message) =~ "inside another form"
    end

    test "and a form refuses to go inside a kit wrapper already on the canvas" do
      tree =
        tree_of(
          ~s(<.component component_name="kit-form" site="Global" for={%{}}><div id="row"></div></.component>)
        )

      row = find(tree, "div")

      assert {:error, _message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "form"), row.id,
                 components: [@wrapper]
               )
    end

    test "one kit wrapper refuses to go inside another" do
      tree =
        tree_of(
          ~s(<.component component_name="kit-form" site="Global" for={%{}}><div id="row"></div></.component>)
        )

      row = find(tree, "div")

      assert {:error, _message} =
               Containment.can_drop?(tree, wrapper_node(), row.id, components: [@wrapper])
    end

    test "a kit component that is not a wrapper is still welcome inside a form" do
      tree =
        tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>))

      row = find(tree, "div")

      field = %{
        name: "kit-text",
        attrs: [
          %{"name" => "field", "type" => "struct", "struct_name" => "Phoenix.HTML.FormField"}
        ],
        template: ~S(<input name={@name} />)
      }

      dragged =
        Node.new(:component,
          tag: ".component",
          attrs: [{"component_name", {:string, "kit-text"}}]
        )

      assert Containment.can_drop?(tree, dragged, row.id, components: [field]) == :ok
    end

    # A BLOCK IS ITS OWN SUBTREE, and every form block opens with a band tag by design — so the head
    # node that arrives is a `<section>` and its `<.form>` is a child, in the PARSED TEMPLATE rather
    # than in the document. Read the head alone and the block nests two forms silently.
    test "a block whose head is a band still brings the form inside it" do
      tree =
        tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>))

      row = find(tree, "div")

      block =
        tree_of(
          ~s(<section><.form :let={g} as={:c} for={assigns[:c_form]}><input name="e" /></.form></section>)
        )

      head = Tree.get(block, hd(block.roots))

      assert {:error, message} =
               Containment.can_drop?(tree, head, row.id, dragged_tree: block, components: [])

      assert unmarked(message) =~ "inside another form"
    end

    test "and a block that brings no form is welcome" do
      tree =
        tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>))

      row = find(tree, "div")
      block = tree_of(~s(<section><h2>Heading</h2><input name="e" /></section>))
      head = Tree.get(block, hd(block.roots))

      assert Containment.can_drop?(tree, head, row.id, dragged_tree: block, components: []) == :ok
    end

    test "moving a section that holds a form into a form is refused too" do
      tree =
        tree_of(
          ~s(<div id="page"><.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>) <>
            ~s(<section id="band"><.form :let={g} as={:c} for={assigns[:c_form]}></.form></section></div>)
        )

      row = Enum.find(Tree.walk(tree), &(Node.attr_text(&1, "id") == "row"))
      band = Enum.find(Tree.walk(tree), &(&1.tag == "section"))

      assert {:error, _message} = Containment.can_drop?(tree, band, row.id, components: [])
    end

    test "accepts_map/3 refuses every node under a form for a kit wrapper" do
      tree =
        tree_of(~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div id="row"></div></.form>))

      row = find(tree, "div")
      form = find(tree, ".form")

      hints = Containment.accepts_map(tree, wrapper_node(), components: [@wrapper])

      refute hints[row.id]
      refute hints[form.id]
    end
  end

  # A kit field that declares slots reads as a container, and a field dropped onto it landed inside it,
  # where no slot draws it.
  describe "can_drop?/4 — a field does not hold another field" do
    @kit_field %{
      name: "kit-text",
      slots: [%{"name" => "start_section"}, %{"name" => "end_section"}],
      attrs: [
        %{"name" => "field", "type" => "struct", "struct_name" => "Phoenix.HTML.FormField"},
        %{"name" => "label", "type" => "string"}
      ],
      template: ~S(<div><input name={@field.name} value={@field.value} /></div>)
    }

    defp kit_field_node(key) do
      Node.new(:component,
        tag: ".component",
        attrs: [{"component_name", {:string, "kit-text"}}, {"field", {:expr, "f[:#{key}]"}}]
      )
    end

    defp deep_form(inner),
      do:
        ~s(<.form :let={f} as={:q} for={assigns[:q_form]}><div class="card"><div class="grid"><div class="col">) <>
          inner <> ~s(</div></div></div></.form>)

    test "a kit field refuses a kit field dropped into it, deep in a form's card" do
      tree =
        tree_of(
          deep_form(~s(<.component component_name="kit-text" site="Global" field={f[:name]} />))
        )

      target = Enum.find(Tree.walk(tree), &(Node.component_name(&1) == "kit-text"))

      assert {:error, message} =
               Containment.can_drop?(tree, kit_field_node("email"), target.id,
                 components: [@kit_field]
               )

      assert unmarked(message) =~ "inside another field"
    end

    test "and refuses a raw input the same way" do
      tree =
        tree_of(
          deep_form(~s(<.component component_name="kit-text" site="Global" field={f[:name]} />))
        )

      target = Enum.find(Tree.walk(tree), &(Node.component_name(&1) == "kit-text"))

      assert {:error, _message} =
               Containment.can_drop?(tree, Node.new(:tag, tag: "input"), target.id,
                 components: [@kit_field]
               )
    end

    test "a kit field still takes what is not a field, and the column beside it still takes a field" do
      tree =
        tree_of(
          deep_form(~s(<.component component_name="kit-text" site="Global" field={f[:name]} />))
        )

      target = Enum.find(Tree.walk(tree), &(Node.component_name(&1) == "kit-text"))
      column = Enum.find(Tree.walk(tree), &(Node.attr_text(&1, "class") == "col"))

      assert :ok = Containment.can_drop?(tree, inline(), target.id, components: [@kit_field])

      assert :ok =
               Containment.can_drop?(tree, kit_field_node("email"), column.id,
                 components: [@kit_field]
               )
    end

    test "a select still takes its options" do
      tree = tree_of(deep_form(~s(<select name="pick"></select>)))

      assert :ok =
               Containment.can_drop?(tree, Node.new(:tag, tag: "option"), find(tree, "select").id,
                 components: []
               )
    end
  end

  # CARD > GRID > COLUMN is where a real page puts a form's fields and its Send button, three levels
  # under the form's edge. A second form dropped there is still inside the first one.
  describe "can_drop?/4 — a form deep inside another form's card" do
    defp card(inner),
      do:
        ~s(<.component component_name="chelekom-card" site="Global" padding="large">) <>
          ~s(<div id="grid" class="grid grid-cols-2 gap-4"><div id="col" class="col-span-1">) <>
          inner <> "</div></div></.component>"

    defp by_id(tree, id), do: Enum.find(Tree.walk(tree), &(Node.attr_text(&1, "id") == id))

    defp kit_form(name),
      do:
        Node.new(:component,
          tag: ".component",
          attrs: [{"component_name", {:string, name}}, {"site", {:string, "Global"}}]
        )

    defp phoenix_page,
      do:
        tree_of(
          ~s(<div id="page"><.form :let={f} as={:q} for={assigns[:q_form]}>) <>
            card(~s(<input name={f[:email].name} />)) <> "</.form></div>"
        )

    defp kit_page(name),
      do:
        tree_of(
          ~s(<div id="page"><.component component_name="#{name}" site="Global" :let={f}>) <>
            card(~s(<input name={f[:email].name} />)) <> "</.component></div>"
        )

    test "every kind of form is refused in the column of a Phoenix form's card", %{kit: kit} do
      tree = phoenix_page()
      column = by_id(tree, "col")

      for name <- ~w(chelekom-form-wrapper chelekom-simple-form acme-wrapper acme-simple) do
        assert {:error, message} =
                 Containment.can_drop?(tree, kit_form(name), column.id, components: kit),
               name

        assert unmarked(message) =~ "inside another form"

        assert Containment.can_drop?(tree, kit_form(name), by_id(tree, "page").id,
                 components: kit
               ) == :ok,
               "#{name} is welcome beside the form"
      end
    end

    test "and a form is refused in the column of a kit form's card, however it is named", %{
      kit: kit
    } do
      for name <- ~w(chelekom-form-wrapper acme-wrapper acme-simple) do
        tree = kit_page(name)
        column = by_id(tree, "col")

        for dragged <- [
              Node.new(:component, tag: ".form"),
              Node.new(:tag, tag: "form"),
              kit_form("acme-simple")
            ] do
          assert {:error, _message} =
                   Containment.can_drop?(tree, dragged, column.id, components: kit),
                 "#{inspect(dragged.tag)} inside #{name}"
        end

        assert Containment.can_drop?(tree, Node.new(:tag, tag: "input"), column.id,
                 components: kit
               ) == :ok

        assert Containment.can_drop?(tree, Node.new(:component, tag: ".button"), column.id,
                 components: kit
               ) == :ok
      end
    end

    test "accepts_map/3 refuses the card, the grid and the column for a renamed Simple Form", %{
      kit: kit
    } do
      tree = phoenix_page()
      hints = Containment.accepts_map(tree, kit_form("acme-simple"), components: kit)
      card = Enum.find(Tree.walk(tree), &(Node.component_name(&1) == "chelekom-card"))

      for id <- [card.id, by_id(tree, "grid").id, by_id(tree, "col").id] do
        refute hints[id]
      end

      assert hints[by_id(tree, "page").id]
    end
  end

  describe "can_drop?/4 — cycles" do
    test "a node refuses to be dropped into itself" do
      tree = tree_of("<div></div>")
      div = find(tree, "div")

      assert {:error, message} = Containment.can_drop?(tree, div, div.id)
      assert unmarked(message) =~ "inside itself"
    end

    test "a node refuses to be dropped into its own descendant" do
      tree = tree_of(~s(<div id="outer"><section id="inner"></section></div>))
      outer = find(tree, "div")
      inner = find(tree, "section")

      assert {:error, _message} = Containment.can_drop?(tree, outer, inner.id)
    end

    test "a sibling is a legal target" do
      tree = tree_of(~s(<div><section></section><article></article></div>))
      section = find(tree, "section")
      article = find(tree, "article")

      assert Containment.can_drop?(tree, section, article.id) == :ok
    end
  end

  describe "accepts_map/3" do
    test "answers for every node in the tree" do
      tree = tree_of(~s(<div><span></span><img src="a.png"><section></section></div>))
      map = Containment.accepts_map(tree, block())

      assert map_size(map) == Tree.size(tree)
      assert map[find(tree, "div").id] == true
      assert map[find(tree, "section").id] == true
      assert map[find(tree, "span").id] == false
      assert map[find(tree, "img").id] == false
    end

    test "the hint agrees with can_drop? for every node" do
      tree = tree_of(~s(<ul><li></li></ul><table><tr></tr></table><p></p>))
      dragged = block()
      map = Containment.accepts_map(tree, dragged)

      for {id, hint} <- map do
        assert hint == (Containment.can_drop?(tree, dragged, id) == :ok)
      end
    end
  end

  # DECLARING A SLOT AND RENDERING ITS BODY ARE DIFFERENT THINGS, and thirteen of the kit's slots do
  # only the first. `chelekom-video` declares `:source` and its markup is
  # `<source :for={s <- @source} src={s.src} type={s.type} />` — it reads the slot's ATTRIBUTES and
  # never calls `render_slot`. Every surface used to say yes to a drop into one: the rail drew it as
  # a container, the map offered it, the drop landed, the tree kept it, and the canvas drew nothing.
  describe "a slot the component never renders" do
    defp video do
      %{
        name: "vid",
        template: ~s|<video><source :for={s <- @source} src={s.src} type={s.type} /></video>|,
        slots: [%{"name" => "source", "opts" => %{}, "attrs" => []}]
      }
    end

    defp captioned do
      %{
        name: "quote",
        template:
          ~s|<figure>{render_slot(@inner_block)}<figcaption>{render_slot(@caption)}</figcaption></figure>|,
        slots: [%{"name" => "caption", "opts" => %{}, "attrs" => []}]
      }
    end

    defp listed do
      %{
        name: "acc",
        template:
          ~s|<div><section :for={{item, i} <- Enum.with_index(@item, 1)}>{render_slot(item)}</section></div>|,
        slots: [%{"name" => "item", "opts" => %{}, "attrs" => []}]
      }
    end

    defp slot_in(heex, _name, entry) do
      tree = tree_of(heex)
      slot = Enum.find(Tree.walk(tree), &(&1.kind == :slot))
      {tree, slot, [components: [entry]]}
    end

    test "takes nothing, however it is asked" do
      {tree, slot, opts} =
        slot_in(
          ~s|<.component component_name="vid"><:source src="a" type="b" /></.component>|,
          "source",
          video()
        )

      refute Containment.holds_children?(slot, opts)
      assert {:error, message} = Containment.can_drop?(tree, block(), slot.id, opts)
      assert unmarked(message) =~ "set by its properties"
    end

    # Not even when something is already in it: whatever is in there is not being drawn either, so
    # letting a second thing follow it only makes the disagreement bigger.
    test "is refused even once something has been put in it" do
      {tree, slot, opts} =
        slot_in(
          ~s|<.component component_name="vid"><:source src="a" type="b"><span>x</span></:source></.component>|,
          "source",
          video()
        )

      assert slot.children != []
      refute Containment.holds_children?(slot, opts)
      assert {:error, _refused} = Containment.can_drop?(tree, block(), slot.id, opts)
    end

    test "while a slot the component DOES render still takes content" do
      {tree, slot, opts} =
        slot_in(
          ~s|<.component component_name="quote"><:caption>hi</:caption></.component>|,
          "caption",
          captioned()
        )

      assert Containment.holds_children?(slot, opts)
      assert Containment.can_drop?(tree, inline(), slot.id, opts) == :ok
    end

    # Phoenix writes a multi-slot as a comprehension, which is the shape most of the kit uses.
    test "and so does one rendered through a :for binding" do
      {tree, slot, opts} =
        slot_in(
          ~s|<.component component_name="acc"><:item>hi</:item></.component>|,
          "item",
          listed()
        )

      assert Containment.holds_children?(slot, opts)
      assert Containment.can_drop?(tree, block(), slot.id, opts) == :ok
    end

    # EVERY PATH THAT CANNOT ANSWER SAYS YES. A false "nothing can go here" shuts an author out of a
    # slot that does take content, which is worse than the silence this is ending.
    test "and anything unresolvable is let through" do
      heex = ~s|<.component component_name="vid"><:source src="a" /></.component>|
      tree = tree_of(heex)
      slot = Enum.find(Tree.walk(tree), &(&1.kind == :slot))

      assert Containment.holds_children?(slot, components: []), "no metadata at all"

      assert Containment.holds_children?(slot, components: [%{name: "vid", slots: []}]),
             "an entry that declares no such slot"

      assert Containment.holds_children?(slot,
               components: [%{name: "vid", template: "", slots: [%{"name" => "source"}]}]
             ),
             "an entry with no markup stored"
    end
  end
end
