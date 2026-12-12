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
