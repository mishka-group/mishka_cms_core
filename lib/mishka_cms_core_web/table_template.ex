# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.TableTemplate.Transformers.Callbacks do
  @moduledoc false
  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer

  @impl true
  def transform(dsl) do
    features = Transformer.get_option(dsl, [:table_template], :features, [:paginate])
    options = Transformer.get_option(dsl, [:table_template], :default_options, [])

    callbacks =
      quote do
        @impl MishkaGervaz.Table.Behaviours.Template
        def features, do: unquote(features)

        @impl MishkaGervaz.Table.Behaviours.Template
        def default_options, do: unquote(Macro.escape(options))
      end

    {:ok, Transformer.eval(dsl, [], callbacks)}
  end
end

defmodule MishkaCmsCoreWeb.TableTemplate.Dsl do
  @moduledoc """
  The `table_template` section of `MishkaCmsCoreWeb.TableTemplate`: the gervaz template callbacks
  every table template of an extension answers the same way unless it says otherwise.
  """

  @table_template %Spark.Dsl.Section{
    name: :table_template,
    describe: """
    What the template offers its table: the gervaz features it supports and the options it takes.
    """,
    examples: [
      """
      table_template do
        features [:filter, :paginate]
        default_options compact: true
      end
      """
    ],
    schema: [
      features: [
        type: {:list, :atom},
        default: [:paginate],
        doc: "The gervaz features the template supports (`features/0`), such as `:paginate`."
      ],
      default_options: [
        type: :keyword_list,
        default: [],
        doc: "The options the template takes when the table gives none (`default_options/0`)."
      ]
    ]
  }

  use Spark.Dsl.Extension,
    sections: [@table_template],
    transformers: [MishkaCmsCoreWeb.TableTemplate.Transformers.Callbacks]
end

defmodule MishkaCmsCoreWeb.TableTemplate.Info do
  @moduledoc "Reads the `table_template` section of a `MishkaCmsCoreWeb.TableTemplate`."
  use Spark.InfoGenerator,
    extension: MishkaCmsCoreWeb.TableTemplate.Dsl,
    sections: [:table_template]
end

defmodule MishkaCmsCoreWeb.TableTemplate do
  @moduledoc """
  What every mishka_gervaz table template of an extension starts with: gervaz's template behaviour
  (`MishkaGervaz.Table.Behaviours.Template`, with its shared filters, pager, empty and error
  states), the core's translations, and the two callbacks most templates answer the same way.

      defmodule MyExtensionWeb.Templates.OrderRows do
        use MishkaCmsCoreWeb.TableTemplate

        @impl true
        def name, do: :order_rows
        ...
      end

  With no `table_template` section a template pages its rows with gervaz's pagination
  (`features/0` is `[:paginate]`) and takes no options (`default_options/0` is `[]`). A template
  that differs says so in the section (`MishkaCmsCoreWeb.TableTemplate.Dsl`):

      use MishkaCmsCoreWeb.TableTemplate

      table_template do
        features [:filter, :select, :bulk_actions, :paginate]
      end

  It is a Spark DSL, as every Mishka `use` that writes code is: the section is checked when the
  template compiles and read back with `MishkaCmsCoreWeb.TableTemplate.Info`.

  `just_arrived?/2` says whether a row came in after the list was read and is still new, for a
  template that marks such a row.
  """

  use Spark.Dsl, default_extensions: [extensions: [MishkaCmsCoreWeb.TableTemplate.Dsl]]

  alias MishkaGervaz.Table.Templates.Shared

  @doc false
  defmacro __using__(opts) do
    dsl = super(opts)

    quote do
      use MishkaGervaz.Table.Behaviours.Template
      use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
      unquote(dsl)
    end
  end

  @doc """
  Whether `record` arrived after the list was read (`MishkaGervaz.Table.Templates.Shared.arrived?/1`,
  a realtime insert) and was made in the last `within` seconds (5): a new row a template marks. A
  row placed again after an older record changed is not new. `opts`: `within:` seconds, `now:` the
  time to compare with (`DateTime.utc_now/0`).
  """
  @spec just_arrived?(map(), keyword()) :: boolean()
  def just_arrived?(record, opts \\ [])

  def just_arrived?(%{inserted_at: %DateTime{} = at} = record, opts) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    Shared.arrived?(record) and DateTime.diff(now, at) < Keyword.get(opts, :within, 5)
  end

  def just_arrived?(_record, _opts), do: false
end
