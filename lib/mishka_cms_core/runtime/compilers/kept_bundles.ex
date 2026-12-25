# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Compilers.KeptBundles do
  @moduledoc """
  The last complete stylesheet and script of each site on disk, so a page asked for right after a
  restart links them while the new ones are built.

  `AssetsState` is memory and starts empty, and a page answers as soon as its site is known: without
  this a visitor of the first seconds got a page with no styles, whose socket never connected.
  `MishkaCmsCore.Runtime.Handlers.BootHandler.load_sites/0` calls `restore/1` just before the sites are
  known. A restored bundle has the address it had, so a browser has it in its cache already; the build
  that follows replaces it, and tells the open pages when it differs. The compressed copies come with
  that build.

  A site that has a bundle in memory, or kept none, is left alone: a first start, or a new container.
  Its pages wait for the script on an address of their own
  (`MishkaCmsCoreWeb.AssetsController.js/2`).

  ## On disk

  Both files are in the site's folder of runtime templates (`runtime/<site>` in the temp dir), which
  leaves with the site:

    * `last_built_css`: the stylesheet, as it is served.
    * `last_built_js`: JSON with `js`, the bundle; `lazy`, the module of each lazy hook it loads, by its
      hash; and `live_view`, the version of the LiveView client in it. A script built with another
      version is not put back, since the server would not speak its language. A site with no hooks of its own
      has `{"shared": true}` instead: its script is the shared base's, kept once for all of them.
  """

  require Logger

  alias MishkaCmsCore.Runtime.Compilers.JavaScriptCompiler
  alias MishkaCmsCore.Runtime.Helpers
  alias MishkaCmsCore.Runtime.States.AssetsState

  @css "last_built_css"
  @js "last_built_js"
  @shared_base "__shared_base__"
  @shared JSON.encode!(%{shared: true})

  @doc "Keeps the stylesheet `css` of the site `id`."
  @spec keep_css(String.t(), String.t()) :: :ok
  def keep_css(id, css), do: write(id, @css, css)

  @doc """
  Keeps the script `js` of the site `id`, or of the shared base, with the modules of its lazy hooks by
  their hash. `:shared` keeps that the site's script is the shared base's.
  """
  @spec keep_js(String.t(), String.t() | :shared, %{String.t() => String.t()}) :: :ok
  def keep_js(id, js, lazy \\ %{})
  def keep_js(id, :shared, _lazy), do: write(id, @js, @shared)

  def keep_js(id, js, lazy) do
    case Enum.all?([js | Map.values(lazy)], &String.valid?/1) do
      true -> write(id, @js, JSON.encode!(%{js: js, lazy: lazy, live_view: live_view()}))
      false -> not_kept(id, @js, "it is no UTF-8 text")
    end
  end

  @doc """
  Puts the kept bundles of `sites`, their names, back into `AssetsState`. The shared base is read once
  for all of them, and only when one needs it; it is not put back itself, or the next build would take
  the old one for the new.
  """
  @spec restore([String.t()]) :: :ok
  def restore(sites) do
    Enum.each(sites, &restore_css/1)
    _base = Enum.reduce(sites, :unread, &restore_js/2)
    :ok
  end

  defp restore_css(site) do
    with false <- AssetsState.exists?(site, "css"),
         <<_, _::binary>> = css <- read(site, @css) do
      AssetsState.save_batch([record(site, "css", css)])
    else
      _has_one_or_none_kept -> :ok
    end
  end

  # The accumulator is the shared base's records as they were read, `:unread` before.
  defp restore_js(site, base) do
    with false <- AssetsState.exists?(site, "js"),
         <<_, _::binary>> = kept <- read(site, @js) do
      restore_js(site, kept, base)
    else
      _has_one_or_none_kept -> base
    end
  end

  defp restore_js(site, @shared, :unread),
    do: restore_js(site, @shared, script(read(@shared_base, @js)))

  defp restore_js(site, @shared, base), do: put_script(site, base, base)
  defp restore_js(site, kept, base), do: put_script(site, script(kept), base)

  defp put_script(site, script, base) do
    :ok = script |> Enum.map(&Map.put(&1, :id, site)) |> AssetsState.save_batch()
    base
  end

  # The records of a kept script, without the site they are for; none for one that cannot be used.
  defp script(kept) when is_binary(kept) do
    version = live_view()

    case JSON.decode(kept) do
      {:ok, %{"js" => js, "lazy" => lazy, "live_view" => ^version}} ->
        [
          record(nil, "js", js)
          | for(
              {hash, module} <- lazy,
              do: record(nil, JavaScriptCompiler.lazy_type(hash), module)
            )
        ]

      _another_version_or_unreadable ->
        []
    end
  end

  defp script(_none), do: []

  # MD5 only names the bundle, as where it was built; nothing relies on it for security.
  # sobelow_skip ["Crypto.WeakHash"]
  defp record(id, type, value) do
    hash = Base.encode16(:crypto.hash(:md5, value), case: :lower)
    %{id: id, type: type, value: value, hash: hash, updated_at: DateTime.utc_now()}
  end

  defp live_view, do: to_string(Application.spec(:phoenix_live_view, :vsn))

  # sobelow_skip ["Traversal.FileModule"]
  # The path `write/3` made.
  defp read(id, name) do
    case File.read(path(id, name)) do
      {:ok, kept} -> kept
      {:error, _none} -> nil
    end
  end

  # Written beside and renamed, so a stopped node leaves the one from before and never half a file.
  # sobelow_skip ["Traversal.FileModule"]
  # The site's folder of the priv temp dir, named by a site's name, which only a master can set.
  defp write(id, name, content) do
    path = path(id, name)
    unfinished = "#{path}.#{System.unique_integer([:positive])}"

    with :ok <- File.mkdir_p(Path.dirname(path)),
         :ok <- File.write(unfinished, content),
         :ok <- File.rename(unfinished, path) do
      :ok
    else
      {:error, reason} ->
        _ = File.rm(unfinished)
        not_kept(id, name, :file.format_error(reason))
    end
  end

  defp not_kept(id, name, why),
    do: Logger.warning("[KeptBundles] #{name} of #{id} is not kept for the next start: #{why}")

  defp path(id, name), do: Helpers.static_temp_dir(["runtime", id, name])
end
