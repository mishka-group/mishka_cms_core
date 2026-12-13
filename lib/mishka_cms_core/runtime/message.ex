# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Message do
  @moduledoc """
  A translation's text as a [MessageFormat 2](https://unicode.org/reports/tr35/tr35-messageFormat.html)
  message, which `t/1` writes in the reader's language with its plural forms, digits and number
  formats (`Localize.Message`). It is the type of `MishkaCmsCore.Runtime.Translation`'s `:value`.

      Read {$count} posts

      .input {$count :number}
      .match $count
      one {{Read {$count} post}}
      *   {{Read {$count} posts}}

  A value is checked when it is saved, so a message that does not parse is refused in the admin
  and through the API with the parser's reason, and never reaches a page. A value written with
  Gettext's `%{name}` is stored as MF2's `{$name}` (`Localize.Gettext.Interpolation.mf2_source/1`),
  so a word written the old way still saves.

  `parse/1` and `format/2` are what `MishkaCmsCore.Runtime.States.TranslationsState` and
  `MishkaCmsCore.Runtime.Translations.translate/2` use: the cache keeps a parsed message, and a
  render only formats it.
  """
  use Ash.Type.NewType, subtype_of: :string, constraints: [max_length: 5000]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Localize.Gettext.Interpolation
  alias Localize.Message.Parsed

  # ASCII control characters but the tab and the line breaks, which a paragraph has: what a value's
  # `no_control` sanitizing takes out, taken out before the message is parsed, as MF2 refuses them.
  @control ~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/

  @impl Ash.Type
  def cast_input(nil, _constraints), do: {:ok, nil}

  def cast_input(value, constraints) do
    with {:ok, text} when is_binary(text) <- Ash.Type.cast_input(:string, value, constraints),
         source = text |> String.replace(@control, "") |> Interpolation.mf2_source(),
         {:ok, _parsed} <- Localize.Message.parse(source) do
      {:ok, source}
    else
      {:ok, nil} -> {:ok, nil}
      {:error, %{__exception__: true} = exception} -> {:error, refusal(exception)}
      other -> other
    end
  end

  defp refusal(exception),
    do: [
      message: dgettext_noop("errors", "is not a valid MF2 message: %{detail}"),
      detail: Exception.message(exception)
    ]

  @doc """
  `text` parsed once, for a cache to keep: `{:ok, parsed}`, or `:error` for text that is not a
  message.
  """
  @spec parse(String.t()) :: {:ok, Parsed.t()} | :error
  def parse(text) when is_binary(text) do
    case text |> Interpolation.mf2_source() |> Localize.Message.parse() do
      {:ok, parsed} -> {:ok, parsed}
      {:error, _not_a_message} -> :error
    end
  end

  @doc """
  The variables a message reads from its bindings (`{$count}`), not the ones it declares itself
  with `.local`.

      {:ok, parsed} = Message.parse("Read {$count} posts by {$name}")
      Message.variables(parsed) #=> ["count", "name"]
  """
  @spec variables(Parsed.t()) :: [String.t()]
  def variables(%Parsed{ast: ast}) do
    {read, declared} = walk(ast, {[], []})
    read |> Enum.uniq() |> Kernel.--(declared) |> Enum.sort()
  end

  @doc """
  A plural message a translator can start from for `key` in `language`: one branch for each
  plural form the language has (CLDR's cardinal categories, six for Arabic, two for English, three
  for Hebrew), `*` standing for `other`, each holding the key's own text to translate. It matches
  on `count` when the key reads one, else on the first by name of the bindings the key reads, which
  the template calling `t/1` passes as a number. The admin's Translate window offers it for the
  picked language.

      iex> MishkaCmsCore.Runtime.Message.plural_template("%{count} posts", "en")
      ".input {$count :number}\\n.match $count\\none {{{$count} posts}}\\n* {{{$count} posts}}"

      iex> MishkaCmsCore.Runtime.Message.plural_template("%{count} posts", "ar") |> String.split("\\n") |> Enum.drop(2) |> Enum.map(&hd(String.split(&1)))
      ["zero", "one", "two", "few", "many", "*"]

  `nil` for a key that reads no binding, a language with one form only (`ja`), what is not a
  language, and a key whose text cannot stand in a branch.

      iex> MishkaCmsCore.Runtime.Message.plural_template("Categories", "ar")
      nil

      iex> MishkaCmsCore.Runtime.Message.plural_template("%{count} posts", "ja")
      nil
  """
  @spec plural_template(String.t(), String.t()) :: String.t() | nil
  def plural_template(key, language) when is_binary(key) and is_binary(language) do
    source = Interpolation.mf2_source(key)

    with {:ok, parsed} <- parse(source),
         [_ | _] = variables <- variables(parsed),
         [_, _ | _] = forms <- plural_forms(language) do
      variable = if "count" in variables, do: "count", else: hd(variables)

      branches = Enum.map(forms, &"#{branch_key(&1)} {{#{source}}}")

      template =
        Enum.join([".input {$#{variable} :number}", ".match $#{variable}" | branches], "\n")

      parsed_template(template)
    else
      _no_template -> nil
    end
  end

  def plural_template(_key, _language), do: nil

  @plural_order [:zero, :one, :two, :few, :many, :other]

  defp plural_forms(language) do
    case Localize.Number.PluralRule.Cardinal.plural_rules_for(language) do
      rules when is_list(rules) -> Enum.filter(@plural_order, &Keyword.has_key?(rules, &1))
      _not_a_language -> []
    end
  end

  defp branch_key(:other), do: "*"
  defp branch_key(form), do: Atom.to_string(form)

  defp parsed_template(template) do
    case Localize.Message.parse(template) do
      {:ok, _parsed} -> template
      {:error, _cannot_stand_in_a_branch} -> nil
    end
  end

  defp walk({:local, {:variable, name}, expression}, {read, declared}),
    do: walk(expression, {read, [name | declared]})

  defp walk({:variable, name}, {read, declared}) when is_binary(name),
    do: {[name | read], declared}

  defp walk(node, acc) when is_tuple(node), do: node |> Tuple.to_list() |> walk(acc)
  defp walk(nodes, acc) when is_list(nodes), do: Enum.reduce(nodes, acc, &walk/2)
  defp walk(_leaf, acc), do: acc

  @doc """
  A parsed message written in the process's language (`Localize.get_locale/0`) with `bindings`, a
  keyword list or a map with atom or string keys: `{:ok, text}`, or `:error` when a binding it reads
  is missing or cannot be written. `opts` are `Localize.Message.format/3`'s, such as `bidi: :none`.
  """
  @spec format(Parsed.t(), keyword() | map(), keyword()) :: {:ok, String.t()} | :error
  def format(%Parsed{} = parsed, bindings, opts \\ []) do
    case Localize.Message.format(parsed, Map.new(bindings, &bound/1), opts) do
      {:ok, text} -> {:ok, text}
      {:error, _cannot} -> :error
    end
  end

  defp bound({name, value}) when is_number(value) or is_binary(value) or is_struct(value),
    do: {to_string(name), value}

  defp bound({name, value}) do
    case String.Chars.impl_for(value) do
      nil -> {to_string(name), ""}
      _printable -> {to_string(name), to_string(value)}
    end
  end
end
