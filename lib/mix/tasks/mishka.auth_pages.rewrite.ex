# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.Mishka.AuthPages.Rewrite do
  @shortdoc "Writes the current sign-in pages, their layout and the site header over one site's"

  @moduledoc """
  Gives one site the sign-in content of this release, over the one it was given earlier.

      mix mishka.auth_pages.rewrite --site example.com

  `--site` is the site's host (or its frontend domain), in any case and in Unicode or ACE form:
  `bücher.de` finds the site stored as `xn--bcher-kva.de` (`MishkaCmsCore.Runtime.Idna`). The `auth` layout, the sign-in pages the
  core stamped as its own and the `site-header` component are written from the current starter
  templates; a sign-in page an admin wrote at one of those addresses, every other row of the site
  and its translations are left alone. An edit made in the admin to the rows it does write over is
  lost. A page missing from the site is written as well. See "Taking the current sign-in content" in
  `MishkaCmsCore.Install.StarterContent.ensure_auth!/2`, which is what a release calls through
  `bin/<app> rpc`:

      bin/my_app rpc 'MishkaCmsCore.Install.StarterContent.ensure_auth!(site_id, rewrite: true)'

  The pages compile again as any saved page does, through the site's runtime jobs.
  """

  use Mix.Task

  require Ash.Query

  alias MishkaCmsCore.Install.StarterContent
  alias MishkaCmsCore.Runtime.{Idna, Site}

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [site: :string])

    host =
      Keyword.get(opts, :site) ||
        Mix.raise("Name the site: mix mishka.auth_pages.rewrite --site <host>")

    Mix.Task.run("app.start")

    report = host |> stored_form() |> site!() |> StarterContent.ensure_auth!(rewrite: true)

    Mix.shell().info(
      "Rewrote #{Enum.join(report.rewritten, ", ")}; wrote #{length(report.pages)} missing page(s)."
    )
  end

  defp stored_form(host) do
    case Idna.site_address(host) do
      {:ok, ace} -> ace
      {:error, reason} -> Mix.raise("No site can have the host #{host}: #{Idna.message(reason)}")
    end
  end

  defp site!(host) do
    Site
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(host == ^host or frontend_domain == ^host)
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %Site{} = site} -> site
      _none -> Mix.raise("No site has the host #{host}.")
    end
  end
end
