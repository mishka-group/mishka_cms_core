# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Install.AuthContentTest do
  @moduledoc """
  The sign-in content every site is given — `MishkaCmsCore.Install.StarterContent.ensure_auth!/1`
  and the job a `Site :create` enqueues for it, `MishkaCmsCore.Runtime.Workers.SiteRuntimeWorker`'s
  `"provision"` — written on a site of each test's own: what it writes beside a held page or layout,
  for a site given by its id or one that is gone, and what the job does.

  Async: each test writes on a site of its own and reads the settings as they are. What a published
  language, a settings change, the test flag or an event plugin changes is in
  `MishkaCmsCore.Install.AuthContentGlobalStateTest`; what one install holds, and the events its
  pages answer, is read in `MishkaCmsCore.Install.AuthPagesTest`, which installs it once for all its
  tests.
  """
  use MishkaCmsCore.DataCase, async: true

  @repo Application.compile_env!(:mishka_cms_core, :repo)
  use Oban.Testing, repo: @repo

  import MishkaCmsCore.Test.AuthContent

  alias MishkaCmsCore.Install.StarterContent
  alias MishkaCmsCore.Runtime.Translation
  alias MishkaCmsCore.Runtime.Workers.SiteRuntimeWorker

  require Ash.Query

  setup do
    name = "auth#{System.unique_integer([:positive])}"
    site = create_site!(name: name, host: "#{name}.test", active: true)
    cache!(site)
    %{site: site}
  end

  describe "ensure_auth!/1" do
    test "a page the site already holds at one of these addresses is left alone", %{site: site} do
      held = create_page!(site_id: site.id, name: "Ours", path: "/:lang/auth")

      report = StarterContent.ensure_auth!(site)

      assert [%{path: "/:lang/auth"}] = report.skipped_pages
      refute "/:lang/auth" in report.pages
      assert length(report.pages) == map_size(roles()) - 1
      assert page_at(site, "/:lang/auth").id == held.id
    end

    test "the pages hang on a layout the site already holds at the auth address", %{site: site} do
      held = create_layout!(site_id: site.id, name: "Sign-in frame", path: "/layouts/auth")

      report = StarterContent.ensure_auth!(site)

      assert report.layouts == []
      assert report.layout_id == held.id
      for page <- auth_pages(site), do: assert(page.layout_id == held.id)
    end

    test "takes a site id, and raises for a site that is not there", %{site: site} do
      assert StarterContent.ensure_auth!(site.id).pages != []
      assert_raise ArgumentError, fn -> StarterContent.ensure_auth!(Ash.UUID.generate()) end
    end

    test "ensure_auth/1 answers a site that is gone instead of raising", %{site: site} do
      assert {:error, :site_not_found} = StarterContent.ensure_auth(Ash.UUID.generate())
      assert {:ok, %{layouts: ["auth"]}} = StarterContent.ensure_auth(site.id)
    end
  end

  describe "the Persian words" do
    # Only the English words with plural forms, as MF2 rows: English is otherwise the key itself.
    test "a site that does not publish in fa gets none", %{site: site} do
      assert StarterContent.ensure_auth!(site).translations == 2
      assert fa_rows(site) == %{}
    end
  end

  describe "a site created in the admin" do
    # THE JOB WRITES THE STARTER TOO, which no master here can keep a logo for: it says so in the log
    # and goes on to the sign-in pages, which is what these assert.
    @describetag :capture_log

    test "the job writes the sign-in content", %{site: site} do
      assert :ok = perform_job(SiteRuntimeWorker, provision(site))

      assert length(auth_pages(site)) == map_size(roles())
      assert auth_layout(site)
    end

    test "the job queues the site's JS build, under the name it has now", %{site: site} do
      assert :ok = perform_job(SiteRuntimeWorker, provision(site))

      assert_enqueued(
        worker: MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker,
        args: %{"data" => %{"type" => "js", "site_id" => site.id, "site_name" => site.name}}
      )

      renamed = %{site | name: "renamed#{System.unique_integer([:positive])}"}
      cache!(renamed)
      assert :ok = perform_job(SiteRuntimeWorker, provision(site))

      assert_enqueued(
        worker: MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker,
        args: %{"data" => %{"type" => "js", "site_id" => site.id, "site_name" => renamed.name}}
      )
    end

    test "the job for a site that is gone is cancelled" do
      gone = %{id: Ash.UUID.generate(), name: "gone"}

      assert {:cancel, :site_not_found} = perform_job(SiteRuntimeWorker, provision(gone))
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp provision(site) do
    %{
      "site_id" => site.id,
      "site_name" => site.name,
      "old_name" => site.name,
      "transition" => "provision"
    }
  end

  # Rows with a value only: saving a page registers an empty row for every word it asks for.
  defp fa_rows(site) do
    Translation
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site.id and language == "fa" and not is_nil(value))
    |> Ash.read!(authorize?: false, page: false)
    |> Map.new(&{&1.key, &1.value})
  end
end
