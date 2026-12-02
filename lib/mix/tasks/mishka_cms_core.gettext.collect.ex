# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.MishkaCmsCore.Gettext.Collect do
  @shortdoc "Writes the words of the installed Mishka packages into the site's own catalog"

  @moduledoc """
  Writes every message the installed Mishka packages mark with `MishkaCmsCore.Gettext` into the
  `.pot` files of the site's own Gettext backend, then merges them into its `.po` files.

  Run it in the site, the project that names its backend with
  `config :mishka_cms_core, :gettext_backend, MyAppWeb.Gettext`:

      mix mishka_cms_core.gettext.collect
      mix mishka_cms_core.gettext.collect --locale de

  The packages read are the ones the site installed: every Mishka package (`mishka_*`) and every
  other dependency that depends on `:mishka_cms_core`, an extension of another author included.
  Each is compiled again with Gettext's extractor on, so the words come from the code the site
  runs, and a package the site leaves out adds none. A package's words are collected whichever
  backend marks them: `MishkaCmsCore.Gettext`, or a library's own default backend, such as
  MishkaSlug's or Mishka Pay's, whose lookups `MishkaCmsCore.Gettext.route/1` points at the core. A package keeps no translations of its own: the site
  translates them in its `priv/gettext`, and `MishkaCmsCore.Gettext` reads them there.

  Each message names where it is marked as `deps/<package>/<file>:<line>`, wherever the package
  lives, so the files read the same with a Hex package and a local checkout. A run replaces every
  `deps/` reference with the ones it finds, so a message a package no longer has, or one of a
  package the site removed, goes. The site's own messages are left as they are. Give the site's
  Mix project `gettext: [excluded_refs_from_purging: ~r{^deps/}]`, so its own
  `mix gettext.extract` keeps what this task writes.

  The arguments after the task's own are given to `mix gettext.merge`, which writes the new words
  into each locale's `.po` files: `--locale de` adds a language, `--no-fuzzy` skips fuzzy matches.
  Run it again after adding, updating or removing a package.
  """
  use Mix.Task

  @requirements ["compile"]

  @deps_reference ~r{^deps/}

  @new_template_comment [
    "# This file is a PO Template file.",
    "#",
    "# \"msgid\"s here are often extracted from source code.",
    "# Add new messages manually only if they're dynamic",
    "# messages that can't be statically extracted.",
    "#",
    "# Run \"mix gettext.extract\" and \"mix mishka_cms_core.gettext.collect\" to bring",
    "# this file up to date. Leave \"msgstr\"s empty as changing them here has no",
    "# effect: edit them in PO (.po) files instead.",
    ""
  ]

  @impl Mix.Task
  def run(args), do: collect(args, MishkaCmsCore.Gettext.site_backend())

  @doc """
  Collects the packages' words into the catalog of `site`, the site's Gettext backend, and runs
  `mix gettext.merge` with `args`. Refused while the site names no backend of its own.
  """
  @spec collect([String.t()], module()) :: term()
  def collect(_args, MishkaCmsCore.Gettext) do
    Mix.raise(
      "Name the site's Gettext backend first: config :mishka_cms_core, :gettext_backend, MyAppWeb.Gettext"
    )
  end

  def collect(args, site) do
    {:ok, _started} = Application.ensure_all_started(:gettext)
    priv = site.__gettext__(:priv)

    packages()
    |> Enum.flat_map(&extract/1)
    |> Enum.group_by(fn {domain, _message} -> domain end, fn {_domain, message} -> message end)
    |> write(priv)

    Mix.Task.run("gettext.merge", [priv | merge_args(args)])
  end

  @doc """
  The Mishka packages the site installed, in the order Mix compiles them.
  """
  @spec packages() :: [Mix.Dep.t()]
  def packages do
    tree = Mix.Project.deps_tree()

    Enum.filter(Mix.Dep.cached(), &mishka_package?(&1.app, tree))
  end

  defp mishka_package?(app, tree),
    do:
      String.starts_with?(Atom.to_string(app), "mishka_") or
        :mishka_cms_core in Map.get(tree, app, [])

  # Compiles one package's Elixir files again, inside the package's own project, with the
  # extractor on, and returns its messages with each reference under `deps/<package>`. Mix runs a
  # task once per project in a session, so `compile.elixir` is enabled again first.
  defp extract(%Mix.Dep{app: app} = dep) do
    Mix.shell().info("Reading the messages of #{app}")
    Gettext.Extractor.enable()

    try do
      Mix.Dep.in_dependency(dep, fn _project ->
        Mix.Task.reenable("compile.elixir")
        Mix.Task.run("compile.elixir", ["--force"])
      end)

      [MishkaCmsCore.Gettext | own_backends(app)]
      |> Gettext.ExtractorAgent.pop_message()
      |> Enum.flat_map(fn {_backend, domains} -> Enum.to_list(domains) end)
      |> Enum.flat_map(fn {domain, messages} ->
        Enum.map(Map.values(messages), &{domain, under_deps(&1, app)})
      end)
    after
      Gettext.Extractor.disable()
    end
  end

  # The Gettext backends the package defines itself, its default one for its own words.
  defp own_backends(app) do
    _loaded = Application.load(app)

    app
    |> Application.spec(:modules)
    |> List.wrap()
    |> Enum.filter(&(Code.ensure_loaded?(&1) and function_exported?(&1, :__gettext__, 1)))
  end

  defp under_deps(message, app) do
    references =
      Enum.map(references(message), fn
        {file, line} -> {Path.join(["deps", Atom.to_string(app), file]), line}
        file -> {Path.join(["deps", Atom.to_string(app), file]), 1}
      end)

    %{message | references: lines(references)}
  end

  defp write(collected, priv) do
    priv
    |> Path.join("*.pot")
    |> Path.wildcard()
    |> Enum.map(&Path.basename(&1, ".pot"))
    |> Enum.concat(Map.keys(collected))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.each(&write_template(Path.join(priv, "#{&1}.pot"), Map.get(collected, &1, [])))
  end

  # The site's Gettext templates are this task's to write.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_template(path, messages) do
    existing = read(path)
    merged = merge(existing, messages)
    content = merged |> Expo.PO.compose() |> IO.iodata_to_binary()

    cond do
      File.exists?(path) and File.read!(path) == content -> :ok
      not File.exists?(path) and merged.messages == [] -> :ok
      true -> write!(path, content)
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp write!(path, content) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
    Mix.shell().info("Wrote #{Path.relative_to_cwd(path)}")
  end

  defp read(path) do
    case File.exists?(path) do
      true -> Expo.PO.parse_file!(path)
      false -> %Expo.Messages{headers: [""], top_comments: @new_template_comment, messages: []}
    end
  end

  @doc """
  Merges the `collected` messages of the packages into the site's `template`.

  Every `deps/` reference of the template is replaced by the collected ones: a message keeps its
  place and takes the packages' references, a message only the packages had and no longer have
  goes, and a collected message the template lacks follows at the end, sorted. A message the site's
  own code marks keeps the site's references only, as `mix gettext.extract` writes it, and a
  message with no reference at all, written by hand, is left as it is.

      merge(%Expo.Messages{messages: [site_message]}, [package_message])
      #=> %Expo.Messages{messages: [site_message, package_message]}
  """
  @spec merge(Expo.Messages.t(), [Expo.Message.t()]) :: Expo.Messages.t()
  def merge(%Expo.Messages{messages: messages} = template, collected) do
    by_key = collected |> Enum.group_by(&Expo.Message.key/1) |> Map.new(&combine/1)
    present = MapSet.new(messages, &Expo.Message.key/1)

    kept = Enum.flat_map(messages, &refresh(&1, Map.get(by_key, Expo.Message.key(&1))))

    added =
      by_key
      |> Map.drop(MapSet.to_list(present))
      |> Map.values()
      |> Enum.sort_by(&Expo.Message.key/1)

    %{template | messages: kept ++ added}
  end

  # Two packages may mark the same words: one message with the references of both.
  defp combine({key, [first | _rest] = messages}),
    do: {key, %{first | references: lines(Enum.flat_map(messages, &references/1))}}

  defp refresh(message, from_packages) do
    references = references(message)
    own = Enum.reject(references, &deps_reference?/1)

    case {references, own, from_packages} do
      {[], _own, nil} -> [message]
      {_references, [], nil} -> []
      {_references, [], packages} -> [%{message | references: packages.references}]
      {_references, own, _packages} -> [%{message | references: lines(own)}]
    end
  end

  defp deps_reference?({file, _line}), do: Regex.match?(@deps_reference, file)
  defp deps_reference?(file), do: Regex.match?(@deps_reference, file)

  defp references(message), do: List.flatten(message.references)

  defp lines(references), do: references |> Enum.uniq() |> Enum.sort() |> Enum.map(&[&1])

  defp merge_args([]), do: ["--no-fuzzy"]
  defp merge_args(args), do: args
end
