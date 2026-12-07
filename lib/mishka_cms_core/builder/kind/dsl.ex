# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Dsl.PaletteTab do
  @moduledoc "A tab of an editor kind's palette: a `tab` of its `palette` section."
  defstruct [:name, :label, :entries, :shown, :__identifier__, :__spark_metadata__]

  @type t :: %__MODULE__{
          name: atom(),
          label: String.t(),
          entries: {module(), atom()},
          shown: {module(), atom()} | nil
        }
end

defmodule MishkaCmsCore.Builder.Kind.Dsl.RailTab do
  @moduledoc "A tab of an editor kind's right rail: a `tab` of its `rail` section."
  defstruct [:name, :label, :icon, :selection, :render, :__identifier__, :__spark_metadata__]

  @type t :: %__MODULE__{
          name: atom(),
          label: String.t(),
          icon: String.t() | nil,
          selection: :node | :container | :edge | nil,
          render: :assistant | module() | {module(), atom()}
        }
end

defmodule MishkaCmsCore.Builder.Kind.Dsl.Action do
  @moduledoc """
  A button of an editor kind's toolbar or top bar: an `action` of either section. `place`, `tone`
  and `shown` are read for a top bar action alone; a toolbar action keeps `place: :bar`, no tone
  and is always shown. `priority` says which button a narrow bar hands to its ••• menu first.
  """
  defstruct [
    :name,
    :label,
    :run,
    :icon,
    :tone,
    :shown,
    :priority,
    :__identifier__,
    primary: false,
    place: :bar,
    __spark_metadata__: nil
  ]

  @type run ::
          :tidy
          | :fit
          | :zoom_in
          | :zoom_out
          | :toggle_overlay
          | {:op, atom()}
          | {:window, module()}
          | {:drawer, module()}

  @type t :: %__MODULE__{
          name: atom(),
          label: String.t() | {module(), atom()} | nil,
          run: run(),
          icon: String.t() | nil,
          primary: boolean(),
          priority: 1..3 | nil,
          place: :bar | :status | :title | :more,
          tone: {module(), atom()} | nil,
          shown: {module(), atom()} | nil
        }
end

