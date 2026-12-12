# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.DraftsTest do
  @moduledoc """
  The draft façade's own rules, as against the resources'.

  Everything here is about the CAP: one row per editing session means the count grows with use, so
  the façade drops the oldest as a new one is made. The resources themselves are uncapped on
  purpose — a migration, a seed or a test may write as many as it likes — which is why these tests
  go through `Drafts` rather than through `Ash.create`.
  """
  use MishkaCmsCore.DataCase
  use ExUnit.Case, async: false
  import MishkaCmsCore.Test.Factory
  @moduletag :integration

  alias MishkaCmsCore.Runtime.Authoring.Drafts
  alias MishkaCmsCore.Runtime.Authoring.ElementCss
  alias MishkaCmsCore.Runtime.Authoring.PageStarter
  alias MishkaCmsCore.Runtime.Authoring.Section
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.PageDraft

  require Ash.Query

  setup do
    site = create_site!()
    page = create_page!(site_id: site.id)
    master = create_user_with_permissions!(["*"])

    {:ok, site: site, page: page, master: master}
  end

  defp save!(page, actor, label) do
    {:ok, draft} = Drafts.save_as("page", page, nil, "<p>#{label}</p>", actor, nil, label, nil)
    draft
  end

  defp labels(page, actor), do: "page" |> Drafts.list(page, actor) |> Enum.map(& &1.label)

  # An error page's draft keeps one template per status, so an assertion about a template has to say
  # which status it is reading — the whole hazard here is work arriving under the wrong one. The
  # entries are typed maps (`fields` constraint), so they read back with atom keys.
  defp by_status(draft) do
    Map.new(draft.error_pages, fn entry -> {entry.status, entry[:template]} end)
  end

  # THE ELEMENT CSS APPLIED IN DRAFT IS THE DRAFT'S OWN, written beside the markup that carries its
  # scope classes. It used to be held in the editor's memory alone, so the new-tab preview had the
  # class and no rule, and a reload of the editor lost it.
  describe "the element CSS a draft holds" do
    @css %{"pb-1a2b3c4d" => "color: crimson;"}

    test "is written with the markup when the editor hands it over", %{
      page: page,
      master: master
    } do
      {:ok, draft} =
        Drafts.autosave("page", page, ~s(<h1 class="pb-1a2b3c4d">Hi</h1>), master, nil, nil, nil,
          element_css: @css
        )

      assert reread(draft).element_css == @css
    end

    test "is kept by a write that hands none over", %{page: page, master: master} do
      {:ok, draft} =
        Drafts.autosave("page", page, "<p>one</p>", master, nil, nil, nil, element_css: @css)

      {:ok, _same} = Drafts.autosave("page", page, "<p>two</p>", master, draft.id, nil, nil)

      assert %{template: "<p>two</p>", element_css: @css} = reread(draft)
    end

    test "is replaced by the next map handed over, a cleared rule included", %{
      page: page,
      master: master
    } do
      {:ok, draft} =
        Drafts.autosave("page", page, "<p>one</p>", master, nil, nil, nil, element_css: @css)

      cleared = %{"pb-1a2b3c4d" => "", "pb-5e6f7a8b" => "&:hover { color: navy; }"}

      {:ok, _same} =
        Drafts.autosave("page", page, "<p>two</p>", master, draft.id, nil, nil,
          element_css: cleared
        )

      assert reread(draft).element_css == cleared
    end

    test "goes with a copy of the draft", %{page: page, master: master} do
      {:ok, draft} =
        Drafts.autosave("page", page, "<p>one</p>", master, nil, nil, nil, element_css: @css)

      {:ok, copy} = Drafts.save_as("page", page, draft, "<p>copy</p>", master, nil, "Copy", nil)
      assert copy.element_css == @css
    end

    # The editor names the open document with the element CSS it holds as the source, so a named
    # draft — a new one, or one written over — is the document as it stands, its CSS included.
    test "is what a named save's source holds, new or written over", %{
      page: page,
      master: master
    } do
      held = Map.put(page, :element_css, %{"pb-0f0f0f0f" => "padding: 2px;"})

      {:ok, named} = Drafts.save_as("page", page, held, "<p>named</p>", master, nil, "Named", nil)
      assert named.element_css == %{"pb-0f0f0f0f" => "padding: 2px;"}

      again = Map.put(page, :element_css, @css)

      {:ok, _over} =
        Drafts.save_as("page", page, again, "<p>again</p>", master, named.id, "Named", nil)

      assert reread(named).element_css == @css

      {:ok, _plain} =
        Drafts.save_as("page", page, nil, "<p>plain</p>", master, named.id, "Named", nil)

      assert reread(named).element_css == @css, "a save that handed no CSS dropped the draft's"
    end

    test "refuses CSS that would escape its element, as the editor's box does", %{
      page: page,
      master: master
    } do
      assert {:error, error} =
               Drafts.autosave("page", page, "<p>one</p>", master, nil, nil, nil,
                 element_css: %{"pb-1a2b3c4d" => "color: red; } body { display: none;"}
               )

      assert unmarked(Exception.message(error)) =~
               "That CSS has an error on line 1, column 13, at `}`: This `}` closes the block"

      assert {:error, _not_a_scope} =
               Drafts.autosave("page", page, "<p>one</p>", master, nil, nil, nil,
                 element_css: %{"body" => "color: red;"}
               )
    end

    test "is not a field publishing writes over the page", %{page: page, master: master} do
      {:ok, draft} =
        Drafts.autosave("page", page, "<p>one</p>", master, nil, nil, nil, element_css: @css)

      refute Map.has_key?(Drafts.carried("page", draft), :element_css)

      draft
      |> Ash.Changeset.for_update(:master_publish, %{}, actor: master)
      |> Ash.update!(actor: master)

      published =
        Ash.get!(MishkaCmsCore.Runtime.Page, page.id, action: :master_get, authorize?: false)

      assert published.template == "<p>one</p>"
    end

    test "is held by a layout's draft and an error page's draft alike", %{
      site: site,
      master: master
    } do
      layout =
        create_layout!(
          site_id: site.id,
          path: "/layouts/css-#{System.unique_integer([:positive])}"
        )

      error_page =
        create_error_page!(
          site_id: site.id,
          error_pages: [%{"status" => 404, "template" => "<p>Not found</p>", "layout" => %{}}]
        )

      {:ok, layout_draft} =
        Drafts.autosave("layout", layout, layout.template, master, nil, nil, nil,
          element_css: @css
        )

      {:ok, error_draft} =
        Drafts.autosave("error-page", error_page, "<p>Gone</p>", master, nil, nil, 404,
          element_css: @css
        )

      assert layout_draft.element_css == @css
      assert error_draft.element_css == @css
      assert Drafts.element_owner(layout_draft) == "layout-#{layout.id}"
      assert Drafts.element_owner(error_draft) == "error-page-#{error_page.id}"
    end

    # THE ADMIN'S DRAFT LIST PUBLISHES THROUGH THE DRAFT'S OWN `:publish`, not the editor, and that
    # wrote the markup with the scope classes and left their CSS behind in the draft it marked done.
    test "is written into its page's element-CSS row when the draft is published", %{
      site: site,
      page: page,
      master: master
    } do
      owner = "page-#{page.id}"
      {:ok, _rules} = ElementCss.put(master, site.id, owner, "pb-1a2b3c4d", "color: blue;")
      {:ok, _rules} = ElementCss.put(master, site.id, owner, "pb-5e6f7a8b", "margin: 1px;")
      {:ok, _rules} = ElementCss.put(master, site.id, owner, "pb-9c0d1e2f", "padding: 4px;")
      author = create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)

      {:ok, draft} =
        Drafts.autosave("page", page, ~s(<h1 class="pb-1a2b3c4d">Hi</h1>), master, nil, nil, nil,
          element_css: %{"pb-1a2b3c4d" => "color: crimson;", "pb-5e6f7a8b" => ""}
        )

      draft
      |> Ash.Changeset.for_update(:publish, %{}, actor: author, tenant: site.id)
      |> Ash.update!(actor: author)

      assert ElementCss.all(master, site.id, owner) == %{
               "pb-1a2b3c4d" => "color: crimson;",
               "pb-9c0d1e2f" => "padding: 4px;"
             }
    end

    test "is written into the row of the page a draft-only draft's publish creates", %{
      site: site,
      master: master
    } do
      draft =
        PageDraft
        |> Ash.Changeset.for_create(
          :create,
          %{
            name: "Fresh",
            title: "Fresh",
            path: "/fresh-css",
            template: ~s(<h1 class="pb-1a2b3c4d">Hi</h1>),
            element_css: @css
          },
          tenant: site.id,
          context: %{page_code: :package}
        )
        |> Ash.create!(authorize?: false)

      author = create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)

      draft
      |> Ash.Changeset.for_update(:publish, %{}, actor: author, tenant: site.id)
      |> Ash.update!(actor: author)

      page =
        MishkaCmsCore.Runtime.Page
        |> Ash.Query.for_read(:read_any)
        |> Ash.Query.filter(path == "/fresh-css" and site_id == ^site.id)
        |> Ash.read_one!(authorize?: false)

      assert ElementCss.all(master, site.id, "page-#{page.id}") == @css
    end

    test "is written into a layout's row and an error page's row when their drafts are published",
         %{site: site, master: master} do
      layout =
        create_layout!(
          site_id: site.id,
          path: "/layouts/css-#{System.unique_integer([:positive])}"
        )

      error_page =
        create_error_page!(
          site_id: site.id,
          error_pages: [%{"status" => 404, "template" => "<p>Not found</p>", "layout" => %{}}]
        )

      {:ok, layout_draft} =
        Drafts.autosave("layout", layout, layout.template, master, nil, nil, nil,
          element_css: @css
        )

      {:ok, error_draft} =
        Drafts.autosave("error-page", error_page, "<p>Gone</p>", master, nil, nil, 404,
          element_css: @css
        )

      for draft <- [layout_draft, error_draft] do
        draft
        |> Ash.Changeset.for_update(:master_publish, %{}, actor: master)
        |> Ash.update!(actor: master)
      end

      assert ElementCss.all(master, site.id, "layout-#{layout.id}") == @css
      assert ElementCss.all(master, site.id, "error-page-#{error_page.id}") == @css
    end

    test "is filed under the row of the document the draft was made from", %{
      page: page,
      master: master
    } do
      draft = save!(page, master, "Sitting")

      assert Drafts.element_owner(draft) == "page-#{page.id}"
      assert Drafts.element_owner(%{draft | source_page_id: nil}) == nil
      assert Drafts.element_owner(page) == nil
    end
  end

  defp reread(draft), do: Ash.get!(PageDraft, draft.id, action: :master_get, authorize?: false)

  describe "prune" do
    test "a document keeps the newest drafts and drops the rest", %{page: page, master: master} do
      for i <- 1..(Drafts.keep() + 3), do: save!(page, master, "Sitting #{i}")

      kept = labels(page, master)

      assert length(kept) == Drafts.keep()
      assert "Sitting #{Drafts.keep() + 3}" in kept
      refute "Sitting 1" in kept
      refute "Sitting 3" in kept
      assert "Sitting 4" in kept
    end

    # THE RESOURCE IS UNCAPPED, the façade is not: a seed or a migration may write more drafts than
    # one page of the list read holds (50). Listing only that page left the rest out of the editor's
    # picker and out of the prune, so the cap kept thirty rows instead of twenty.
    test "past one page of the list read, every draft is listed and the cap still holds", %{
      site: site,
      page: page,
      master: master
    } do
      first = save!(page, master, "Sitting 1")

      fields =
        Map.take(first, [:name, :title, :path, :template, :format, :source_page_id, :layout_id])

      create_many!(
        PageDraft,
        for(i <- 2..60, do: Map.put(fields, :label, "Sitting #{i}")),
        site.id
      )

      assert length(labels(page, master)) == 60

      Drafts.prune("page", page, master)
      assert length(labels(page, master)) == Drafts.keep()
    end

    test "under the cap nothing is dropped", %{page: page, master: master} do
      for i <- 1..3, do: save!(page, master, "Sitting #{i}")

      assert length(labels(page, master)) == 3
    end

    test "writing to an existing draft does not drop anything", %{page: page, master: master} do
      for i <- 1..Drafts.keep(), do: save!(page, master, "Sitting #{i}")
      [newest | _rest] = Drafts.list("page", page, master)

      {:ok, _same} =
        Drafts.autosave("page", page, "<p>again</p>", master, newest.id, newest.label, nil)

      kept = labels(page, master)
      assert length(kept) == Drafts.keep()
      assert "Sitting 1" in kept
    end

    test "another document's drafts are not counted or dropped", %{
      site: site,
      page: page,
      master: master
    } do
      other = create_page!(site_id: site.id)
      keeper = save!(other, master, "Elsewhere")

      for i <- 1..(Drafts.keep() + 2), do: save!(page, master, "Sitting #{i}")

      assert labels(other, master) == ["Elsewhere"]
      assert Ash.get!(PageDraft, keeper.id, action: :master_get, authorize?: false)
    end

    test "a published draft is left alone, because it is the record of a publish", %{
      site: site,
      page: page,
      master: master
    } do
      applied =
        PageDraft
        |> Ash.Changeset.for_create(
          :create,
          %{
            name: page.name,
            title: page.title,
            path: page.path,
            template: "<p>out</p>",
            source_page_id: page.id
          },
          tenant: site.id
        )
        |> Ash.create!(authorize?: false)
        |> Ash.Changeset.for_update(:publish, %{}, tenant: site.id)
        |> Ash.update!(authorize?: false)

      for i <- 1..(Drafts.keep() + 2), do: save!(page, master, "Sitting #{i}")

      assert length(labels(page, master)) == Drafts.keep()
      assert Ash.get!(PageDraft, applied.id, action: :master_get, authorize?: false).applied_at
    end

    test "a tenant prunes its own document the same way", %{site: site} do
      page = create_page!(site_id: site.id)
      tenant = create_user_with_permissions!(["*"], site_id: site.id)

      for i <- 1..(Drafts.keep() + 1), do: save!(page, tenant, "Sitting #{i}")

      assert length(labels(page, tenant)) == Drafts.keep()
      refute "Sitting 1" in labels(page, tenant)
    end
  end

  # PUBLISHING A DRAFT WRITES ITS FIELDS OVER THE LIVE PAGE — the inspector's draft picker lists the
  # editor's drafts beside its own — so a field the draft never took from the page comes back as its
  # default.
  describe "the fields a draft takes from its page" do
    setup %{site: site, page: original} do
      layout =
        create_layout!(
          site_id: site.id,
          path: "/layouts/drafts-#{System.unique_integer([:positive])}"
        )

      translation =
        create_page!(
          site_id: site.id,
          path: "/fa/drafts-#{System.unique_integer([:positive])}",
          language: "fa",
          language_group_id: original.id,
          layout_id: layout.id,
          section: "company",
          active: false,
          seo_tags: [%{tag: "meta", attrs: %{"name" => "description"}, content: "درباره"}]
        )

      %{translation: translation, layout: layout}
    end

    test "are every one its create accepts", %{translation: translation, master: master} do
      draft = save!(translation, master, "Sitting")

      assert %{language: "fa", section: "company", active: false} = draft
      assert draft.language_group_id == translation.language_group_id
      assert draft.layout_id == translation.layout_id
      assert [%{"content" => "درباره"}] = Enum.map(draft.seo_tags, &stringify/1)
    end

    test "so publishing one changes the template and nothing else", %{
      site: site,
      translation: translation,
      master: master
    } do
      translation
      |> save!(master, "Sitting")
      |> Ash.Changeset.for_update(:publish, %{}, tenant: site.id)
      |> Ash.update!(authorize?: false)

      published =
        Ash.get!(MishkaCmsCore.Runtime.Page, translation.id,
          action: :master_get,
          authorize?: false
        )

      kept = [:language, :language_group_id, :layout_id, :section, :active]

      assert published.template == "<p>Sitting</p>"
      assert Map.take(published, kept) == Map.take(translation, kept)
    end

    # AND A COPY TAKES THEM FROM THE DRAFT IT COPIES, not from the page as it stands today. The two
    # part company the moment anyone edits the live page — the Configuration form, another draft
    # published — and a fork that read the page handed the author a copy of today's settings under a
    # "Copied to …" flash. Publishing that copy then writes them back over the page.
    test "while a copy takes them from the draft it was made from", %{
      translation: translation,
      master: master
    } do
      draft = save!(translation, master, "Sitting")

      moved =
        translation
        |> Ash.Changeset.for_update(:master_update, %{section: "landing"},
          actor: master,
          authorize?: false
        )
        |> Ash.update!(authorize?: false)

      {:ok, copy} =
        Drafts.save_as("page", moved, draft, "<p>copied</p>", master, nil, "Sitting copy", nil)

      assert moved.section == "landing"
      assert copy.section == "company", "the copy took the page's section, not the draft's"
      assert copy.layout_id == draft.layout_id
      assert copy.template == "<p>copied</p>"
      assert copy.source_page_id == translation.id
    end

    # AND A FIELD THE DRAFT HAS NONE OF STAYS NONE. Filling a copy's blanks from the page makes it
    # something its source is not — this page had no layout when it was drafted and has one now — and
    # the two then publish differently, which is the one thing a copy may not do.
    test "while a field the draft has none of stays out of the copy", %{
      page: page,
      layout: layout,
      master: master
    } do
      draft = save!(page, master, "Sitting")
      refute draft.layout_id, "the fixture page already had a layout, so there is nothing to miss"

      given_a_layout =
        page
        |> Ash.Changeset.for_update(:master_update, %{layout_id: layout.id},
          actor: master,
          authorize?: false
        )
        |> Ash.update!(authorize?: false)

      {:ok, copy} =
        Drafts.save_as(
          "page",
          given_a_layout,
          draft,
          "<p>copied</p>",
          master,
          nil,
          "Sitting copy",
          nil
        )

      assert given_a_layout.layout_id == layout.id
      refute copy.layout_id, "the copy took a layout the draft it copies has never had"
    end
  end

  # AN ERROR PAGE'S DRAFT IS A SNAPSHOT OF EVERY STATUS IT DEFINES, so a write has to say which entry
  # it replaces. Everything above drives a page, where there is no such argument to get wrong, and
  # that is why nothing here caught the caller that left it off and wrote the 500 into the 404.
  describe "an error page's draft" do
    setup %{site: site} do
      error_page =
        create_error_page!(
          site_id: site.id,
          error_pages: [
            %{"status" => 404, "template" => "<p>Not found</p>", "layout" => %{}},
            %{"status" => 500, "template" => "<p>Boom</p>", "layout" => %{}}
          ]
        )

      %{error_page: error_page}
    end

    test "is written to the status it was given, and leaves the others as they were", %{
      error_page: error_page,
      master: master
    } do
      {:ok, draft} =
        Drafts.autosave("error-page", error_page, "<p>edited</p>", master, nil, "Sitting", 500)

      assert by_status(draft)[500] == "<p>edited</p>"
      assert by_status(draft)[404] == "<p>Not found</p>", "the edit landed on the wrong status"
    end

    # THE SECOND WRITE READS THE DRAFT, NOT THE RECORD. The first status's work exists only in the
    # draft, so taking the list from the live error page would put the published 500 back over it.
    test "and writing another status keeps what the first write put there", %{
      error_page: error_page,
      master: master
    } do
      {:ok, draft} =
        Drafts.autosave("error-page", error_page, "<p>edited</p>", master, nil, "Sitting", 500)

      {:ok, same} =
        Drafts.autosave(
          "error-page",
          error_page,
          "<p>fresh</p>",
          master,
          draft.id,
          "Sitting",
          404
        )

      assert same.id == draft.id
      assert by_status(same)[404] == "<p>fresh</p>"
      assert by_status(same)[500] == "<p>edited</p>", "the sitting's other status was rolled back"
    end

    # AND A COPY OF THE DRAFT KEEPS ALL FIVE. `error_pages` is one field like any other, so a create
    # that read the live record put the published markup back over every status but the one being
    # written — the author forked from the 404 and lost the 500 they had edited an hour earlier,
    # under a flash that said the draft had been copied.
    test "and a copy of it keeps the statuses the copy is not writing", %{
      error_page: error_page,
      master: master
    } do
      {:ok, draft} =
        Drafts.autosave("error-page", error_page, "<p>edited</p>", master, nil, "Sitting", 500)

      {:ok, copy} =
        Drafts.save_as(
          "error-page",
          error_page,
          draft,
          "<p>copied</p>",
          master,
          nil,
          "Sitting copy",
          404
        )

      assert by_status(copy)[404] == "<p>copied</p>"
      assert by_status(copy)[500] == "<p>edited</p>", "the copy rolled the other status back"
    end

    # AND THE STATUS CANNOT BE LEFT OFF THE CALL. A default for it is a caller writing the 404 by
    # accident — the editor's way out did exactly that — so both entry points take it, and a section
    # with one template answers `nil` at the call site rather than by saying nothing. The same rule
    # covers the source a copy is taken from: `save_as/8` asks for it, and a fork that forgets it is
    # a compile error rather than a copy of the live record. The autosave's options are the only
    # part either may leave off.
    test "and neither entry point has a shorter form to forget it in" do
      writes =
        Drafts.__info__(:functions)
        |> Enum.filter(fn {name, _arity} -> name in [:autosave, :save_as] end)

      assert writes == [autosave: 7, autosave: 8, save_as: 8]
    end
  end

  # AN AUTHOR WHO DELETES EVERYTHING HAS AN EMPTY TREE, which serializes to "". A template is never
  # empty in the database, so every autosave of it was refused ("Autosave is failing" for good) and
  # so was its publish. It is saved as the document a blank create starts with instead.
  describe "an emptied document" do
    # What the editor opens on, read back off the row that was written.
    defp reopened(section, record, status \\ nil),
      do: section |> Section.template(record, status: status) |> Tree.parse!()

    test "is saved as the born container, and reopens as a page nobody has started", %{
      page: page,
      master: master
    } do
      for markup <- ["", " \n "] do
        assert {:ok, draft} =
                 Drafts.autosave("page", page, markup, master, nil, "Emptied", nil)

        assert draft.template == PageStarter.blank(:page)
        assert PageStarter.empty?(reopened("page", draft))
      end
    end

    test "a layout keeps the container around the page it wraps", %{site: site, master: master} do
      layout = create_layout!(site_id: site.id)

      assert {:ok, draft} = Drafts.save_as("layout", layout, nil, "", master, nil, "Emptied", nil)
      assert draft.template == PageStarter.blank(:layout)
    end

    test "an error page's status takes the born container", %{site: site, master: master} do
      error_page =
        create_error_page!(
          site_id: site.id,
          error_pages: [%{"status" => 404, "template" => "<p>Not found</p>", "layout" => %{}}]
        )

      assert {:ok, draft} =
               Drafts.autosave("error-page", error_page, "", master, nil, "Emptied", 404)

      assert by_status(draft)[404] == PageStarter.blank(:page)
      assert PageStarter.empty?(reopened("error-page", draft, 404))
    end

    # A publish writes the same fields to the live record, through the resource's update. A
    # component has no drafts, so this is the only way its editor saves.
    test "and so is a publish of one, a component's included", %{page: page, site: site} do
      component = create_component!(site_id: site.id)

      for {section, record} <- [{"page", page}, {"component", component}] do
        published = publish!(section, record, "")

        assert published.template == PageStarter.blank(:page), section
        assert PageStarter.empty?(reopened(section, published)), section
      end
    end

    defp publish!(section, record, heex) do
      fields =
        section
        |> Section.save_fields(heex, [])
        |> Section.apply_fields(record)
        |> Map.new(fn {key, value} -> {String.to_existing_atom(key), value} end)

      record
      |> Ash.Changeset.for_update(:update, fields, tenant: record.site_id, authorize?: false)
      |> Ash.update!(authorize?: false)
    end
  end

  # A DRAFT REMEMBERS THE DOCUMENT IT WAS MADE FROM, as a hash, so the editor can say the original
  # changed since — a notice, nothing is blocked.
  describe "the original a draft was made from" do
    defp reread_page(page),
      do: Ash.get!(MishkaCmsCore.Runtime.Page, page.id, action: :read_any, authorize?: false)

    defp change_page!(page, attrs) do
      page
      |> Ash.Changeset.for_update(:update, attrs, tenant: page.site_id, authorize?: false)
      |> Ash.update!(authorize?: false)
    end

    test "is fingerprinted when the draft is made, the same way every time it is read", %{
      page: page,
      master: master
    } do
      draft = save!(page, master, "Fingerprinted")

      assert draft.source_hash == Drafts.hash("page", page)
      assert Drafts.hash("page", reread_page(page)) == Drafts.hash("page", page)
      refute Drafts.original_changed?("page", reread_page(page), draft)
      refute Drafts.original_changed?(draft)
    end

    test "says so once the original is changed, and only then", %{page: page, master: master} do
      draft = save!(page, master, "Before the change")
      changed = change_page!(page, %{title: "Changed elsewhere"})

      assert Drafts.original_changed?("page", changed, draft)
      assert Drafts.original_changed?(draft)
    end

    test "a copy of a draft is as old as that draft", %{page: page, master: master} do
      older = save!(page, master, "Older")
      changed = change_page!(page, %{title: "Changed after the older draft"})

      {:ok, copy} =
        Drafts.save_as("page", changed, older, "<p>copy</p>", master, nil, "Copy", nil)

      assert copy.source_hash == older.source_hash
      assert Drafts.original_changed?("page", changed, copy)
    end

    test "a draft with no fingerprint, or a published one, never says so", %{
      page: page,
      master: master
    } do
      draft = save!(page, master, "Quiet")
      changed = change_page!(page, %{title: "Changed"})

      refute Drafts.original_changed?("page", changed, %{draft | source_hash: nil})
      refute Drafts.original_changed?("page", changed, %{draft | status: :published})
    end

    # THE PAGE'S CODE IS NOT THE DRAFT'S TO WRITE. The editor's code drawer saves it to the page
    # itself while a draft is open, and publishing the draft leaves it where it is — so a change to
    # it is no change the draft would write over, and the notice said otherwise after every save.
    test "a change to the original's code is not one the draft writes over", %{
      page: page,
      master: master
    } do
      draft = save!(page, master, "Code beside it")

      changed =
        page
        |> Ash.Changeset.for_update(
          :update,
          %{events: [%{name: "saved_since", code: "{:noreply, socket}"}]},
          tenant: page.site_id,
          authorize?: false,
          context: %{page_code: :package}
        )
        |> Ash.update!(authorize?: false)

      refute Drafts.original_changed?("page", changed, draft)
      refute Drafts.original_changed?(draft)
    end
  end

  # WHAT A PUBLISH OF THE DRAFT PUTS ON THE PAGE, beside its markup. The editor publishes its working
  # copy straight to the page and then throws the draft away, so anything the draft held that this
  # list leaves out is gone: the layout, the SEO and the path an author chose in the draft were.
  describe "what publishing a draft carries" do
    defp drafted!(draft, attrs, actor) do
      draft
      |> Ash.Changeset.for_update(:master_update, attrs,
        actor: actor,
        context: %{page_code: :fork}
      )
      |> Ash.update!(actor: actor)
    end

    test "is every setting the draft holds and none of the page's code", %{
      site: site,
      page: page,
      master: master
    } do
      layout = create_layout!(site_id: site.id, name: "carried", path: "/layouts/carried")

      draft =
        page
        |> save!(master, "Carried")
        |> drafted!(
          %{
            layout_id: layout.id,
            title: "Carried title",
            path: "/carried",
            description: "Written in the draft.",
            seo_tags: [
              %{"tag" => "meta", "attrs" => %{"property" => "og:image"}, "content" => "/a.png"}
            ],
            permissions: ["admin:dashboard:runtime:page"],
            events: [%{name: "drafted", code: "{:noreply, socket}"}]
          },
          master
        )

      carried = Drafts.carried("page", draft)

      assert carried.layout_id == layout.id
      assert carried.title == "Carried title"
      assert carried.path == "/carried"
      assert carried.description == "Written in the draft."
      assert [%{"content" => "/a.png"}] = carried.seo_tags
      assert carried.permissions == ["admin:dashboard:runtime:page"]
      assert carried.template == draft.template

      for field <- MishkaCmsCore.Runtime.Authoring.CodeAccess.fields(),
          do: refute(Map.has_key?(carried, field), "#{field} is the page's code")
    end

    test "is what the draft's own publish writes over the page", %{
      site: site,
      page: page,
      master: master
    } do
      layout = create_layout!(site_id: site.id, name: "published", path: "/layouts/published")

      draft =
        page
        |> save!(master, "Published")
        |> drafted!(%{layout_id: layout.id, description: "Through the action."}, master)

      draft
      |> Ash.Changeset.for_update(:master_publish, %{}, actor: master)
      |> Ash.update!(actor: master)

      live = reread_page(page)

      for {field, value} <- Drafts.carried("page", draft),
          do: assert(Map.get(live, field) == value, "the publish wrote #{field} differently")
    end

    test "is nothing for a section that keeps no drafts", %{page: page} do
      assert Drafts.carried("component", page) == %{}
    end
  end

  # THE EDITOR'S OWN CHANGE TO THE ORIGINAL. A setting saved to the page itself while the editor has
  # a draft open is the same author's, made a second ago: told "the original was changed after this
  # draft was made", they were warned about themselves — and publishing the draft from the editor
  # would have put the draft's older setting back over the one they had just saved.
  describe "following the editor's own change to the original" do
    test "brings the setting into the draft and the draft back in step", %{
      site: site,
      page: page,
      master: master
    } do
      layout = create_layout!(site_id: site.id, name: "followed", path: "/layouts/followed")
      draft = save!(page, master, "Followed")
      saved = change_page!(page, %{layout_id: layout.id, description: "Saved to the page."})

      assert Drafts.original_changed?("page", saved, draft)

      assert {:ok, followed} = Drafts.follow("page", draft, page, saved, master)

      assert followed.layout_id == layout.id
      assert followed.description == "Saved to the page."
      assert followed.template == draft.template, "the draft's own markup was replaced"
      refute Drafts.original_changed?("page", saved, followed)
      refute Drafts.original_changed?(followed)
    end

    test "leaves a draft whose original someone else had already changed", %{
      page: page,
      master: master
    } do
      draft = save!(page, master, "Behind")
      elsewhere = change_page!(page, %{title: "Changed by someone else"})
      saved = change_page!(elsewhere, %{description: "Then saved here."})

      assert {:ok, same} = Drafts.follow("page", draft, elsewhere, saved, master)

      assert same.description == draft.description
      assert Drafts.original_changed?("page", saved, same)
    end

    test "carries the setting but keeps the notice when the original's markup moved too", %{
      page: page,
      master: master
    } do
      draft = save!(page, master, "Markup moved")

      saved =
        change_page!(page, %{template: "<p>Published elsewhere</p>", description: "And saved."})

      assert {:ok, followed} = Drafts.follow("page", draft, page, saved, master)

      assert followed.description == "And saved."
      assert followed.template == draft.template
      assert Drafts.original_changed?("page", saved, followed)
    end
  end

  defp stringify(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)
end
