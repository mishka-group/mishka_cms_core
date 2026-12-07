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
  alias MishkaCmsCore.Runtime.Component
  alias MishkaCmsCore.Runtime.ErrorPage
  alias MishkaCmsCore.Runtime.Layout
  alias MishkaCmsCore.Runtime.Page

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
