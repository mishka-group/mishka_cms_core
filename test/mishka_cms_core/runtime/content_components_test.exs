# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.ContentComponentsTest do
  @moduledoc """
  The marker an author writes into content, read back: where one is found and where it is left as
  text, what its attributes become for the component it names, and the marker the editor writes.

  Drawing the components a marker names is `MishkaCmsCore.Runtime.ContentComponentsRenderTest`.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.ContentComponents

  @moduletag :unit

  defp markers(html), do: for({:component, marker} <- ContentComponents.parse(html), do: marker)
  defp texts(html), do: for({:html, text} <- ContentComponents.parse(html), do: text)

  describe "parse/1 — finding markers" do
    test "content with no marker is one piece of HTML" do
      html = "<p>Nothing <b>to</b> see [[ here ]]</p>"

      assert ContentComponents.parse(html) == [{:html, html}]
    end

    test "an opening and a closing marker hold the HTML between them" do
      html =
        ~s(<p>Before</p>[[component chelekom-alert color="info" title="Heads up"]]Text, <b>with</b> HTML[[/component]]<p>After</p>)

      assert ContentComponents.parse(html) == [
               {:html, "<p>Before</p>"},
               {:component,
                %{
                  name: "chelekom-alert",
                  attrs: %{"color" => "info", "title" => "Heads up"},
                  inner: "Text, <b>with</b> HTML",
                  index: 0
                }},
               {:html, "<p>After</p>"}
             ]
    end

    test "a self-closing marker holds nothing" do
      assert [%{name: "chelekom-badge", attrs: %{"label" => "New"}, inner: nil}] =
               markers(~s([[component chelekom-badge label="New" /]]))
    end

    test "counts the markers it finds, in order" do
      assert [%{name: "one", index: 0}, %{name: "two", index: 1}, %{name: "three", index: 2}] =
               markers(
                 "[[component one /]]<p>x</p>[[component two]]y[[/component]][[component three /]]"
               )
    end

    test "an opening marker closed by nothing is not a block" do
      assert markers("[[component lonely]] no end") == []
    end
  end

  describe "parse/1 — attributes" do
    test "takes double, single and bare values, and a bare key as true" do
      assert [%{attrs: attrs}] =
               markers(~s([[component a one="1" two='2' three=3 four /]]))

      assert attrs == %{"one" => "1", "two" => "2", "three" => "3", "four" => true}
    end

    # THE SANITIZER DECODES QUOTE ENTITIES, other editors write them. Either way the marker reads.
    test "takes quotes written as entities" do
      assert [%{attrs: attrs}] =
               markers(
                 ~s([[component a title=&quot;say "hi"&quot; b=&#39;x&#39; c=&#34;y&#34; d=&#x27;z&#x27; /]])
               )

      assert attrs == %{"title" => ~s(say "hi"), "b" => "x", "c" => "y", "d" => "z"}
    end

    test "decodes the entities in a value" do
      assert [%{attrs: %{"t" => "a & b <c> ' ©"}}] =
               markers(~s([[component a t="a &amp; b &lt;c&gt; &#x27; &#169;" /]]))
    end

    test "keeps a value's own brackets, and reads non-breaking spaces as spaces" do
      assert [%{attrs: %{"t" => "a]]b", "u" => "1"}}] =
               markers(~s([[component a t="a]]b"\u00A0u="1"&nbsp;/]]))
    end

    test "an attribute that does not close leaves the marker as text" do
      html = ~s([[component a t="never closes /]])

      assert ContentComponents.parse(html) == [{:html, html}]
    end

    test "takes JSON in single quotes whole, its brackets and the markers it spells included" do
      json = ~s([{"label":"a]] /]] [[/component]] [[slot x /]]","children":[[1],[2]]}])

      assert [%{attrs: %{"nodes" => ^json, "id" => "t1"}, inner: nil}] =
               markers(~s(<p>[[component tree id="t1" nodes='#{json}' /]]</p>))
    end

    test "takes JSON whose quotes and ampersands arrive as entities" do
      assert [%{attrs: %{"labels" => labels}}] =
               markers(
                 ~s([[component a labels=&#39;{&quot;days&quot;:&quot;d &amp; n&quot;,"it":"it\\u0027s"}&#39; /]])
               )

      assert labels == ~s({"days":"d & n","it":"it\\u0027s"})

      assert ContentComponents.cast([%{name: "labels", type: "map"}], %{"labels" => labels}) ==
               %{labels: %{"days" => "d & n", "it" => "it's"}}
    end
  end

  describe "parse/1 — what stays text" do
    test "a marker inside <pre> or <code> is left for the page to show" do
      html = ~s(<pre><code>[[component x a="1" /]]</code></pre><code>[[component y /]]</code>)

      assert ContentComponents.parse(html) == [{:html, html}]
    end

    test "and the one after it is still found" do
      assert [%{name: "after"}] =
               markers(~s(<pre>[[component before /]]</pre>[[component after /]]))
    end

    test "a marker inside a tag's attribute is not touched" do
      html = ~s(<img alt="[[component x /]]" src="a.png">)

      assert ContentComponents.parse(html) == [{:html, html}]
    end

    test "a marker inside another is part of the outer one's inner content" do
      html = "<p>a</p>[[component outer]] x [[component inner]]y[[/component]] z [[/component]]"

      assert [%{name: "outer", inner: " x [[component inner]]y[[/component]] z "}] =
               markers(html)

      assert texts(html) == ["<p>a</p>"]
    end

    test "an opening marker nothing closes is text, and what it held is outermost" do
      html = "[[component open]] x [[component inner]]y[[/component]] z"

      assert [%{name: "inner", inner: "y", index: 0}] = markers(html)
      assert texts(html) == ["[[component open]] x ", " z"]
    end

    test "a closing marker closes what is open of its kind" do
      html = "[[component a]][[slot s]]x[[/component]]"

      assert [%{name: "a", inner: "[[slot s]]x"}] = markers(html)
    end

    test "a slot marker outside a component is text, and what it holds is outermost" do
      html = "[[slot item]]a [[component b /]][[/slot]][[slot x /]]"

      assert [%{name: "b", index: 0}] = markers(html)
      assert texts(html) == ["[[slot item]]a ", "[[/slot]][[slot x /]]"]
      assert ContentComponents.parse("[[slot x /]]") == [{:html, "[[slot x /]]"}]
    end

    test "a closing marker nothing opened is text" do
      assert ContentComponents.parse("a [[/component]] b") == [{:html, "a [[/component]] b"}]
    end

    test "something that only looks like a marker is text" do
      html = ~s([[componentx /]] [[component  /]] [[component -?bad /]] [[component a b]])

      assert markers(html) == []
    end
  end

  # A BLOCK INSIDE A `<p>` IS HTML A BROWSER TAKES APART, and an editor wraps every line it is given
  # in one. A paragraph that holds a marker and nothing else is the marker's.
  describe "parse/1 — a paragraph holding only a marker" do
    test "is drawn as the component alone" do
      assert [{:component, %{name: "a"}}] = ContentComponents.parse("<p>[[component a /]]</p>")

      assert [{:html, "<p>x</p>"}, {:component, %{name: "a", inner: "in <b>b</b>"}}] =
               ContentComponents.parse(
                 ~s(<p>x</p><p class="lead"> &nbsp;[[component a]]in <b>b</b>[[/component]]  </P >)
               )
    end

    test "keeps a paragraph the marker shares with text" do
      assert texts("<p>Before [[component a /]]</p>") == ["<p>Before ", "</p>"]
      assert texts("<p>[[component a /]] after</p>") == ["<p>", " after</p>"]
    end

    test "keeps a paragraph two markers share" do
      assert texts("<p>[[component a /]][[component b /]]</p>") == ["<p>", "</p>"]
    end

    test "leaves a <pre> around a marker alone" do
      html = "<pre>[[component a /]]</pre>"

      assert ContentComponents.parse(html) == [{:html, html}]
    end
  end

  describe "names/1 — what a resource stores beside its content" do
    test "each name once, in the order it first appears" do
      html =
        "[[component b /]]<p>[[component a]]x[[/component]]</p>[[component b /]]<code>[[component c /]]</code>"

      assert ContentComponents.names(html) == ["b", "a"]
    end

    test "the components inside other markers and inside slot markers too" do
      html =
        "[[component card]][[component title /]][[slot item]][[component badge /]][[/slot]][[/component]][[component title /]]"

      assert ContentComponents.names(html) == ["card", "title", "badge"]
    end

    test "nothing for content with no marker, or none at all" do
      assert ContentComponents.names("<p>plain</p>") == []
      assert ContentComponents.names(nil) == []
    end
  end

  describe "classes/2 — the class tokens a resource stores beside its content" do
    test "the HTML's own class lists, quoted either way or bare, entities decoded" do
      html =
        ~s(<div class="bg-[#282828] text-white"><span class='p-2   m-1'>x</span>) <>
          ~s(<i class=hidden></i><b data-class="no-me" CLASS="font-bold">y</b>) <>
          ~s(<p class="[&amp;&gt;svg]:size-4 text-white">z</p></div>)

      assert ContentComponents.classes(html) == [
               "bg-[#282828]",
               "text-white",
               "p-2",
               "m-1",
               "hidden",
               "font-bold",
               "[&>svg]:size-4"
             ]
    end

    test "a component's and a slot's class and *_class attributes, at every depth" do
      html =
        ~s([[component doc-example title="Big title"]]) <>
          ~s([[component chelekom-headless-slider track_class="h-1 bg-neutral-200" thumb_class="size-4" label="Volume"]]) <>
          ~s([[slot item class="ml-2" icon="hero-home"]]x[[/slot]][[/component]][[/component]])

      assert ContentComponents.classes(html) == ["size-4", "h-1", "bg-neutral-200", "ml-2"]
    end

    test "an attribute its component takes a class string in, every word of it, and only for that component" do
      html =
        ~s([[component my-badge size="leading-5 py-2" variant="base" color="natural" /]]) <>
          ~s([[component my-alert variant="base" /]])

      assert ContentComponents.classes(html, %{"my-badge" => ["size", "variant"]}) == [
               "leading-5",
               "py-2",
               "base"
             ]

      assert ContentComponents.classes(html) == ["leading-5", "py-2"]
    end

    test "any attribute of a component or a slot whose value is nothing but utilities" do
      html =
        ~s([[component my-skeleton height="h-16" width="extra_large" /]]) <>
          ~s([[component my-item font_weight="font-thin" title="Color and Variants"]]x[[/component]]) <>
          ~s([[component my-dropdown relative="md:relative" label="Open menu"]]) <>
          ~s([[slot tab badge="8" badge_size="size-[19px]" icon="hero-home"]]y[[/slot]][[/component]]) <>
          ~s([[component my-card title="A well-known name" padding="py-2 large" /]])

      assert ContentComponents.classes(html) == [
               "h-16",
               "font-thin",
               "md:relative",
               "size-[19px]"
             ]
    end

    test "a marker shown as code, a bare key and text that only looks like a class are left out" do
      html =
        ~s(<pre><code>[[component x class="in-code" /]]</code></pre>) <>
          ~s([[component x class /]]<p>class="not-a-tag"</p>)

      assert ContentComponents.classes(html) == []
    end

    test "a token no class is made of is left out" do
      html =
        ~s|<p class="ok-1 a&quot;b {brace} back\\slash semi;colon &lt;tag no-[close w-(1 -- 42 | <>
          ~s|café tick`y #{String.duplicate("a", 513)} #{String.duplicate("b", 512)}">x</p>|

      assert ContentComponents.classes(html) == ["ok-1", String.duplicate("b", 512)]
    end

    test "a long arbitrary value is a class" do
      mask =
        "mask-linear-[to_bottom,transparent_0,black_min(40px,var(--scroll-area-overflow-y-start)),black_calc(100%_-_min(40px,var(--scroll-area-overflow-y-end,40px))),transparent_100%]"

      assert byte_size(mask) > 160

      assert ContentComponents.classes(~s(<div class="h-full #{mask} mask-no-repeat">x</div>)) ==
               ["h-full", mask, "mask-no-repeat"]

      assert ContentComponents.classes(~s([[component x viewport_class="#{mask}" /]])) == [mask]
    end

    test "each once, and at most a thousand" do
      many = Enum.map_join(1..1200, " ", &"p-#{&1}")
      html = ~s(<p class="flex flex #{many}">x</p>[[component x class="flex" /]])

      classes = ContentComponents.classes(html)

      assert length(classes) == 1000
      assert hd(classes) == "flex"
      assert classes == Enum.uniq(classes)
    end

    test "a declaration naming an attribute no module has made an atom of is read by its name" do
      name = "never_an_atom_#{System.unique_integer([:positive])}"
      declared = %{"fresh-kit" => %{attrs: [%{name: name, type: "string"}], slots: []}}
      html = ~s([[component fresh-kit #{name}="mt-2 px-4" other="p-1" /]])

      assert ContentComponents.classes(html, %{}, declared) == ["mt-2", "px-4"]
    end

    test "nothing for content that writes none, or none at all" do
      assert ContentComponents.classes("<p>plain</p>") == []
      assert ContentComponents.classes(nil) == []
      assert ContentComponents.site_classes(nil, nil) == []
    end
  end

  # Several registered sets are `MishkaCmsCore.Runtime.Authoring.IconLibraryTest`'s, which swaps
  # the process-global registry.
  describe "icons/1 — the icon classes a resource stores beside its content" do
    test "a marker's attributes name them, on a component and in its slots alike" do
      html =
        ~s([[component chelekom-breadcrumb separator_icon="hero-star"]]) <>
          ~s([[slot item icon="hero-home" link="/docs"]]Home[[/slot]]) <>
          ~s([[slot item icon='hero-inbox']]Inbox[[/slot]]) <>
          ~s([[slot item icon=&quot;hero-cloud&quot;]]Cloud[[/slot]][[/component]])

      assert ContentComponents.icons(html) == [
               "hero-star",
               "hero-home",
               "hero-inbox",
               "hero-cloud"
             ]
    end

    test "the HTML's own class lists name them, each once, in the order they first appear" do
      html =
        ~s(<p><span class="size-4 hero-envelope text-red-500"></span> Mail</p>) <>
          ~s(<span class="hero-circle-stack-solid"></span><i class="hero-envelope"></i>)

      assert ContentComponents.icons(html) == ["hero-envelope", "hero-circle-stack-solid"]
    end

    test "a token no set ships, a prefix nothing registers and a word running into one are left out" do
      html =
        ~s(<p class="hero-section superhero-cloud">A hero-banner, lucide-heart and ) <>
          ~s([[slot item icon="hero-"]]x[[/slot]]</p>)

      assert ContentComponents.icons(html) == []
    end

    test "nothing for content that names none, or none at all" do
      assert ContentComponents.icons("<p>plain</p>") == []
      assert ContentComponents.icons(nil) == []
    end
  end

  describe "cast/2 — the attributes a component takes" do
    @declared [
      %{name: "title", type: "string", opts: %{default: nil}},
      %{name: "count", type: "integer"},
      %{name: "ratio", type: "float"},
      %{name: "open", type: "boolean"},
      %{name: "size", type: "string", opts: %{"values" => ["small", "large"]}},
      %{name: "kind", type: "atom", opts: %{values: ["info", "danger"]}},
      %{name: "free_atom", type: "atom"},
      %{name: "items", type: "list"},
      %{name: "params", type: "map"},
      %{name: "slug", type: "any"},
      %{name: "id", type: "string"},
      %{name: "current_user", type: "any"},
      %{name: "visitor_key", type: "any"},
      %{name: "rest", type: "global"}
    ]

    test "casts each to its declared type" do
      given = %{
        "title" => "Hi",
        "count" => "3",
        "ratio" => "1.5",
        "open" => true,
        "size" => "large",
        "kind" => "danger",
        "slug" => "a-post"
      }

      assert ContentComponents.cast(@declared, given) == %{
               title: "Hi",
               count: 3,
               ratio: 1.5,
               open: true,
               size: "large",
               kind: :danger,
               slug: "a-post"
             }
    end

    test "reads a written boolean" do
      assert ContentComponents.cast(@declared, %{"open" => "false"}) == %{open: false}
      assert ContentComponents.cast(@declared, %{"open" => "yes"}) == %{}
    end

    test "drops what does not cast" do
      given = %{"count" => "three", "ratio" => "1.5x", "size" => "huge", "kind" => "boom"}

      assert ContentComponents.cast(@declared, given) == %{}
    end

    test "never takes an atom the component did not list" do
      assert ContentComponents.cast(@declared, %{"free_atom" => "anything"}) == %{}
    end

    test "drops what the component never declared, and what a marker cannot write" do
      given = %{
        "phx-click" => "boom",
        "onclick" => "x",
        "items" => "a,b",
        "params" => "a=1",
        "id" => "mine",
        "current_user" => "admin",
        "visitor_key" => "somebody's",
        "rest" => "x",
        "title" => true
      }

      assert ContentComponents.cast(@declared, given) == %{}
    end

    @global [
      %{name: "label", type: "string"},
      %{
        name: "rest",
        type: "global",
        opts: %{"include" => ["circle", "disabled", "min", "href", "method", "onload"]}
      }
    ]

    test "a global attribute takes its include list and the HTML attributes every element has" do
      given = %{
        "label" => "Scan",
        "circle" => true,
        "disabled" => "true",
        "min" => "100",
        "aria-label" => "Scan the code",
        "data-state" => "idle",
        "role" => "switch",
        "title" => "Scan"
      }

      assert ContentComponents.cast(@global, given) == %{
               label: "Scan",
               rest: %{
                 :circle => true,
                 :disabled => true,
                 :min => "100",
                 "aria-label" => "Scan the code",
                 "data-state" => "idle",
                 "role" => "switch",
                 "title" => "Scan"
               }
             }
    end

    test "a global attribute never takes a handler, a style, LiveView's or a link's request" do
      given = %{
        "onclick" => "alert(1)",
        "onload" => "alert(1)",
        "OnMouseOver" => "alert(1)",
        "style" => "position:fixed",
        "phx-click" => "delete",
        "data-phx-link" => "redirect",
        "data-method" => "delete",
        "data-to" => "/admin",
        "data-csrf" => "x",
        "method" => "delete",
        "class" => "not-declared",
        "id" => "mine",
        "rest" => "x",
        "srcdoc" => "<script>",
        "disabled" => "false"
      }

      assert ContentComponents.cast(@global, given) == %{}
    end

    test "a link or a source only when it is a path or a web, mail or phone address" do
      safe = ["/docs", "#top", "docs/a", "https://example.com", "mailto:a@b.c", "tel:+1"]

      unsafe =
        [
          "javascript:alert(1)",
          " JavaScript:alert(1)",
          "java\tscript:alert(1)",
          "data:text/html,x",
          "vbscript:x"
        ]

      for href <- safe do
        assert ContentComponents.cast(@global, %{"href" => href}) == %{rest: %{href: href}}
      end

      for href <- unsafe do
        assert ContentComponents.cast(@global, %{"href" => href}) == %{}
      end
    end

    test "a component with no global attribute takes none" do
      assert ContentComponents.cast([%{name: "label", type: "string"}], %{"aria-label" => "x"}) ==
               %{}
    end
  end

  describe "cast/2 — a list or a map written as JSON" do
    @json [
      %{name: "nodes", type: "list"},
      %{name: "labels", type: "map"},
      %{name: "params", type: "map", opts: %{"default" => %{"__atom_map__" => [[":kind", "x"]]}}},
      %{name: "flags", type: "map", opts: %{"default" => %{"__atom_map__" => []}}},
      %{name: "option", type: "any"},
      %{name: "size", type: "any", opts: %{"values" => ["small", "large"]}},
      %{name: "title", type: "string"},
      %{name: "count", type: "integer"},
      %{name: "open", type: "boolean"}
    ]

    test "an array is a list, its objects records with atom keys, nested ones too" do
      given = %{
        "nodes" =>
          ~s([{"value":"src","label":"src","children":[{"value":"app","label":"app.ex"}]},3,"x",true,null])
      }

      assert ContentComponents.cast(@json, given) == %{
               nodes: [
                 %{
                   value: "src",
                   label: "src",
                   children: [%{value: "app", label: "app.ex"}]
                 },
                 3,
                 "x",
                 true,
                 nil
               ]
             }
    end

    test "an object a map attribute is keeps its keys as written" do
      assert ContentComponents.cast(@json, %{"labels" => ~s({"days":"d","hours":"h"})}) ==
               %{labels: %{"days" => "d", "hours" => "h"}}

      assert ContentComponents.cast(@json, %{"flags" => ~s({"open":true})}) ==
               %{flags: %{"open" => true}}
    end

    test "the object of a map attribute whose default has atom keys has atom keys" do
      assert ContentComponents.cast(@json, %{"params" => ~s({"kind":"badge"})}) ==
               %{params: %{kind: "badge"}}
    end

    test "makes no atom: a key no atom has the name of stays a string, and so does a value" do
      key = "probe_key_#{System.unique_integer([:positive])}"
      value = "probe_value_#{System.unique_integer([:positive])}"

      assert %{nodes: [record]} =
               ContentComponents.cast(@json, %{
                 "nodes" => ~s([{"#{key}":"#{value}","label":"#{value}"}])
               })

      assert record == %{key => value, :label => value}
      assert_raise ArgumentError, fn -> String.to_existing_atom(key) end
      assert_raise ArgumentError, fn -> String.to_existing_atom(value) end
    end

    test "a key starting with __ is always a string, so no record is a struct" do
      assert %{nodes: [record]} =
               ContentComponents.cast(@json, %{
                 "nodes" => ~s([{"__struct__":"Elixir.Phoenix.LiveView.JS","__meta__":null}])
               })

      assert record == %{"__struct__" => "Elixir.Phoenix.LiveView.JS", "__meta__" => nil}
    end

    test "an any attribute takes an array or an object, and every other value as written" do
      assert ContentComponents.cast(@json, %{"option" => ~s({"series":[{"type":"line"}]})}) ==
               %{option: %{"series" => [%{type: "line"}]}}

      assert ContentComponents.cast(@json, %{"option" => ~s( ["a","b"])}) ==
               %{option: ["a", "b"]}

      for written <- ["{draft", "[&_p]:mt-2", "12", ~s("quoted"), "plain text", ""] do
        assert ContentComponents.cast(@json, %{"option" => written}) == %{option: written}
      end
    end

    test "an any attribute that lists its values is never read as JSON" do
      assert ContentComponents.cast(@json, %{"size" => ~s(["small"])}) == %{}
      assert ContentComponents.cast(@json, %{"size" => "small"}) == %{size: "small"}
    end

    test "drops a list or a map that is not JSON of its kind, or a bare key" do
      for written <- ["[1,2", ~s([{"a":}]), "a,b", "1", "", ~s({"a":1}), true] do
        assert ContentComponents.cast(@json, %{"nodes" => written}) == %{},
               "list from #{inspect(written)}"
      end

      for written <- ["{", ~s(["a"]), "days=d", true] do
        assert ContentComponents.cast(@json, %{"labels" => written}) == %{},
               "map from #{inspect(written)}"
      end
    end

    test "takes a value up to 32 KB as written, and none larger" do
      fits = "[" <> String.duplicate(~s("x",), 8190) <> ~s("x"]) <> String.duplicate(" ", 3)
      assert byte_size(fits) == 32_768
      assert %{nodes: nodes} = ContentComponents.cast(@json, %{"nodes" => fits})
      assert length(nodes) == 8191

      assert ContentComponents.cast(@json, %{"nodes" => fits <> " "}) == %{}
      assert ContentComponents.cast(@json, %{"option" => fits <> " "}) == %{option: fits <> " "}
    end

    test "takes a value up to 8 arrays and objects deep, and none deeper" do
      eight = String.duplicate("[", 7) <> ~s({"a":1}) <> String.duplicate("]", 7)
      nine = String.duplicate("[", 8) <> ~s({"a":1}) <> String.duplicate("]", 8)

      assert %{nodes: [[[[[[[%{a: 1}]]]]]]]} = ContentComponents.cast(@json, %{"nodes" => eight})
      assert ContentComponents.cast(@json, %{"nodes" => nine}) == %{}
      assert ContentComponents.cast(@json, %{"option" => nine}) == %{option: nine}
    end

    test "a string, a number and a boolean are cast as before, JSON or not" do
      given = %{"title" => ~s([{"a":1}]), "count" => "[1]", "open" => "true"}

      assert ContentComponents.cast(@json, given) == %{title: ~s([{"a":1}]), open: true}
    end
  end

  describe "marker/3 — what Insert writes" do
    test "writes the attributes in name order and leaves blanks out" do
      assert ContentComponents.marker(
               "chelekom-alert",
               %{"title" => "Heads up", "size" => ""},
               nil
             ) ==
               ~s([[component chelekom-alert title="Heads up" /]])

      assert ContentComponents.marker("a", %{"z" => "1", "b" => "2"}, nil) ==
               ~s([[component a b="2" z="1" /]])
    end

    test "writes inner content between an opening and a closing marker" do
      assert ContentComponents.marker("a", %{}, "Read <b>this</b>") ==
               "[[component a]]Read <b>this</b>[[/component]]"

      assert ContentComponents.marker("a", %{}, "   ") == "[[component a /]]"
    end

    test "picks the quote a value does not hold" do
      assert ContentComponents.marker("a", %{"t" => ~s(say "hi")}, nil) ==
               ~s([[component a t='say "hi"' /]])

      assert ContentComponents.marker("a", %{"t" => ~s(it's "both")}, nil) ==
               ~s([[component a t="it's 'both'" /]])
    end

    test "writes a value's markup as entities, so it is not read as a tag" do
      assert ContentComponents.marker("a", %{"t" => "x < y & z"}, nil) ==
               ~s([[component a t="x &lt; y &amp; z" /]])
    end

    test "reads back as what was written" do
      attrs = %{"title" => ~s(It's "quoted" & <fine>), "count" => "3", "open" => "true"}
      marker = ContentComponents.marker("chelekom-alert", attrs, "<p>inner</p>")

      assert [%{name: "chelekom-alert", attrs: read, inner: "<p>inner</p>"}] = markers(marker)
      assert read["count"] == "3"
      assert read["open"] == "true"
      assert read["title"] == ~s(It's 'quoted' & <fine>)
    end

    test "refuses what it could not read back" do
      assert ContentComponents.marker("bad name", %{}, nil) == nil
      assert ContentComponents.marker("a", %{"phx-click" => "boom"}, nil) == nil
      assert ContentComponents.marker("a", %{"bad key" => "x"}, nil) == nil
      assert ContentComponents.marker("a", "not attributes", nil) == nil
      assert ContentComponents.marker(nil, %{}, nil) == nil
    end

    test "leaves out a value that is not text" do
      assert ContentComponents.marker("a", %{"t" => %{"nested" => "x"}}, nil) ==
               "[[component a /]]"
    end
  end

  describe "category/2 — the palette heading a component is listed under" do
    test "a kit's own type names it, under one spelling" do
      assert ContentComponents.category("acme-x", "forms") == "forms"
      assert ContentComponents.category("acme-x", "form") == "forms"
      assert ContentComponents.category("acme-x", "Navigations") == "navigation"
      assert ContentComponents.category("acme-x", "data display") == "data"
      assert ContentComponents.category("acme-x", "data-display") == "data"
      assert ContentComponents.category("chelekom-headless-code", "typography") == "text"
    end

    test "a general one is placed by the words of its name, read in order" do
      assert ContentComponents.category("chelekom-h2", "general") == "text"
      assert ContentComponents.category("chelekom-list-group", "general") == "text"
      assert ContentComponents.category("chelekom-table-content", "general") == "text"
      assert ContentComponents.category("chelekom-card-title", "general") == "layout"
      assert ContentComponents.category("chelekom-avatar-group", "general") == "media"
      assert ContentComponents.category("chelekom-button-link", nil) == "buttons"
      assert ContentComponents.category("chelekom-form-wrapper", "misc") == "forms"
    end

    test "a type of the kit's own keeps its name, and what nothing places is Other" do
      assert ContentComponents.category("acme-hero", "marketing") == "marketing"
      assert ContentComponents.category("acme-thing", "general") == "other"
      assert ContentComponents.category("acme-thing", nil) == "other"
    end

    test "sort_categories/1 puts text first, a kit's own after the known ones, Other last" do
      assert ContentComponents.sort_categories(~w(other forms zebra marketing media text forms)) ==
               ~w(text media forms marketing zebra other)
    end

    test "category_label/1 names a kit's own heading from its words" do
      assert ContentComponents.category_label("text") == "Text"
      assert ContentComponents.category_label("data_display") == "Data display"
    end
  end

  describe "slot_marker/3" do
    test "writes a slot entry as a component marker is written" do
      assert ContentComponents.slot_marker("source", %{"src" => "/a.mp4", "type" => ""}, nil) ==
               ~s([[slot source src="/a.mp4" /]])

      assert ContentComponents.slot_marker("item", %{"title" => "Q"}, "The <b>answer</b>") ==
               ~s([[slot item title="Q"]]The <b>answer</b>[[/slot]])

      assert ContentComponents.slot_marker("bad name", %{}, nil) == nil
    end
  end

  describe "inert/3 — a setting the others switch off" do
    defp clause(helper, discriminators),
      do: %{
        "name" => helper,
        "discriminators" =>
          for({axis, values} <- discriminators, do: %{"axis" => axis, "values" => values})
      }

    defp boxed(template) do
      ContentComponents.entry(%{
        name: "probe-box",
        description: nil,
        type: nil,
        stateful: false,
        site_id: nil,
        examples: [],
        template: template,
        slots: [%{"name" => "inner_block", "opts" => %{}}],
        attrs: [
          %{
            "name" => "variant",
            "type" => "string",
            "opts" => %{"default" => "base", "values" => ~w(base default)}
          },
          %{
            "name" => "color",
            "type" => "string",
            "opts" => %{"default" => "white", "values" => ~w(white dark)}
          },
          %{
            "name" => "size",
            "type" => "string",
            "opts" => %{"default" => "small", "values" => ~w(small large)}
          }
        ],
        helpers: [
          clause("color_variant", [{"variant", ["base"]}]),
          clause("color_variant", [{"variant", ["default"]}, {"color", ["white"]}]),
          clause("color_variant", [{"variant", ["default"]}, {"color", ["dark"]}]),
          clause("color_variant", []),
          clause("size_class", [{"size", ["small"]}]),
          clause("size_class", [{"size", ["large"]}])
        ]
      })
    end

    @template ~S|<div class={[color_variant(@variant, @color), size_class(@size)]}>{render_slot(@inner_block)}</div>|

    test "is the clause the others pick, when it matches every value of the setting alike" do
      box = boxed(@template)

      assert ContentComponents.inert(box, "color", %{}) == %{"variant" => "base"}

      assert ContentComponents.inert(box, "color", %{"variant" => "base", "size" => "large"}) ==
               %{"variant" => "base"}

      assert ContentComponents.inert(box, "color", %{"variant" => "default"}) == nil
      assert ContentComponents.inert(box, "variant", %{}) == nil
      assert ContentComponents.inert(box, "size", %{}) == nil
    end

    test "is nothing it cannot tell: a setting the template uses anywhere else" do
      box =
        boxed(
          ~S|<div class={[color_variant(@variant, @color), size_class(@size)]} data-c={@color}></div>|
        )

      assert ContentComponents.inert(box, "color", %{}) == nil
    end

    test "is nothing a component with no such helpers can say" do
      plain = %{boxed(@template) | switches: %{helpers: [], through: []}}

      assert ContentComponents.inert(plain, "color", %{}) == nil
      assert ContentComponents.inert(%{}, "color", %{}) == nil
    end
  end

  describe "read/1 and write/1 — a marker as a tree" do
    @card ~s([[component card padding="small"]][[component card-title title="Hi" /]]Some <b>text</b>[[slot item label="One"]]first [[component badge /]][[/slot]][[slot item /]][[/component]])

    test "reads the components and slot entries a marker holds, in order" do
      assert {:ok,
              %{
                name: "card",
                attrs: %{"padding" => "small"},
                parts: [
                  {:component, %{name: "card-title", attrs: %{"title" => "Hi"}, parts: []}},
                  {:text, "Some <b>text</b>"},
                  {:slot,
                   %{
                     name: "item",
                     attrs: %{"label" => "One"},
                     parts: [
                       {:text, "first "},
                       {:component, %{name: "badge", attrs: %{}, parts: []}}
                     ]
                   }},
                  {:slot, %{name: "item", attrs: %{}, parts: []}}
                ]
              }} = ContentComponents.read(@card)
    end

    test "writes back the marker it read" do
      {:ok, tree} = ContentComponents.read(@card)

      assert ContentComponents.write(tree) == @card
      assert ContentComponents.read("<p>" <> @card <> "</p>") == {:ok, tree}
    end

    test "writes back a marker holding JSON as it was written" do
      marker =
        ~s([[component tree labels='{"days":"d &amp; n"}' nodes='[{"label":"it\\u0027s","value":"a"}]' /]])

      {:ok, tree} = ContentComponents.read(marker)

      assert tree.attrs["nodes"] == ~s([{"label":"it\\u0027s","value":"a"}])
      assert ContentComponents.write(tree) == marker
    end

    test "a changed tree writes the change" do
      {:ok, tree} = ContentComponents.read(~s([[component row]][[component a /]][[/component]]))

      tree = %{
        tree
        | parts: tree.parts ++ [{:component, %{name: "b", attrs: %{"k" => "v"}, parts: []}}]
      }

      assert ContentComponents.write(tree) ==
               ~s([[component row]][[component a /]][[component b k="v" /]][[/component]])
    end

    test "is not one marker" do
      assert ContentComponents.read("<p>text</p>") == :error
      assert ContentComponents.read("[[component a /]][[component b /]]") == :error
      assert ContentComponents.read("text [[component a /]]") == :error
      assert ContentComponents.read(nil) == :error
    end

    test "a tree holding a name a marker cannot carry writes nothing" do
      tree = %{
        name: "row",
        attrs: %{},
        parts: [{:component, %{name: "bad name", attrs: %{}, parts: []}}]
      }

      assert ContentComponents.write(tree) == nil
    end
  end

  describe "segments/1 — what the editor holds as blocks" do
    defp joined(segments),
      do:
        Enum.map_join(segments, fn
          {:html, html} -> html
          {:component, c} -> c.source
        end)

    test "content with no marker is one piece of HTML" do
      assert ContentComponents.segments("<p>Just text</p>") == [{:html, "<p>Just text</p>"}]
    end

    test "a marker alone in its paragraph is a block, the paragraph with it" do
      marker = ~s([[component chelekom-alert title="Heads up"]]Read <b>this</b>[[/component]])
      html = "<p>Intro</p><p>#{marker}</p><p>After</p>"

      assert ContentComponents.segments(html) == [
               {:html, "<p>Intro</p>"},
               {:component,
                %{
                  name: "chelekom-alert",
                  attrs: %{"title" => "Heads up"},
                  inner: "Read <b>this</b>",
                  marker: marker,
                  source: "<p>#{marker}</p>"
                }},
               {:html, "<p>After</p>"}
             ]
    end

    test "a marker inside no element is a block" do
      html = "<p>Intro</p>\n[[component chelekom-badge /]]"

      assert [
               {:html, "<p>Intro</p>\n"},
               {:component, %{marker: "[[component chelekom-badge /]]"}}
             ] =
               ContentComponents.segments(html)
    end

    test "a marker sharing its paragraph stays in the HTML" do
      html = "<p>Hello [[component chelekom-badge /]] world</p>"

      assert ContentComponents.segments(html) == [{:html, html}]
    end

    test "a marker in a list item's text, or in code, stays in the HTML" do
      html = "<ul><li>One [[component a /]]</li></ul><pre>[[component b /]]</pre>"

      assert ContentComponents.segments(html) == [{:html, html}]
    end

    test "a paragraph inside a quote holding only a marker is a block" do
      html = "<blockquote><p>[[component a /]]</p></blockquote>"

      assert [
               {:html, "<blockquote>"},
               {:component, %{name: "a", source: "<p>[[component a /]]</p>"}},
               {:html, "</blockquote>"}
             ] = ContentComponents.segments(html)
    end

    test "joined back in order, the pieces are the content they came from" do
      for html <- [
            "<p>a</p>",
            "<p>[[component a /]]</p>",
            "<p>x</p><p> [[component a k='v']]<i>in</i>[[/component]] </p><p>y</p>",
            "[[component a /]][[component b /]]<h2>t</h2>\n[[component c x=1 /]]",
            "<p>inline [[component a /]]</p><p>[[component b]]open",
            "<div><p>[[component a /]]</p></div><img src=\"x.png\"><p>[[component b /]]</p>"
          ] do
        assert html |> ContentComponents.segments() |> joined() == html
      end
    end

    test "a marker holding others is one block, its marker the whole of it" do
      marker = "[[component row]][[component a /]][[component b]]x[[/component]][[/component]]"

      assert [
               {:html, "<p>i</p>"},
               {:component, %{name: "row", marker: ^marker, source: ^marker}}
             ] = ContentComponents.segments("<p>i</p>" <> marker)
    end

    test "each block's marker is the marker as written" do
      html = ~s(<p>[[component a title=&quot;Hi&quot; /]]</p>)

      assert [{:component, %{marker: ~s([[component a title=&quot;Hi&quot; /]]), attrs: attrs}}] =
               ContentComponents.segments(html)

      assert attrs == %{"title" => "Hi"}
    end
  end
end
