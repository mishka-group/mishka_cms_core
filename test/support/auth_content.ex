# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.AuthContent do
  @moduledoc """
  What the tests of a site's sign-in content (`MishkaCmsCore.Install.StarterContent.ensure_auth!/1`)
  read it with: its rows, the modules compiled from them, a page drawn with the assigns a request
  has, and the socket a page's events are pressed with.

  Shared by `MishkaCmsCore.Install.AuthContentTest`, whose tests each install the content on a site
  of their own, and `MishkaCmsCore.Install.AuthPagesTest`, whose tests read one install.
  """

  import ExUnit.Assertions

  alias MishkaCmsCore.Runtime.{Layout, Page, Translations}
  alias MishkaCmsCore.Runtime.Compilers.Helpers
  alias MishkaCmsCore.Runtime.Handlers.ModuleCompilerHandler
  alias MishkaCmsCore.Runtime.States.SiteState

  require Ash.Query

  @doc "The path of every sign-in page, with the role it is stamped with."
  @spec roles() :: %{String.t() => String.t()}
  def roles do
    %{
      "/:lang/auth" => "sign_in",
      "/:lang/auth/register" => "register",
      "/:lang/auth/forgot-password" => "forgot_password",
      "/:lang/auth/magic-link" => "magic_link",
      "/:lang/auth/password-reset/:token" => "password_reset",
      "/:lang/auth/confirm-new-user/:token" => "confirm_new_user",
      "/:lang/auth/magic-link/:token" => "magic_link_sign_in",
      "/:lang/auth/sign-out" => "sign_out"
    }
  end

  @doc """
  Saves `site` to `SiteState` as an active site that is not the master, and takes it out when the
  test (or the `setup_all`) ends.
  """
  @spec cache!(map()) :: :ok
  def cache!(site) do
    :ok =
      SiteState.save(%{
        id: site.id,
        name: site.name,
        host: site.host,
        priority: 0,
        active: true,
        master: false
      })

    ExUnit.Callbacks.on_exit(fn -> SiteState.delete(site.id) end)
  end

  @doc """
  The runtime module of `record` (a `kind` of `"Page"` or `"Layout"`), compiled through
  `ModuleCompilerHandler` as a request has it compiled, and unloaded when the test (or the
  `setup_all`) ends.
  """
  @spec compiled!(map(), map(), String.t()) :: module()
  def compiled!(record, site, kind) do
    module = Helpers.module_name(record.id, site.name, kind)

    ExUnit.Callbacks.on_exit(fn ->
      :code.purge(module)
      :code.delete(module)
    end)

    assert {:ok, ^module} =
             ModuleCompilerHandler.compile_or_return_module(
               module,
               record.path,
               site.name,
               site.id
             )

    module
  end

  @doc "A page module's `render/1` with the assigns a request in `language` has, as a string."
  @spec page_html(module(), map(), String.t() | nil, map(), map()) :: String.t()
  def page_html(module, site, language \\ "en", query \\ %{}, assigns \\ %{}) do
    :ok = Translations.put_site(site.id)

    %{
      page: %{language: language},
      query_params: Map.merge(%{"lang" => language}, query),
      flash: %{},
      current_tenant: site.id,
      current_site: site
    }
    |> Map.merge(assigns)
    |> module.render()
    |> Phoenix.LiveViewTest.rendered_to_string()
  end

  @doc """
  The socket a page's events get on `site`, with `query` as its query params. `tenant` is the
  site's id unless given (`nil` for the master accounts).
  """
  @spec socket(map(), map(), String.t() | nil | :site) :: Phoenix.LiveView.Socket.t()
  def socket(site, query \\ %{}, tenant \\ :site) do
    %Phoenix.LiveView.Socket{
      endpoint: MishkaCmsCore.TestEndpoint,
      assigns: %{
        __changed__: %{},
        flash: %{},
        current_site: site,
        current_tenant: if(tenant == :site, do: site.id, else: tenant),
        page: %{language: "en"},
        query_params: Map.merge(%{"lang" => "en"}, query)
      }
    }
  end

  @doc "A record's template and the code of its helpers and events."
  @spec sources(map()) :: [String.t()]
  def sources(record) do
    [record.template] ++
      Enum.map(Map.get(record, :helpers) || [], & &1.code) ++
      Enum.map(Map.get(record, :events) || [], & &1.code)
  end

  @doc "The site's sign-in pages."
  @spec auth_pages(map()) :: [struct()]
  def auth_pages(site), do: Page |> rows(site) |> Enum.filter(&(&1.section == "auth"))

  @doc "The site's page at `path`, or `nil`."
  @spec page_at(map(), String.t()) :: struct() | nil
  def page_at(site, path), do: Page |> rows(site) |> Enum.find(&(&1.path == path))

  @doc "The site's `auth` layout, or `nil`."
  @spec auth_layout(map()) :: struct() | nil
  def auth_layout(site), do: Layout |> rows(site) |> Enum.find(&(&1.path == "/layouts/auth"))

  @doc "Every row of `resource` the site holds, in id order."
  @spec rows(module(), map()) :: [struct()]
  def rows(resource, site) do
    resource
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.filter(site_id == ^site.id)
    |> Ash.read!(authorize?: false, page: [limit: 50])
    |> Map.fetch!(:results)
    |> Enum.sort_by(& &1.id)
  end
end
