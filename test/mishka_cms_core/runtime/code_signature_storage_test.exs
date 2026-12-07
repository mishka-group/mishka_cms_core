# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.CodeSignatureStorageTest do
  @moduledoc """
  A signature `Changes.SignCode` adds on the way in is still there when the row is read back.

  An attribute whose items declare `fields` keeps only the listed keys, so a code field that does not
  list `signature` drops it before the write, and with a key configured every snippet in it compiles
  to a clause that does nothing. Each resource and field in `CodeAudit.sources/0` is written through
  its real actions here, so a constraint that loses the key fails this suite.
  """
  use MishkaCmsCore.DataCase
  use ExUnit.Case, async: false

  alias MishkaCmsCore.Runtime.Authoring.CodeAudit
  alias MishkaCmsCore.Runtime.Authoring.CodeSignature
  alias MishkaCmsCore.Runtime.Authoring.Drafts
  alias MishkaCmsCore.Runtime.Compilers.LiveViewCompiler
  alias MishkaCmsCore.Runtime.Component
  alias MishkaCmsCore.Runtime.ComponentCopy
  alias MishkaCmsCore.Runtime.ErrorPage
  alias MishkaCmsCore.Runtime.ErrorPageDraft
  alias MishkaCmsCore.Runtime.Layout
  alias MishkaCmsCore.Runtime.LayoutDraft
  alias MishkaCmsCore.Runtime.Page
  alias MishkaCmsCore.Runtime.PageDraft
  alias MishkaCmsCore.Runtime.PageEditions

  import ExUnit.CaptureLog

  require Ash.Query

  @moduletag :integration
  @moduletag :capture_log

  @key "a-test-signing-key-that-is-long-enough"
  @package %{page_code: :package}

  @entries %{
    events: [%{"name" => "save", "code" => "{:noreply, socket}"}],
    infos: [%{"name" => ":tick", "code" => "{:noreply, socket}"}],
    state: [%{"name" => "count", "code" => "0"}],
    helpers: [%{"name" => "shout", "args" => "word", "code" => "String.upcase(word)"}]
  }

  setup do
    on_exit(fn -> Application.delete_env(:mishka_cms_core, :code_signing_key) end)
    {:ok, site: create_site!()}
  end

  defp signing_on, do: Application.put_env(:mishka_cms_core, :code_signing_key, @key)

  defp reread(%resource{id: id}) do
    resource
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one!(authorize?: false)
  end

  defp assert_signed(row, fields) do
    for field <- fields do
      snippets = Map.fetch!(row, field)

      assert snippets != [], "#{inspect(row.__struct__)}.#{field} was stored empty"

      assert Enum.all?(snippets, &CodeSignature.trusted?/1),
             "#{inspect(row.__struct__)}.#{field} lost its signature on the way in: " <>
               inspect(snippets)
    end
  end

  defp code_for(fields), do: Map.new(fields, &{&1, Map.fetch!(@entries, &1)})

  defp create_unsigned!(Page, site), do: create_page!(site_id: site.id)
  defp create_unsigned!(Layout, site), do: create_layout!(site_id: site.id)
  defp create_unsigned!(Component, site), do: create_component!(site_id: site.id)
  defp create_unsigned!(ErrorPage, site), do: create_error_page!(site_id: site.id)
  defp create_unsigned!(PageDraft, site), do: draft_of!(PageDraft, create_page!(site_id: site.id))

  defp create_unsigned!(LayoutDraft, site),
    do: draft_of!(LayoutDraft, create_layout!(site_id: site.id))

  defp create_unsigned!(ErrorPageDraft, site), do: draft_of!(ErrorPageDraft, error_page_of!(site))

  # A site has one error page, so its draft is made of the one it has.
  defp error_page_of!(site) do
    ErrorPage
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site.id)
    |> Ash.read_one!(authorize?: false)
    |> Kernel.||(create_error_page!(site_id: site.id))
  end

  defp source_key(PageDraft), do: :source_page_id
  defp source_key(LayoutDraft), do: :source_layout_id
  defp source_key(ErrorPageDraft), do: :source_error_page_id

  # A draft of `live` with every field its create accepts, written as a package so code is allowed.
  defp draft_of!(draft, live, context \\ %{}) do
    accepted = draft |> Ash.Resource.Info.action(:master_create) |> Map.fetch!(:accept)

    attrs =
      live
      |> Map.take(accepted)
      |> Map.reject(fn {_field, value} -> is_nil(value) end)
      |> Map.put(:site_id, live.site_id)
      |> Map.put(source_key(draft), live.id)

    draft
    |> Ash.Changeset.for_create(:master_create, attrs,
      authorize?: false,
      context: Map.merge(@package, context)
    )
    |> Ash.create!()
  end

  describe "a page's events, infos and state" do
    test "keep their signatures through :create", %{site: site} do
      signing_on()

      page =
        Page
        |> Ash.Changeset.for_create(
          :create,
          Map.merge(code_for([:events, :infos, :state]), %{
            name: "signed",
            title: "Signed",
            path: "/signed",
            section: "default",
            template: "<div>signed</div>",
            format: :heex
          }),
          tenant: site.id,
          authorize?: false,
          context: @package
        )
        |> Ash.create!()

      assert_signed(reread(page), [:events, :infos, :state])
    end

    test "keep their signatures through :update", %{site: site} do
      page = create_page!(site_id: site.id)
      signing_on()

      page
      |> Ash.Changeset.for_update(:update, code_for([:events, :infos, :state]),
        tenant: site.id,
        authorize?: false,
        context: @package
      )
      |> Ash.update!()

      assert_signed(reread(page), [:events, :infos, :state])
    end
  end

  # THE CHECK BEFORE THE SAVE IS NOT A TAMPERED ROW. `Validations.PageCodeCompiles` compiles the code
  # being written before `Changes.SignCode` has signed it, and it must not read as a restored dump.
  describe "saving a helper and a handler under a key" do
    test "stores them signed and logs no trust warning", %{site: site} do
      page = create_page!(site_id: site.id)
      signing_on()

      log =
        capture_log(fn ->
          page
          |> Ash.Changeset.for_update(:update, code_for([:events, :helpers]),
            tenant: site.id,
            authorize?: false,
            context: @package
          )
          |> Ash.update!()
        end)

      refute log =~ "[CodeSignature]"
      assert_signed(reread(page), [:events, :helpers])
    end
  end

  # A SAVE IS NOT A RE-SIGN. The list a write carries holds every entry the row already has, so
  # signing all of it would sign whatever somebody planted beside the one the author changed.
  describe "a save beside a planted helper" do
    @planted %{"name" => "shout", "args" => "word", "code" => "String.upcase(word)"}
    @written %{"name" => "greet", "args" => "who", "code" => ~S|"hello " <> who|}

    defp planted_page!(site) do
      page = create_page!(site_id: site.id, helpers: [@planted])
      signing_on()
      refute Enum.any?(reread(page).helpers, &CodeSignature.trusted?/1)
      page
    end

    defp save_helpers!(page, site, helpers) do
      page
      |> Ash.Changeset.for_update(:update, %{helpers: helpers},
        tenant: site.id,
        authorize?: false,
        context: @package
      )
      |> Ash.update!()

      Map.new(reread(page).helpers, &{&1.name, CodeSignature.trusted?(&1)})
    end

    test "leaves the planted one unsigned and signs only what was written", %{site: site} do
      page = planted_page!(site)

      log = capture_log(fn -> send(self(), save_helpers!(page, site, [@planted, @written])) end)

      assert_received %{"shout" => false, "greet" => true}
      assert log =~ ~s([CodeSignature] helper "shout")
      refute log =~ ~s(helper "greet")
    end

    test "signs the planted one's code once the author rewrites it", %{site: site} do
      page = planted_page!(site)
      rewritten = %{@planted | "code" => "String.downcase(word)"}

      assert save_helpers!(page, site, [rewritten]) == %{"shout" => true}
    end

    test "keeps a signed helper signed when another is added", %{site: site} do
      signing_on()
      page = create_page!(site_id: site.id, helpers: [@written])

      assert save_helpers!(page, site, [@written, @planted]) == %{
               "greet" => true,
               "shout" => true
             }
    end
  end

  # A COPY BRINGS NO CODE OF ITS OWN. Every entry of a translation, a duplicate or a restored
  # version is its source's, so each keeps the trust its source held: a signed one stays signed and a
  # planted one stays planted, however the copy rewrites the text.
  describe "a copy of a row beside a planted helper" do
    setup %{site: site} do
      page = planted_page!(site)

      assert save_helpers!(page, site, [@planted, @written]) == %{
               "shout" => false,
               "greet" => true
             }

      {:ok, page: reread(page), master: create_user_with_permissions!(["*"])}
    end

    defp trust_of(row), do: Map.new(reread(row).helpers, &{&1.name, CodeSignature.trusted?(&1)})

    test "a translation keeps each helper's trust", %{page: page, master: master} do
      assert {:ok, translation} = PageEditions.translate(page, "fa", "/fa/planted", master)

      assert trust_of(translation) == %{"shout" => false, "greet" => true}
    end

    test "a duplicated component keeps each helper's trust", %{site: site, master: master} do
      Application.delete_env(:mishka_cms_core, :code_signing_key)
      component = create_component!(site_id: site.id, helpers: [@planted])
      signing_on()

      component
      |> Ash.Changeset.for_update(:update, %{helpers: [@planted, @written]},
        tenant: site.id,
        authorize?: false,
        context: @package
      )
      |> Ash.update!()

      assert trust_of(component) == %{"shout" => false, "greet" => true}

      assert {:ok, copy} = ComponentCopy.duplicate(reread(component), master)
      assert trust_of(copy) == %{"shout" => false, "greet" => true}
    end

    test "a draft forked from it keeps each helper's trust", %{page: page, master: master} do
      assert {:ok, draft} =
               Drafts.save_as("page", page, nil, page.template, master, nil, "fork", nil)

      assert trust_of(draft) == %{"shout" => false, "greet" => true}

      assert {:ok, again} =
               Drafts.save_as(
                 "page",
                 page,
                 reread(draft),
                 page.template,
                 master,
                 nil,
                 "copy",
                 nil
               )

      assert trust_of(again) == %{"shout" => false, "greet" => true}
    end

    test "a restored version keeps each helper's trust", %{page: page, site: site} do
      save_helpers!(page, site, [])

      version =
        Page.Version
        |> Ash.Query.for_read(:read_any)
        |> Ash.Query.filter(version_source_id == ^page.id)
        |> Ash.read!(authorize?: false)
        |> Enum.find(&(&1 |> snapshot() |> Map.get("helpers") |> List.wrap() |> length() == 2))

      assert version, "no version holds both helpers"

      page
      |> reread()
      |> Ash.Changeset.for_update(:restore_version, %{version_id: version.id}, tenant: site.id)
      |> Ash.update!(authorize?: false)

      assert trust_of(page) == %{"shout" => false, "greet" => true}
    end
  end

  # A DRAFT'S CODE RUNS IN ITS PREVIEW and becomes a new record's code when it is published, so it
  # is signed on the way in like the record's own, by the same rule.
  describe "a draft's code" do
    setup %{site: site} do
      page = create_page!(site_id: site.id, helpers: [@planted])
      draft = draft_of!(PageDraft, page)
      signing_on()

      draft
      |> Ash.Changeset.for_update(:update, %{helpers: [@planted, @written]},
        tenant: site.id,
        authorize?: false,
        context: @package
      )
      |> Ash.update!()

      {:ok, draft: reread(draft)}
    end

    test "is signed when written, and an entry planted beside it stays unsigned", %{draft: draft} do
      assert trust_of(draft) == %{"shout" => false, "greet" => true}
    end

    test "previews the author's helper and leaves the planted one inert", %{draft: draft} do
      {_params, helpers} = LiveViewCompiler.build_helpers({%{helpers: draft.helpers}, []})
      module = Module.concat(__MODULE__, "Preview#{System.unique_integer([:positive])}")
      Module.create(module, {:__block__, [], helpers}, Macro.Env.location(__ENV__))

      assert module.greet("you") == "hello you"
      assert module.shout("hi") == nil
    end
  end

  # THE ATTACK: code planted on a draft of a page that does not exist yet, published. The new page's
  # code is the draft's, so it takes the trust each entry holds there, and the planted one runs inert.
  describe "publishing a draft as a new page" do
    test "keeps the author's code signed and the planted code inert", %{site: site} do
      draft =
        PageDraft
        |> Ash.Changeset.for_create(
          :master_create,
          %{
            name: "fresh",
            title: "Fresh",
            path: "/fresh",
            section: "default",
            format: :heex,
            template: "<div>fresh</div>",
            site_id: site.id,
            helpers: [@planted]
          },
          authorize?: false,
          context: @package
        )
        |> Ash.create!()

      signing_on()

      draft
      |> Ash.Changeset.for_update(:update, %{helpers: [@planted, @written]},
        tenant: site.id,
        authorize?: false,
        context: @package
      )
      |> Ash.update!()

      draft
      |> reread()
      |> Ash.Changeset.for_update(:master_publish, %{}, authorize?: false)
      |> Ash.update!()

      page =
        Page
        |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
        |> Ash.Query.filter(site_id == ^site.id and path == "/fresh")
        |> Ash.read_one!(authorize?: false)

      assert trust_of(page) == %{"shout" => false, "greet" => true}

      {_params, helpers} = LiveViewCompiler.build_helpers({%{helpers: page.helpers}, []})
      module = Module.concat(__MODULE__, "Published#{System.unique_integer([:positive])}")
      Module.create(module, {:__block__, [], helpers}, Macro.Env.location(__ENV__))

      assert module.greet("you") == "hello you"
      assert module.shout("hi") == nil, "code planted on the draft ran on the published page"
    end
  end

  defp snapshot(%{changes: changes}) when is_binary(changes), do: Jason.decode!(changes)
  defp snapshot(%{changes: changes}), do: changes

  test "every resource and field the audit reads keeps its signature through :update",
       %{site: site} do
    for {resource, fields} <- CodeAudit.sources() do
      Application.delete_env(:mishka_cms_core, :code_signing_key)
      row = create_unsigned!(resource, site)
      signing_on()

      row
      |> Ash.Changeset.for_update(:update, code_for(fields),
        tenant: site.id,
        authorize?: false,
        context: @package
      )
      |> Ash.update!()

      assert_signed(reread(row), fields)
    end
  end

  describe "CodeAudit.resign/0" do
    test "signs what was stored unsigned, so the audit reaches zero", %{site: site} do
      page =
        create_page!(site_id: site.id)
        |> Ash.Changeset.for_update(:update, code_for([:events, :infos, :state, :helpers]),
          tenant: site.id,
          authorize?: false,
          context: @package
        )
        |> Ash.update!()

      signing_on()
      assert CodeAudit.untrusted() >= 4

      assert {:ok, count} = CodeAudit.resign()
      assert count >= 1

      assert CodeAudit.untrusted() == 0
      assert_signed(reread(page), [:events, :infos, :state, :helpers])
    end

    test "counts and signs an error page's helper stored unsigned", %{site: site} do
      error_page =
        create_error_page!(
          site_id: site.id,
          helpers: [%{name: "shout", args: "word", code: "String.upcase(word)"}]
        )

      signing_on()
      refute Enum.all?(reread(error_page).helpers, &CodeSignature.trusted?/1)
      assert CodeAudit.untrusted() >= 1

      assert {:ok, _count} = CodeAudit.resign()

      assert CodeAudit.untrusted() == 0
      assert_signed(reread(error_page), [:helpers])
    end

    test "refuses with no key configured" do
      Application.delete_env(:mishka_cms_core, :code_signing_key)

      assert CodeAudit.resign() == {:error, :signing_off}
    end
  end
end
