# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Stepper do
  @moduledoc """
  The steps of something that goes in order (a run's steps, an import's stages, a checkout), drawn
  as a lane: one round stop per step joined by a line, its name, its state's pill and a short meta
  line under it. A line between two steps has one colour, from both of them: green after a step
  that is done, purple into the step running now, pale green after a step kept from before, and
  grey into a step not reached or after a step that did not finish (waiting, skipped, failed).
  Both halves of a line carry the same `data-line` (`done`, `run`, `kept` or `off`).

      <Stepper.lane steps={@steps} selected={@step_id} event="pick_step" testid="run-lane" />

  A step is `%{id: "fetch", name: "Fetch", state: :done}`, with an optional `meta` ("1.2 s",
  "7 of 10 branches"), and an optional `icon` for the kind of step, one of `icons/0`: `"bolt"`
  (an automation), `"spark"` (AI), `"plug"` (a tool call), `"shield"` (a check), `"user"` (a
  person decides), `"code"` (a coding agent), `"branch"` (a condition), `"clock"` (a wait) and
  `"list"` (for each item). A stop with an icon draws it in its state's colours (pale for a kept
  or not reached step) in place of the state's own icon below; a stop without one, or with a name
  not in `icons/0`, keeps the state's icon. Its `state` is one of `states/0`:

  | State | Words | Look |
  |---|---|---|
  | `:done` | Done | green, a white check |
  | `:kept` | Kept from before | pale green check (done in an earlier attempt) |
  | `:run` | Running | indigo, a ring turning around its stop |
  | `:wait` | Waiting | amber, a person, a soft amber halo |
  | `:fail` | Failed | red, a white warning sign |
  | `:stopped` | Stopped here | grey pause |
  | `:skipped` | Skipped | dashed |
  | `:todo` | Not reached | plain |

  A step may carry its own `pill`, `%{label: "Rejected", tone: :bad}` (the shape of `state/1`),
  when its end says more than its state: a person's step that is done says how it was answered.
  The pill draws those words in that tone; the stop, its line and `data-state` keep the state, but
  the stop of a `:done` step whose pill's tone is `:warn` is amber, since it ended and did not do
  its work.
  `pill/1` takes the same `pill` attribute. A pill carries `data-tone`.

  The step whose record is open (`selected`) gets an indigo border and one soft indigo halo, a
  box shadow centred on its stop whatever its state (it takes the place of a waiting step's amber
  halo); the stop carries `data-halo` (`current`, `wait` or none). The lane pads its top and bottom
  so the halo and the running ring are never cut by its scroll box.

  Each step keeps its own column: a long name wraps onto at most two lines under its stop (the
  whole name is its `title`), a column is never narrower than its pill, and when the columns do
  not fit the lane scrolls sideways inside its box instead of letting names overlap.

  With an `event`, a press on a stop sends it with `phx-value-step` (and `target`, for a
  component); without one the stops are not pressable. `orientation` is `:responsive` (a column
  on a phone, a row from a small screen up), `:horizontal` or `:vertical`. `pill/1` is a state's
  pill alone, for a record's head; the lane draws it without its dot (`dot={false}`).

  Each stop carries `data-state` (and `data-icon` when it draws one), and the testids
  `<testid>-step-<id>`, `<testid>-pick-<id>`, `<testid>-name-<id>` and `<testid>-meta-<id>`, so a
  page's tests find a step by its id.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @states [:done, :kept, :run, :wait, :fail, :stopped, :skipped, :todo]
  @icons ~w(bolt spark plug shield user code branch clock list)

  @doc "Every icon a step may carry for its kind (`:icon` on a step)."
  @spec icons() :: [String.t()]
  def icons, do: @icons

  @doc "Every state a step may be in, in the order a lane reads them."
  @spec states() :: [atom()]
  def states, do: @states

  @doc "The words and tone (`:ok`, `:info`, `:warn`, `:bad`, `:mute`) of a step's state."
  @spec state(atom()) :: %{label: String.t(), tone: atom()}
  def state(:done), do: %{label: gettext("Done"), tone: :ok}
  def state(:kept), do: %{label: gettext("Kept from before"), tone: :mute}
  def state(:run), do: %{label: gettext("Running"), tone: :info}
  def state(:wait), do: %{label: gettext("Waiting"), tone: :warn}
  def state(:fail), do: %{label: gettext("Failed"), tone: :bad}
  def state(:stopped), do: %{label: gettext("Stopped here"), tone: :mute}
  def state(:skipped), do: %{label: gettext("Skipped"), tone: :mute}
  def state(_todo), do: %{label: gettext("Not reached"), tone: :mute}

  @doc "The pill of a step's state, or of its own `pill` words and tone when it has them."
  attr(:state, :atom, required: true)
  attr(:pill, :map, default: nil, doc: "`%{label, tone}` in place of the state's words and tone")
  attr(:dot, :boolean, default: true, doc: "a small dot of the state's tone before its words")
  attr(:testid, :string, default: nil)

  @spec pill(map()) :: Phoenix.LiveView.Rendered.t()
  def pill(assigns) do
    assigns = assign(assigns, :entry, assigns.pill || state(assigns.state))

    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
        pill_class(@entry.tone)
      ]}
      data-testid={@testid}
      data-state={@state}
      data-tone={@entry.tone}
    >
      <span
        :if={@dot}
        class={[
          "h-1.5 w-1.5 flex-none rounded-full",
          dot_class(@entry.tone),
          @state in [:run, :wait] && "animate-pulse"
        ]}
      ></span>
      {@entry.label}
    </span>
    """
  end

  @doc "The lane of steps; see the module's doc."
  attr(:steps, :list, required: true)
  attr(:selected, :any, default: nil)
  attr(:event, :string, default: nil)
  attr(:target, :any, default: nil)

  attr(:orientation, :atom,
    default: :responsive,
    values: [:responsive, :horizontal, :vertical]
  )

  attr(:testid, :string, default: "stepper")

  @spec lane(map()) :: Phoenix.LiveView.Rendered.t()
  def lane(assigns) do
    assigns =
      assigns
      |> assign(:last, length(assigns.steps) - 1)
      |> assign(:icons, @icons)
      |> assign(:lines, lines(assigns.steps))

    ~H"""
    <ol
      class={["m-0 flex list-none p-0", list_class(@orientation)]}
      data-testid={@testid}
      data-orientation={@orientation}
    >
      <li
        :for={{step, index} <- Enum.with_index(@steps)}
        class={["flex", item_class(@orientation)]}
        data-testid={"#{@testid}-step-#{step.id}"}
        data-state={step.state}
      >
        <div class={["flex items-center", stop_row_class(@orientation)]}>
          <span
            class={[
              "h-[3px] flex-1",
              line_shown(@orientation),
              line_class(index > 0 && Enum.at(@lines, index - 1))
            ]}
            data-line={index > 0 && Enum.at(@lines, index - 1)}
          />
          <button
            type="button"
            disabled={is_nil(@event)}
            phx-click={@event}
            phx-target={@target}
            phx-value-step={step.id}
            aria-pressed={to_string(step.id == @selected)}
            aria-label={gettext("Show the record of {$step}", step: step.name)}
            title={step.name}
            data-testid={"#{@testid}-pick-#{step.id}"}
            data-halo={halo(step, @selected)}
            data-icon={step[:icon] in @icons && step[:icon]}
            class={[
              "relative flex size-11 flex-none items-center justify-center rounded-full border-2 p-0 transition-colors",
              stop(look(step)),
              halo_class(halo(step, @selected), look(step)),
              @event && "cursor-pointer"
            ]}
          >
            <svg
              class="size-[18px]"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              stroke-width="1.7"
              stroke-linecap="round"
              stroke-linejoin="round"
              aria-hidden="true"
            >
              <path d={icon(step[:icon], step.state)} />
            </svg>
            <span
              :if={step.state == :run}
              class="absolute -inset-[5px] animate-spin rounded-full border-2 border-transparent border-t-[#6d69e6]"
            />
          </button>
          <span
            class={[
              "h-[3px] flex-1",
              line_shown(@orientation),
              line_class(index < @last && Enum.at(@lines, index))
            ]}
            data-line={index < @last && Enum.at(@lines, index)}
          />
        </div>
        <div class={text_class(@orientation)}>
          <div
            class="line-clamp-2 text-[12px] font-bold leading-[1.35] text-[#17161a] wrap-anywhere"
            title={step.name}
            data-testid={"#{@testid}-name-#{step.id}"}
          >
            {step.name}
          </div>
          <div class="mt-[5px]"><.pill state={step.state} pill={step[:pill]} dot={false} /></div>
          <div
            :if={step[:meta]}
            class="mt-[5px] font-mono text-[10.5px] text-[#5c5a54]"
            data-testid={"#{@testid}-meta-#{step.id}"}
          >
            {step.meta}
          </div>
        </div>
      </li>
    </ol>
    """
  end

  defp look(%{state: :done, pill: %{tone: :warn}}), do: :warned
  defp look(%{state: state}), do: state

  defp halo(%{id: id}, id), do: :current
  defp halo(%{state: :wait}, _selected), do: :wait
  defp halo(_step, _selected), do: nil

  defp halo_class(:current, _state),
    do: "border-[#5b57d6] shadow-[0_0_0_4px_rgba(109,105,230,0.26)]"

  defp halo_class(:wait, state), do: [border(state), "shadow-[0_0_0_5px_rgba(224,162,58,0.18)]"]
  defp halo_class(nil, state), do: border(state)

  defp list_class(:responsive),
    do: "flex-col gap-3 py-2 sm:flex-row sm:items-start sm:gap-0 sm:overflow-x-auto"

  defp list_class(:horizontal), do: "flex-row items-start overflow-x-auto py-2"
  defp list_class(:vertical), do: "flex-col gap-3 py-2"

  defp item_class(:responsive),
    do:
      "min-w-0 items-center gap-3 sm:min-w-auto sm:flex-[1_1_0] sm:flex-col sm:gap-0 sm:text-center"

  defp item_class(:horizontal), do: "flex-[1_1_0] flex-col items-center text-center"
  defp item_class(:vertical), do: "min-w-0 items-center gap-3"

  defp stop_row_class(:responsive), do: "sm:w-full"
  defp stop_row_class(:horizontal), do: "w-full"
  defp stop_row_class(:vertical), do: nil

  defp line_shown(:responsive), do: "hidden sm:block"
  defp line_shown(:horizontal), do: "block"
  defp line_shown(:vertical), do: "hidden"

  defp text_class(:responsive), do: "min-w-0 sm:mt-[9px] sm:w-full sm:min-w-28 sm:px-1.5"
  defp text_class(:horizontal), do: "mt-[9px] w-full min-w-28 px-1.5"
  defp text_class(:vertical), do: "min-w-0"

  defp lines(steps) do
    steps
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [from, to] -> line(from.state, to.state) end)
  end

  defp line(_from, :todo), do: :off
  defp line(:done, :run), do: :run
  defp line(:done, _to), do: :done
  defp line(:kept, _to), do: :kept
  defp line(_from, _to), do: :off

  defp line_class(false), do: "bg-transparent"
  defp line_class(:done), do: "bg-[#1f9d6b]"
  defp line_class(:run), do: "bg-[#6d69e6]"
  defp line_class(:kept), do: "bg-[#cfe9db]"
  defp line_class(:off), do: "bg-[#e4e2dc]"

  defp stop(:done), do: "bg-[#1f9d6b] text-white"
  defp stop(:warned), do: "bg-[#e0a23a] text-white"
  defp stop(:kept), do: "bg-[#cfe9db] text-[#177a53]"
  defp stop(:run), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp stop(:wait), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp stop(:fail), do: "bg-[#c8546d] text-white"
  defp stop(:stopped), do: "bg-[#f2f1ec] text-[#5c5a54]"
  defp stop(:skipped), do: "border-dashed bg-[#faf9f6] text-[#b2afa8]"
  defp stop(_todo), do: "bg-white text-[#a8a5a0]"

  defp border(:done), do: "border-[#1f9d6b]"
  defp border(:kept), do: "border-[#cfe9db]"
  defp border(:run), do: "border-[#6d69e6]"
  defp border(state) when state in [:wait, :warned], do: "border-[#e0a23a]"
  defp border(:fail), do: "border-[#c8546d]"
  defp border(:stopped), do: "border-[#a8a5a0]"
  defp border(:skipped), do: "border-[#d6d3cb]"
  defp border(_todo), do: "border-[#e4e2dc]"

  defp pill_class(:ok), do: "bg-[#edf7f1] text-[#177a53]"
  defp pill_class(:info), do: "bg-[#eeedfb] text-[#4f4bcc]"
  defp pill_class(:warn), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp pill_class(:bad), do: "bg-[#fbeef1] text-[#a23a52]"
  defp pill_class(_mute), do: "bg-[#f2f1ec] text-[#5c5a54]"

  defp dot_class(:ok), do: "bg-[#1f9d6b]"
  defp dot_class(:info), do: "bg-[#6d69e6]"
  defp dot_class(:warn), do: "bg-[#e0a23a]"
  defp dot_class(:bad), do: "bg-[#c8546d]"
  defp dot_class(_mute), do: "bg-[#a8a5a0]"

  defp icon("bolt", _state), do: "M13 2L4 14h7l-1 8 9-12h-7z"

  defp icon("spark", _state),
    do:
      "M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8zM19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z"

  defp icon("plug", _state), do: "M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0zM12 17v4"
  defp icon("shield", _state), do: "M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z"
  defp icon("user", _state), do: "M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0"
  defp icon("code", _state), do: "M8 8l-4 4 4 4M16 8l4 4-4 4M13.5 5l-3 14"
  defp icon("branch", _state), do: "M6 3v18M18 21v-6a4 4 0 0 0-4-4H6"
  defp icon("clock", _state), do: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2"
  defp icon("list", _state), do: "M4 6h16M4 12h16M4 18h16"
  defp icon(_none, state), do: icon(state)

  defp icon(state) when state in [:done, :kept], do: "m4.5 12.75 6 6 9-13.5"
  defp icon(:run), do: "M7 5.5v13l11-6.5-11-6.5Z"

  defp icon(:wait),
    do: "M15.75 6a3.75 3.75 0 1 1-7.5 0 3.75 3.75 0 0 1 7.5 0ZM4.5 20.1a7.5 7.5 0 0 1 15 0"

  defp icon(:fail),
    do:
      "M12 9v3.75m0 3.75h.01M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0Z"

  defp icon(:stopped), do: "M15.75 5.25v13.5m-7.5-13.5v13.5"
  defp icon(:skipped), do: "M6 18 18 6M6 6l12 12"
  defp icon(_todo), do: "M12 6v6h4.5m4.5 0a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z"
end
