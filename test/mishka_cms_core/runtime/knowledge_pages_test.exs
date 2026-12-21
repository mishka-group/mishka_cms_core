# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.KnowledgePagesTest do
  @moduledoc """
  Why a search of the site's pages through Mishka Automation's Knowledge
  (`MishkaCmsCore.Runtime.KnowledgePages`) answers no more than a visitor of the site reads: the
  source names a read that exists with the fields it reads, the system's read of it (what
  Knowledge indexes) holds only live pages at an address of their own, and the read as the reader
  (what Knowledge asks of every candidate before it answers it) keeps out a locked page from a
  reader its lock does not open for, wildcards included, and every page of another site.

  Automation is not a dependency of the core, so the two reads here are Knowledge's own, written
  out. `async: false`: a page's write queues its compile, and the site's languages are read from
  process-global caches.
  """
  use MishkaCmsCore.DataCase, async: false

  require Ash.Query

  alias MishkaCmsCore.Runtime.{KnowledgePages, Page}
  alias MishkaCmsCore.Runtime.Resources.Calculations.PageText

  @moduletag :integration

  @source KnowledgePages.source()

  defp page!(site, attrs),
    do: create_page!([site_id: site.id, active: true, permissions: []] ++ attrs)

  # Knowledge's read to index: the system's, every page as its sweep reads them.
  defp indexed(site) do
    Page
    |> Ash.Query.for_read(@source.read, %{}, tenant: site.id, authorize?: false)
    |> Ash.read!(page: false)
    |> ids()
  end

  # Knowledge's read of one record to index it, its text loaded.
  defp record(site, page) do
    Page
    |> Ash.Query.for_read(@source.read, %{}, tenant: site.id, authorize?: false)
    |> Ash.Query.filter(id == ^page.id)
    |> Ash.Query.load(:plain_text)
    |> Ash.read_one!()
  end

  # Knowledge's read of the candidates as the reader, on the reader's site, nothing selected.
  defp readable(site, reader, pages) do
    ids = Enum.map(pages, & &1.id)

    Page
    |> Ash.Query.for_read(@source.read, %{}, actor: reader, tenant: site.id)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([])
    |> Ash.read!(page: false)
    |> ids()
  end

  defp ids(rows), do: rows |> Enum.map(& &1.id) |> Enum.sort()

  test "names a read of the site's pages and the fields it reads" do
    assert %{type: :read} = Ash.Resource.Info.action(Page, @source.read)
    assert {:locks, lock} = @source.reach
    assert Ash.Resource.Info.attribute(Page, lock).type == {:array, Ash.Type.String}
    assert Ash.Resource.Info.attribute(Page, @source.title)
    assert Ash.Resource.Info.attribute(Page, :updated_at)

    assert [:description, :plain_text] = @source.text
    assert Ash.Resource.Info.attribute(Page, :description)
    assert Ash.Resource.Info.calculation(Page, :plain_text).type == Ash.Type.String

    assert {KnowledgePages, :url, []} = @source.url
  end

  test "is what the plugin adds to the event, after what was there" do
    assert {:reply, %{maps: [%{key: "other"}, source]}} =
             KnowledgePages.call(%{modules: [], maps: [%{key: "other"}]})

    assert source == @source
    assert {:reply, %{}} = KnowledgePages.call(%{})
  end

  test "a page's text is the words its template shows, no code, script or style" do
    template = """
    <div class="hero">
      <h1>Tom &amp; Jerry</h1>
      <p>A <b>bold</b> cat. {@title}</p>
      <%= if @show do %><p>Hidden branch</p><% end %>
      <script>window.secret = 1</script>
      <style>.x { color: red }</style>
      <!-- a note to the author -->
      <.component component_name="doc-callout">Read the guide</.component>
    </div>
    """

    text = PageText.text(template)

    assert text =~ "Tom & Jerry"
    assert text =~ "bold"
    assert text =~ "Read the guide"
    refute text =~ "@title"
    refute text =~ "secret"
    refute text =~ "color"
    refute text =~ "note to the author"
    assert PageText.text("<div><p>unclosed</div>") == nil
  end

  describe "a search finds" do
    setup do
      site = create_site!()
      other = create_site!()

      pages = %{
        live: page!(site, path: "/about", template: "<h1>About us</h1>"),
        language: page!(site, path: "/:lang/pricing"),
        locked: page!(site, path: "/members", permissions: ["members:read"]),
        off: page!(site, path: "/off", active: false),
        pattern: page!(site, path: "/news/:slug"),
        archived: page!(site, path: "/gone"),
        elsewhere: page!(other, path: "/about")
      }

      Ash.destroy!(pages.archived, tenant: site.id, authorize?: false)

      %{site: site, other: other, pages: pages}
    end

    test "only the live pages at an address of their own are indexed", %{site: site} = ctx do
      %{live: live, language: language, locked: locked} = ctx.pages

      assert indexed(site) == ids([live, language, locked])
      assert record(site, live).plain_text == "About us"
      assert KnowledgePages.url(record(site, live), site.id) =~ ~r"^(/en)?/about$"
      assert indexed(ctx.other) == ids([ctx.pages.elsewhere])
    end

    test "a locked page only for a reader its lock opens for", %{site: site, pages: pages} do
      candidates = Map.values(pages)
      open = ids([pages.live, pages.language])
      member = create_user_with_permissions!(["members:read"], site_id: site.id)
      wide = create_user_with_permissions!(["members:*"], site_id: site.id)
      stranger = create_user_with_permissions!(["staff:read"], site_id: site.id)

      assert readable(site, nil, candidates) == open
      assert readable(site, stranger, candidates) == open

      for reader <- [member, wide],
          do:
            assert(
              readable(site, reader, candidates) ==
                ids([pages.live, pages.language, pages.locked])
            )
    end

    test "never a page of another site, whoever reads", %{site: site, other: other} = ctx do
      reader = create_user_with_permissions!(["*"], site_id: site.id)
      elsewhere = [ctx.pages.elsewhere]

      assert readable(site, reader, elsewhere) == []
      assert readable(site, nil, elsewhere) == []
      assert readable(other, nil, elsewhere) == ids(elsewhere)
    end
  end
end