defmodule MishkaCmsCore.Builder.Kind.Dsl do
  @moduledoc """
  The sections of `MishkaCmsCore.Builder.Kind`: what an editor kind tells the builder about the
  document it edits and the editor around it.

  `editor` is the only section a kind must write; it names the kind's key and its document module.
  `graph` is read when the canvas is `:graph`, and `chrome` says how the builder's frame is drawn
  around it. `palette`, `rail`, `toolbar` and `topbar` add the kind's own tabs, buttons and chips
  to the builder's frame. `stage` turns on the publish button, its menu and the version pill, and
  `preview` the Preview button; each needs its document callback (`publish/3`, `preview/4`).
  `audit` names the template and UI adapter the right rail's Audit is drawn with.

  A `render`, `run`, `entries` or `shown` is a module or a `{module, function}`, never a closure:
  a kind is read at run time from an installer event, the `MishkaCmsCore.Builder.Descriptor` rule.
  """

  alias MishkaCmsCore.Builder.Kind.Dsl
  alias MishkaCmsCore.Builder.Kind.Verifiers

  @mf {:tuple, [:atom, :atom]}

  @built_in_runs [:tidy, :fit, :zoom_in, :zoom_out, :toggle_overlay]

  @tone_colours {:or,
                 [
                   :string,
                   {:keyword_list,
                    [
                      line: [type: :string, required: true, doc: "The line and its ports."],
                      fill: [type: :string, doc: "The label's fill."],
                      border: [type: :string, doc: "The label's border."],
                      ink: [type: :string, doc: "The label's words."]
                    ]}
                 ]}

  @run_type {:or,
             [
               {:in, @built_in_runs},
               {:tuple, [{:in, [:op, :window, :drawer]}, :atom]}
             ]}

  @editor %Spark.Dsl.Section{
    name: :editor,
    describe: "Which document the kind edits, how the editor draws it and who may open it.",
    examples: [
      """
      editor do
        key "automation.workflow"
        label "Workflow builder"
        canvas :graph
        editing :single
        autosave :each_change
        views [:canvas, :outline, :code]
        permissions ["admin:dashboard:automation:workflow"]
        document MyExtensionWeb.Builder.Document
      end
      """
    ],
    schema: [
      key: [
        type: :string,
        required: true,
        doc:
          "The kind's key, unique across every kind: the section in the builder's address (`/runtime/builder/<key>/<id>`), the action of a route an extension points at the builder, and the `section` its sessions and builder events carry."
      ],
      label: [type: :string, required: true, doc: "The editor's name, as an admin reads it."],
      document: [
        type: :atom,
        required: true,
        doc: "The module that implements `MishkaCmsCore.Builder.Kind.Document` for this kind."
      ],
      canvas: [
        type: :atom,
        default: :graph,
        doc:
          "The canvas type that draws the document: the `key` of an entry on `builder:canvases`. The builder brings `:graph` (containers, nodes and edges) and `:flow` (the page editor's); a plugin may add others, and the builder refuses to open a kind whose canvas no entry names."
      ],
      editing: [
        type: {:in, [:shared, :single]},
        default: :shared,
        doc:
          "`:shared` lets everyone who opens the record edit it, each admin in a session of their own, so when two edit at once the last save wins and overwrites the other's. A kind whose record must have one editor at a time uses `:single`: the first to open it holds it and the rest watch, until it is let go or the holder is idle for `hold_idle`."
      ],
      autosave: [
        type: {:in, [:each_change, :staged]},
        default: :each_change,
        doc:
          "`:each_change` saves after every change; `:staged` keeps the page editor's draft and publish."
      ],
      persists: [
        type: :boolean,
        default: true,
        doc:
          "Whether `save/2` writes the document to a record. `false` for a kind whose save writes nowhere, such as a demo: the editor then says its changes are kept in this editing session, which ends when it is idle for 24 hours or the server restarts, rather than saved."
      ],
      views: [
        type: {:list, {:in, [:canvas, :outline, :code]}},
        default: [:canvas],
        doc:
          "The views the editor offers, the first one opening. `:code` needs `code/2`. A plugin adds a view of its own on `builder:views`."
      ],
      code: [
        type: :keyword_list,
        keys: [
          language: [
            type: :string,
            default: "text",
            doc:
              "The language the Code view's editor colours and checks the text as, such as `\"json\"`."
          ],
          write: [
            type: :boolean,
            default: false,
            doc:
              "Whether the holder of the document may edit the text and apply it. `true` needs `from_code/3`; a watcher always reads only."
          ]
        ],
        default: [language: "text", write: false],
        doc: "How the `:code` view shows the document's text, and whether it can be edited."
      ],
      permissions: [
        type: {:list, :string},
        default: [],
        doc:
          "Permission names, holding any one is enough to open the editor. Empty means every admin."
      ],
      hold_idle: [
        type: :pos_integer,
        default: :timer.minutes(10),
        doc: "Milliseconds an idle holder keeps a `:single` document before it is released."
      ],
      selection_params: [
        type: :keyword_list,
        keys: [
          node: [type: :string, default: "node", doc: "The param that names a chosen node."],
          container: [
            type: :string,
            default: "container",
            doc: "The param that names a chosen container."
          ],
          edge: [type: :string, default: "edge", doc: "The param that names a chosen edge."]
        ],
        default: [node: "node", container: "container", edge: "edge"],
        doc:
          "The names the editor's address gives what is chosen, in the kind's own words: a workflow kind writes `selection_params node: \"step\", container: \"group\"` for `?step=fetch` and `?group=collect`. A name left out keeps the builder's."
      ]
    ]
  }

  @graph %Spark.Dsl.Section{
    name: :graph,
    describe:
      "How the `:graph` canvas draws the kind's document. Read only when `canvas` is `:graph`.",
    examples: [
      """
      graph do
        edges_join :containers
        zoom min: 60, max: 130, step: 10
        container_width 262
        node_component {MyExtensionWeb.Builder.Nodes, :step}
        container_component {MyExtensionWeb.Builder.Nodes, :group}
        ports sides: [:left, :right, :top, :bottom], anchor: :header
        edge corner: 6, stub: 16
        snap guides: 6, grid: 0
        direction :right
      end
      """
    ],
    schema: [
      edges_join: [
        type: {:in, [:containers, :nodes]},
        default: :containers,
        doc: "What an edge joins: one container to another, or one node to another."
      ],
      zoom: [
        type: :keyword_list,
        keys: [
          min: [type: :pos_integer, default: 60, doc: "The smallest zoom, in percent."],
          max: [type: :pos_integer, default: 130, doc: "The largest zoom, in percent."],
          step: [type: :pos_integer, default: 10, doc: "One press of zoom in or out, in percent."]
        ],
        default: [min: 60, max: 130, step: 10],
        doc: "The zoom range of the canvas, in percent."
      ],
      container_width: [
        type: :pos_integer,
        default: 262,
        doc: "A container's width in pixels."
      ],
      minimap: [type: :boolean, default: true, doc: "Whether the canvas draws a minimap."],
      node_component: [
        type: @mf,
        doc: "The function component that draws a node, `{module, function}`."
      ],
      container_component: [
        type: @mf,
        doc: "The function component that draws a container's body, `{module, function}`."
      ],
      edge_label_component: [
        type: @mf,
        doc: "The function component that draws an edge's label, `{module, function}`."
      ],
      router: [
        type: :atom,
        doc:
          "The module that draws the edges' lines: it answers `routes/2` and `route/3` of the builder's router behaviour (`MishkaCmsBuilder.Graph.Route`). The builder's own router when left out."
      ],
      layout: [
        type: :atom,
        doc:
          "The module that places the containers: it answers `tidy/2`, `land/3` and `settle/3` of the builder's layout behaviour (`MishkaCmsBuilder.Graph.Layout`). The builder's own layout when left out."
      ],
      ports: [
        type: :keyword_list,
        keys: [
          sides: [
            type: {:list, {:in, [:left, :right, :top, :bottom]}},
            default: [:left, :right, :top, :bottom],
            doc: "The sides of a card an edge may leave or enter by."
          ],
          anchor: [
            type: {:in, [:header, :middle]},
            default: :header,
            doc:
              "Where a port on the left or right side sits: on the header line, so adding a node moves no edge, or at the middle of the card's height."
          ]
        ],
        default: [sides: [:left, :right, :top, :bottom], anchor: :header],
        doc: "Where the edges join a card."
      ],
      edge: [
        type: :keyword_list,
        keys: [
          corner: [
            type: :non_neg_integer,
            default: 6,
            doc: "The radius of a line's corners, in pixels."
          ],
          stub: [
            type: :non_neg_integer,
            default: 16,
            doc: "How far a line runs straight out of its port before it turns, in pixels."
          ],
          air: [
            type: :non_neg_integer,
            default: 12,
            doc: "How far a line keeps from a card it passes, in pixels."
          ],
          lane: [
            type: :non_neg_integer,
            default: 8,
            doc: "The gap between two lines that run side by side, in pixels."
          ],
          width: [
            type: :number,
            default: 1.75,
            doc: "The line's stroke width, in pixels. A chosen line is drawn one pixel wider."
          ],
          ends: [
            type: {:in, [:arrow, :dots]},
            default: :arrow,
            doc:
              "How a line's ends are drawn: `:arrow` puts an arrowhead where it enters, `:dots` draws no arrowhead and rings the two ports it joins in the line's colour, always shown."
          ]
        ],
        default: [corner: 6, stub: 16, air: 12, lane: 8, width: 1.75, ends: :arrow],
        doc: "The numbers and the ends the builder's router draws a line with."
      ],
      connect: [
        type: :boolean,
        default: true,
        doc:
          "Whether an admin may drag a new edge from a card's port to another card. The edge it makes comes from the document's `new_edge/4`."
      ],
      snap: [
        type: :keyword_list,
        keys: [
          guides: [
            type: :non_neg_integer,
            default: 6,
            doc:
              "How close, in pixels, a dragged card's edge or centre must come to another card's to snap to it. `0` turns the guides off."
          ],
          grid: [
            type: :non_neg_integer,
            default: 0,
            doc: "The grid a dragged card snaps to, in pixels. `0` turns the grid off."
          ]
        ],
        default: [guides: 6, grid: 0],
        doc: "How a dragged card snaps into place."
      ],
      direction: [
        type: {:in, [:right, :down]},
        default: :right,
        doc: "Which way Tidy up lays the graph out: columns left to right, or rows top to bottom."
      ],
      words: [
        type: :keyword_list,
        keys: [
          node: [type: :string, default: "node", doc: "One node, as in \"Added a node\"."],
          nodes: [type: :string, default: "nodes", doc: "More than one node."],
          container: [type: :string, default: "container", doc: "One container."],
          containers: [type: :string, default: "containers", doc: "More than one container."],
          edge: [type: :string, default: "connection", doc: "One edge."],
          edges: [type: :string, default: "connections", doc: "More than one edge."]
        ],
        default: [
          node: "node",
          nodes: "nodes",
          container: "container",
          containers: "containers",
          edge: "connection",
          edges: "connections"
        ],
        doc:
          "What the kind calls a node, a container and an edge, such as \"step\", \"group\" and \"pipe\": the words of the History's steps (\"Added a step\") and of the canvas's own lines (\"Drop a step here\"). Each is translated where it is said. A word left out keeps the builder's."
      ],
      edge_colours: [
        type: :keyword_list,
        keys: [
          plain: [type: @tone_colours, default: "#8a877f", doc: "A plain edge."],
          ok: [type: @tone_colours, default: "#1f9d6b", doc: "An edge taken when it went well."],
          no: [type: @tone_colours, default: "#c2410c", doc: "An edge taken when it did not."],
          loop: [type: @tone_colours, default: "#6d5bd0", doc: "An edge that goes back."]
        ],
        default: [plain: "#8a877f", ok: "#1f9d6b", no: "#c2410c", loop: "#6d5bd0"],
        doc:
          "The CSS colours of each edge tone: one colour for its line, ports and label, or `[line:, fill:, border:, ink:]` for a line and a tinted label (its fill, its border and its words). A tone left out keeps the builder's; `MishkaCmsCore.Builder.Kind.Info.edge_tones/1` answers all four colours of every tone."
      ]
    ]
  }

  @chrome %Spark.Dsl.Section{
    name: :chrome,
    describe:
      "How the builder's frame around the kind's canvas is drawn: the left panel, the windows, the canvas's foot and the Assistant's empty state.",
    examples: [
      """
      chrome do
        left_width 320
        window width: 620, radius: 20
        narrow_notice "The builder needs a wide screen. On a phone you can read a workflow and run it."
        footer {MyExtensionWeb.Builder.RunLog, :bar}
        dark :tokens
        assistant_note "It will build or change a workflow from a sentence, and explain a run."
      end
      """
    ],
    schema: [
      left_width: [
        type: :pos_integer,
        default: 320,
        doc:
          "The left panel's width in pixels when it first opens, on a screen wide enough for it beside the canvas: the panel of the Library and the Inspector. An admin drags it between 260 and 560, and the editor keeps what they chose."
      ],
      window: [
        type: :keyword_list,
        keys: [
          width: [type: :pos_integer, default: 640, doc: "The window's largest width in pixels."],
          radius: [type: :pos_integer, default: 16, doc: "The radius of its corners in pixels."]
        ],
        default: [width: 640, radius: 16],
        doc:
          "The box a `{:window, module}` button opens: its width and its corners. It stands in the middle of the page and is never taller than the screen."
      ],
      narrow_notice: [
        type: :string,
        doc:
          "What a phone shows in place of the editor, which needs a wider screen: the kind's own sentence, translated where it is drawn. Without one the builder says the editor needs a larger screen."
      ],
      footer: [
        type: @mf,
        doc:
          "A function component drawn along the foot of the canvas, `{module, function}`, such as a line on the last run. It is handed `session`, `kind`, `overlay` (the kind's live state) and `current_user`. Nothing is drawn there when left out."
      ],
      dark: [
        type: {:in, [:filter, :tokens]},
        default: :filter,
        doc:
          "How the kind's own parts (its rail tabs, footer, windows and drawers, library tiles, and its graph's nodes and edges) go dark when the admin turns dark mode on. `:filter` keeps the light colours they draw and inverts them, which fits parts that type colours of their own. `:tokens` draws no such filter: the parts read only the builder's colour tokens (`var(--pb-*)`, in classes such as `bg-(--pb-float)` and in a graph's `edge_colours`), each of which holds a light and a dark value, so a part follows dark mode as the builder's own chrome does."
      ],
      assistant_note: [
        type: :string,
        doc:
          "What the Assistant tab says it will do once an assistant is connected, in the kind's words, under \"No assistant is connected\". Translated where it is drawn. The builder's own line when left out; a `builder:rails` plugin with the key `assistant` draws the tab in place of this empty state."
      ]
    ]
  }

  @palette_tab %Spark.Dsl.Entity{
    name: :tab,
    describe: "One tab of the palette.",
    examples: [
      "tab :steps, label: \"Steps\", entries: {MyExtensionWeb.Builder.Library, :steps}"
    ],
    target: Dsl.PaletteTab,
    args: [:name],
    identifier: :name,
    schema: [
      name: [type: :atom, required: true, doc: "The tab's name, unique in the palette."],
      label: [type: :string, required: true, doc: "The tab's label."],
      entries: [
        type: @mf,
        required: true,
        doc: "`{module, function}` called with the editor's ctx; answers the tab's entries."
      ],
      shown: [
        type: @mf,
        doc:
          "`{module, function}` called with the editor's ctx; the tab shows when it answers `true`."
      ]
    ]
  }

  @palette %Spark.Dsl.Section{
    name: :palette,
    describe: "The tabs of the left panel an admin adds nodes from.",
    schema: [
      tree: [
        type: :boolean,
        doc:
          "Whether the right rail offers a Layers tab, its first: the document as a tree to choose, rename and move its parts in. Left out, a `:graph` canvas offers it and any other does not; `MishkaCmsCore.Builder.Kind.Info.tree?/1` answers which."
      ]
    ],
    entities: [@palette_tab]
  }

  @rail_tab %Spark.Dsl.Entity{
    name: :tab,
    describe: "One tab of the right rail.",
    examples: [
      "tab :step, label: \"Step\", selection: :node, render: MyExtensionWeb.Builder.StepRail",
      "tab :assistant, label: \"Assistant\", render: :assistant"
    ],
    target: Dsl.RailTab,
    args: [:name],
    identifier: :name,
    schema: [
      name: [type: :atom, required: true, doc: "The tab's name, unique in the rail."],
      label: [type: :string, required: true, doc: "The tab's label."],
      icon: [
        type: :string,
        doc:
          "The tab's icon name. A tab without one is drawn with its label alone, and a strip too narrow for every label shows the icons with the labels as their titles."
      ],
      selection: [
        type: {:in, [:node, :container, :edge]},
        doc: "Choosing one of these on the canvas opens the tab."
      ],
      render: [
        type: {:or, [:atom, @mf]},
        required: true,
        doc:
          "A LiveComponent module, a `{module, function}` component, or `:assistant`, the builder's own."
      ]
    ]
  }

  @rail %Spark.Dsl.Section{
    name: :rail,
    describe: "The tabs of the right rail.",
    entities: [@rail_tab]
  }

  @action_schema [
    name: [type: :atom, required: true, doc: "The button's name, unique in its bar."],
    label: [
      type: {:or, [:string, @mf]},
      doc: "The button's label, or a `{module, function}` called with the editor's state."
    ],
    icon: [type: :string, doc: "The button's icon name."],
    primary: [type: :boolean, default: false, doc: "Whether the button is drawn as the main one."],
    priority: [
      type: {:in, [1, 2, 3]},
      doc:
        "Which button a narrow bar hands to its ••• menu first: `1` never leaves, `3` leaves before every `2`, and within one number the rightmost leaves first. The main (`primary`) button is `1` and any other `2` when left out."
    ],
    run: [
      type: @run_type,
      required: true,
      doc:
        "What pressing does: a built-in (`:tidy`, `:fit`, `:zoom_in`, `:zoom_out`, `:toggle_overlay`), `{:op, kind}`, `{:window, module}` or `{:drawer, module}`."
    ]
  ]

  @action %Spark.Dsl.Entity{
    name: :action,
    describe: "One button.",
    examples: [
      "action :tidy, run: :tidy",
      "action :add_group, label: \"Group\", run: {:op, :add_container}"
    ],
    target: Dsl.Action,
    args: [:name],
    identifier: :name,
    schema: @action_schema
  }

  @topbar_action %Spark.Dsl.Entity{
    name: :action,
    describe:
      "One control of the top bar: a button in the bar, a chip on the title block's status line, the press of the title itself, or an entry of the bar's More menu.",
    examples: [
      "action :history, label: \"History\", icon: \"hero-clock\", run: {:drawer, MyExtensionWeb.Builder.History}",
      "action :level, label: {MyExtensionWeb.Builder.Level, :chip}, place: :status, tone: {MyExtensionWeb.Builder.Level, :tone}, run: {:drawer, MyExtensionWeb.Builder.Level}",
      "action :rename, label: \"Rename\", place: :title, run: {:window, MyExtensionWeb.Builder.Rename}",
      "action :export, label: \"Export\", icon: \"hero-arrow-down-tray\", place: :more, shown: {MyExtensionWeb.Builder.Export, :may_export?}, run: {:window, MyExtensionWeb.Builder.Export}"
    ],
    target: Dsl.Action,
    args: [:name],
    identifier: :name,
    schema:
      @action_schema ++
        [
          place: [
            type: {:in, [:bar, :status, :title, :more]},
            default: :bar,
            doc:
              "Where it is drawn: `:bar` a button in the bar's row, `:status` a chip on the status line under the title, `:title` the press of the title itself (at most one action), which then shows a pencil on hover, `:more` an entry of the bar's More (•••) menu alone, with its icon and label."
          ],
          shown: [
            type: @mf,
            doc:
              "`{module, function}` called with the editor's ctx that answers whether this person sees the action. One it answers `false` for is not drawn, and a press on it is refused. It is asked each time the bar is drawn, so it answers from the ctx (such as the session's `meta` that `load/1` gave) rather than a read. Always shown when left out."
          ],
          tone: [
            type: @mf,
            doc:
              "For a `:status` chip: `{module, function}` called with the editor's ctx that answers the chip's tint, one of `:neutral`, `:info`, `:ok`, `:warning` and `:error`. `:neutral` when left out."
          ]
        ]
  }

  @toolbar %Spark.Dsl.Section{
    name: :toolbar,
    describe: "The buttons over the canvas.",
    entities: [@action]
  }

  @topbar %Spark.Dsl.Section{
    name: :topbar,
    describe:
      "The kind's own controls in the editor's top bar: buttons in its row, chips on its status line, and the press of its title.",
    entities: [@topbar_action]
  }

  @window {:tuple, [{:in, [:window]}, :atom]}

  @stage %Spark.Dsl.Section{
    name: :stage,
    describe:
      "The top bar's main button that publishes the document, its menu and the version pill beside it. A kind that writes this section answers `publish/3`; the tabs of the History sheet beside it come from `builder:sheet:tabs`.",
    examples: [
      """
      stage do
        publish {:window, MyExtensionWeb.Builder.PublishForm}
        read {MyExtensionWeb.Builder.Publishing, :stage}
        label {MyExtensionWeb.Builder.Publishing, :label}
        pill {MyExtensionWeb.Builder.Publishing, :pill}
        may {MyExtensionWeb.Builder.Publishing, :may_publish?}
        locked "A project publisher publishes it."
        state {MyExtensionWeb.Builder.Publishing, :state}
      end
      """
    ],
    schema: [
      publish: [
        type: @window,
        doc:
          "`{:window, module}`: the form a press on the button opens before `publish/3` runs, such as one that asks what changed. Left out, a press publishes at once."
      ],
      read: [
        type: @mf,
        doc:
          "`{module, function}` called once with the editor's ctx each time the stage is drawn again, whose answer every other function of this section finds in its ctx under `stage`: the one read of the record (its versions, its live one) that the button's words, the pill, the look and `may` share. Each function reads for itself when left out."
      ],
      label: [
        type: {:or, [:string, @mf]},
        doc:
          "The button's words, or a `{module, function}` called with the editor's ctx that answers them, such as \"Publish v3\". The builder's \"Publish\" when left out."
      ],
      pill: [
        type: @mf,
        doc:
          "`{module, function}` called with the editor's ctx that answers the version pill's words, such as \"v3 draft · v2 live\". No pill when left out."
      ],
      may: [
        type: @mf,
        doc:
          "`{module, function}` called with the editor's ctx that answers whether this person may publish. When it answers `false` the button and its publish entries are not drawn, so nobody fills a form that is refused. Everyone the editor lets in may publish when left out."
      ],
      locked: [
        type: {:or, [:string, @mf]},
        doc:
          "What the dulled button says on hover to a person `may` refuses, such as \"A project publisher publishes it.\", or a `{module, function}` called with the editor's ctx that answers it. The builder's \"You may change this draft, but not publish it.\" when left out."
      ],
      state: [
        type: @mf,
        doc:
          "`{module, function}` called with the editor's ctx that answers which look the button takes: `:changes` (there is something to publish), `:blocked` (problems stop a publish; a press opens the Audit) or `:live` (the live version is what is being edited; a quiet button). Always `:changes` when left out."
      ]
    ]
  }

  @preview %Spark.Dsl.Section{
    name: :preview,
    describe:
      "The top bar's Preview button: the document tried out on the canvas, which stays read-only until the admin goes back to editing. A kind that writes this section answers `preview/4`.",
    examples: [
      """
      preview do
        form {:window, MyExtensionWeb.Builder.PreviewForm}
        label "Try it"
      end
      """
    ],
    schema: [
      form: [
        type: @window,
        doc:
          "`{:window, module}`: the form a press opens first, such as one that takes the sample input. Left out, a press starts the preview at once."
      ],
      label: [type: :string, default: "Preview", doc: "The button's words."]
    ]
  }

  @audit %Spark.Dsl.Section{
    name: :audit,
    describe:
      "How the right rail's Audit draws the kind's findings. The Audit is a MishkaGervaz table over `MishkaCmsBuilder.AuditFinding`: its template lays the panel out (the summary card, the insight cards, the filter chips, the groups and their rows) and its UI adapter paints each piece. The builder's own template and adapter draw it when left out, as they draw the page editor's.",
    examples: [
      """
      audit do
        template MyExtensionWeb.Templates.WorkflowAudit
        ui_adapter MyExtensionWeb.AuditUIAdapter
      end
      """
    ],
    schema: [
      template: [
        type: :module,
        doc:
          "A `MishkaGervaz.Table.Behaviours.Template` that lays the Audit out in place of the builder's `MishkaCmsBuilderWeb.Templates.Audit`. It is handed what the builder's is: the rows the read returned and the Audit's context under `state.path_params`."
      ],
      ui_adapter: [
        type: :module,
        doc:
          "A MishkaGervaz UI adapter the Audit is mounted with, in place of the builder's `MishkaCmsBuilderWeb.UIAdapters.Audit`. It falls back to the builder's (`use MishkaGervaz.Behaviours.UIAdapter, fallback: MishkaCmsBuilderWeb.UIAdapters.Audit`), which passes its pieces on (`audit_summary/1`, `audit_chip/1`, `audit_group_head/1`, `audit_row/1`, `audit_passed_row/1`, `audit_fix_button/1`, `audit_note/1`), so it overrides only the pieces it wants to look different."
      ]
    ]
  }

  use Spark.Dsl.Extension,
    sections: [
      @editor,
      @graph,
      @chrome,
      @palette,
      @rail,
      @toolbar,
      @topbar,
      @stage,
      @preview,
      @audit
    ],
    verifiers: [
      Verifiers.Editor,
      Verifiers.Document,
      Verifiers.Graph,
      Verifiers.Stage,
      Verifiers.Topbar
    ]
end
