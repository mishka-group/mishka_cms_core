# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SeoTagsTest do
  @moduledoc """
  A stored head tag never runs a script, for anyone: the head drops a tag that could
  (`Seo.head/2`), and every create and update of a page, a layout and their drafts refuses one with
  a sentence that names it (`Validations.SeoTags`). The head is drawn here as the host's
  `page_head/1` draws it: every `meta` and every `link` of `tags`, its attributes spread on it.
  """
  use MishkaCmsCore.DataCase, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias MishkaCmsCore.Runtime.{Layout, LayoutDraft, Page, PageDraft, Seo}

  @base "https://seo-tags.test"
  @resources [Page, PageDraft, Layout, LayoutDraft]

  @refused [
    {%{tag: "script", attrs: %{"src" => "https://evil.test/a.js"}, content: "alert(1)"},
     "<script>"},
    {%{tag: "base", attrs: %{"href" => "https://evil.test/"}}, "<base>"},
    {%{tag: "iframe", attrs: %{"srcdoc" => "<script>alert(1)</script>"}}, "<iframe>"},
    {%{tag: "meta", attrs: %{"name" => "author", "onclick" => "alert(1)"}, content: "Ada"},
     ~s|<meta onclick="alert(1)">|},
    {%{tag: "meta", attrs: %{"name" => "author", "OnLoad" => "alert(1)"}, content: "Ada"},
     ~s|<meta OnLoad="alert(1)">|},
    {%{tag: "meta", attrs: %{"name" => "author", "data-x onclick" => "alert(1)"}, content: "Ada"},
     ~s|<meta data-x onclick="alert(1)">|},
    {%{tag: "meta", attrs: %{"name" => "author", "srcdoc" => "<p></p>"}, content: "Ada"},
     ~s|<meta srcdoc="<p></p>">|},
    {%{tag: "meta", attrs: %{"http-equiv" => "refresh"}, content: "0;url=https://evil.test"},
     ~s|<meta http-equiv="refresh">|},
    {%{tag: "META", attrs: %{"HTTP-EQUIV" => " Refresh "}, content: "0;url=javascript:alert(1)"},
     ~s|<meta http-equiv=" Refresh ">|},
    {%{tag: "link", attrs: %{"rel" => "stylesheet", "href" => "javascript:alert(1)"}},
     ~s|<link href="javascript:alert(1)">|},
    {%{tag: "link", attrs: %{"rel" => "icon", "href" => " JaVa\tScRiPt:alert(1)"}},
     ~s|<link href=" JaVa\tScRiPt:alert(1)">|},
    {%{tag: "link", attrs: %{"rel" => "icon", "href" => "data:text/html,<script>1</script>"}},
     ~s|<link href="data:text/html,<script>1</script>">|},
    {%{tag: "meta", attrs: %{"property" => "og:url"}, content: "javascript:alert(1)"},
     ~s|<meta content="javascript:alert(1)">|},
    {%{tag: "meta", attrs: %{"name" => "twitter:image"}, content: "vbscript:msgbox(1)"},
     ~s|<meta content="vbscript:msgbox(1)">|}
  ]

  @shared [
    %{tag: "meta", attrs: %{"property" => "og:title"}, content: "The studio"},
    %{tag: "meta", attrs: %{"property" => "og:image"}, content: "/a.png"},
    %{tag: "meta", attrs: %{"name" => "twitter:card"}, content: "summary_large_image"},
    %{tag: "meta", attrs: %{"name" => "twitter:site"}, content: "@studio"},
    %{tag: "meta", attrs: %{"name" => "description"}, content: "JavaScript: the good parts"},
    %{tag: "meta", attrs: %{"http-equiv" => "X-UA-Compatible"}, content: "IE=edge"},
    %{tag: "link", attrs: %{"rel" => "preconnect", "href" => "https://fonts.test"}},
    %{tag: "link", attrs: %{"rel" => "preload", "href" => "/f.woff2", "data-weight" => 400}},
    %{tag: "link", attrs: %{"rel" => "alternate", "hreflang" => "ar", "href" => "/ar/about"}},
    %{tag: "title", attrs: %{}, content: "{{page.title}} · Studio"}
  ]

  setup do
    site = create_site!()
    master = create_user_with_permissions!(["admin:dashboard:runtime:page"])
    %{site: site, master: master}
  end

  describe "the head" do
    test "draws no tag that could run a script or send the visitor away", %{site: site} do
      for {tag, markup} <- @refused do
        html = rendered_head(site, [tag])

        for needle <- ~w(evil.test alert msgbox srcdoc <base <iframe refresh script) do
          refute html =~ needle, "#{markup} rendered #{needle}: #{html}"
        end
      end
    end

    test "draws each og:, twitter: and link tag a page shares itself with", %{site: site} do
      doc = site |> rendered_head(@shared) |> LazyHTML.from_fragment()

      assert attr(doc, ~s(meta[property="og:title"]), "content") == ["The studio"]
      assert attr(doc, ~s(meta[property="og:image"]), "content") == ["#{@base}/a.png"]
      assert attr(doc, ~s(meta[name="twitter:card"]), "content") == ["summary_large_image"]
      assert attr(doc, ~s(meta[name="twitter:site"]), "content") == ["@studio"]
      assert attr(doc, ~s(meta[name="description"]), "content") == ["JavaScript: the good parts"]
      assert attr(doc, ~s(meta[http-equiv="X-UA-Compatible"]), "content") == ["IE=edge"]
      assert attr(doc, ~s(link[rel="preconnect"]), "href") == ["https://fonts.test"]
      assert attr(doc, ~s(link[rel="preload"]), "data-weight") == ["400"]
      assert attr(doc, ~s(link[rel="alternate"][hreflang="ar"]), "href") == ["#{@base}/ar/about"]
    end
  end

  describe "refused_tag/1" do
    test "names the first tag a head cannot carry as its markup" do
      for {tag, markup} <- @refused do
        assert Seo.refused_tag(@shared ++ [tag]) == markup
      end

      assert Seo.refused_tag(@shared) == nil

      assert Seo.refused_tag([%{"tag" => "link", "attrs" => %{"href" => "javascript:x"}}]) =~
               "href"
    end
  end

  describe "a write of seo_tags" do
    test "is refused by every create and update, master twins included", ctx do
      writes =
        for resource <- @resources,
            action <- Ash.Resource.Info.actions(resource),
            action.type in [:create, :update],
            :seo_tags in action.accept,
            do: {resource, action}

      assert length(writes) >= 8

      for {resource, action} <- writes, {tag, markup} <- @refused do
        message = ctx |> changeset(resource, action, [tag]) |> refusal()

        assert message =~ markup, "#{inspect(resource)}.#{action.name}: #{inspect(message)}"
        assert message =~ "cannot be a head tag"
      end
    end

    test "keeps every og:, twitter: and link tag a page shares itself with", ctx do
      for resource <- @resources,
          action <- Ash.Resource.Info.actions(resource),
          action.type in [:create, :update],
          :seo_tags in action.accept do
        assert ctx |> changeset(resource, action, @shared) |> refusal() == nil
      end
    end

    test "is checked only when the list changes", %{site: site} do
      page = create_page!(site_id: site.id, seo_tags: @shared)

      assert {:ok, page} =
               page
               |> Ash.Changeset.for_update(:update, %{title: "Renamed"}, tenant: site.id)
               |> Ash.update(authorize?: false)

      assert {:error, %Ash.Error.Invalid{} = error} =
               page
               |> Ash.Changeset.for_update(:update, %{seo_tags: [hd(@refused) |> elem(0)]},
                 tenant: site.id
               )
               |> Ash.update(authorize?: false)

      assert Exception.message(error) =~ "<script> cannot be a head tag"
      assert Ash.reload!(page, tenant: site.id, authorize?: false).seo_tags |> length() == 10
    end
  end

  defp changeset(ctx, resource, %{type: :create} = action, tags),
    do:
      Ash.Changeset.for_create(resource, action.name, %{seo_tags: tags},
        actor: ctx.master,
        tenant: ctx.site.id
      )

  defp changeset(ctx, resource, %{type: :update} = action, tags) do
    resource
    |> struct(id: Ash.UUID.generate(), site_id: ctx.site.id, seo_tags: [])
    |> Ash.Changeset.for_update(action.name, %{seo_tags: tags},
      actor: ctx.master,
      tenant: ctx.site.id
    )
  end

  defp refusal(changeset) do
    Enum.find_value(changeset.errors, fn
      %{field: :seo_tags, message: message} when is_binary(message) -> message
      _other -> nil
    end)
  end

  defp rendered_head(site, tags) do
    head =
      Seo.head(
        %{
          title: "About",
          description: nil,
          image: nil,
          type: "website",
          url: "#{@base}/en/about",
          language: "en",
          tags: [],
          schema: [],
          vars: %{},
          site_id: site.id
        },
        base: @base,
        layers: [tags, []]
      )

    assigns = %{seo: head}

    rendered_to_string(~H"""
    <meta :for={{"meta", attrs} <- @seo.tags} {attrs} data-mishka-seo />
    <link :for={{"link", attrs} <- @seo.tags} {attrs} data-mishka-seo />
    """)
  end

  defp attr(doc, selector, name), do: doc |> LazyHTML.query(selector) |> LazyHTML.attribute(name)
end
