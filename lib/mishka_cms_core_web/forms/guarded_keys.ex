# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Forms.GuardedKeys do
  @moduledoc """
  A guarded_struct module's fields as the keys of a mishka_gervaz `:key_map` field, so one gervaz
  form draws settings whose shape is a guarded struct chosen at run time (a workflow step type's
  settings, an extension's options) with no Ash resource per shape.

      field :settings, :key_map do
        live_errors true
        options fn state -> GuardedKeys.keys(state.defaults[:settings_module]) end
      end

  Each `field` and `dynamic_field` the module declares, in its order, is one key. The control
  comes from the field's derives:

  | Derive | Control |
  |---|---|
  | `validate(enum=…)` | `:select` of its values |
  | `validate(integer)`, `float`, `number` | `:number` |
  | `validate(boolean)` | `:toggle` |
  | `validate(list)`, `map`, a `dynamic_field` | `:json` |
  | `validate(max_len=…)` over 10,000 | `:textarea` |
  | anything else | `:text` |

  An enforced field is a required key, and the field's default is its placeholder: a `:json` key's
  default spelled as JSON (`{}` for an empty map), any other as text. `sub_field`, `virtual_field`
  and `conditional_field` entries draw no key.

  gervaz casts what the form posts to these types itself (`MishkaGervaz.Form.Types.Field.KeyMap`).
  `cast/2` does the same for params a form hook receives before gervaz reads them.
  """

  alias MishkaGervaz.Form.Types.Field.KeyMap

  @doc "The `:key_map` keys of every field `module` declares, in its order."
  @spec keys(module()) :: [keyword()]
  def keys(module) do
    for %{name: name, kind: kind} = meta <- GuardedStruct.Info.describe(module).fields,
        kind in [:field, :dynamic_field] do
      {type, options} = control(kind, ops(meta))

      [
        name: name,
        type: type,
        options: options,
        label: label(name),
        required: meta.enforce?,
        placeholder: placeholder(Map.get(meta, :default), type)
      ]
    end
  end

  @doc """
  What a `:key_map` of `keys(module)` posts, as gervaz reads it: blank keys dropped, a `:number`
  key an integer or a float, a `:toggle` a boolean, a `:json` key the value its JSON spells. Keys
  the module does not declare are dropped.
  """
  @spec cast(map(), module()) :: map()
  def cast(params, module) when is_map(params),
    do: KeyMap.parse_params(params, %{keys: keys(module)})

  defp ops(%{__derive_ops__: %{validate: validate}}) when is_list(validate),
    do: Enum.flat_map(validate, &unwrap/1)

  defp ops(_meta), do: []

  defp unwrap(%{optional: inner}) when is_list(inner), do: inner
  defp unwrap(op), do: [op]

  defp control(:dynamic_field, _ops), do: {:json, []}

  defp control(:field, ops) do
    cond do
      enum = enum(ops) -> {:select, enum}
      Enum.any?(ops, &(&1 in [:integer, :float, :number])) -> {:number, []}
      :boolean in ops -> {:toggle, []}
      Enum.any?(ops, &(&1 in [:list, :map])) -> {:json, []}
      Enum.any?(ops, &match?({:max_len, max} when max > 10_000, &1)) -> {:textarea, []}
      true -> {:text, []}
    end
  end

  defp enum(ops), do: Enum.find_value(ops, &enum_values/1)

  defp enum_values({:enum, values}), do: values
  defp enum_values(_op), do: nil

  defp label(name),
    do: name |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()

  defp placeholder(nil, _type), do: nil
  defp placeholder([], _type), do: nil
  defp placeholder(value, _type) when is_binary(value), do: value

  defp placeholder(value, :json) do
    case Jason.encode(value) do
      {:ok, json} -> json
      {:error, _unspelled} -> inspect(value)
    end
  end

  defp placeholder(value, _type), do: inspect(value)
end
