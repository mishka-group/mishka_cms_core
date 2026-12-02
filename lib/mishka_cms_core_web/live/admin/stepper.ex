# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Stepper do
  @moduledoc """
  The steps of something that goes in order (a run's steps, an import's stages, a checkout), drawn
  as a lane: one round stop per step joined by a line, its name, its state's pill and a short meta
  line under it.

      <Stepper.lane steps={@steps} selected={@step_id} event="pick_step" testid="run-lane" />

  A step is `%{id: "fetch", name: "Fetch", state: :done}`, with an optional `meta` ("1.2 s",
  "7 of 10 branches"). Its `state` is one of `states/0`:

  | State | Words | Look |
  |---|---|---|
  | `:done` | Done | green check |
  | `:kept` | Kept from before | pale green check (done in an earlier attempt) |
  | `:run` | Running | indigo, a ring turning around its stop |
  | `:wait` | Waiting | amber, a person |
  | `:fail` | Failed | red |
  | `:stopped` | Stopped here | grey pause |
  | `:skipped` | Skipped | dashed |
  | `:todo` | Not reached | plain |

  The step whose record is open (`selected`) has a ring. With an `event`, a press on a stop sends
  it with `phx-value-step` (and `target`, for a component); without one the stops are not
  pressable. `orientation` is `:responsive` (a column on a phone, a row from a small screen up),
  `:horizontal` or `:vertical`. `pill/1` is a state's pill alone, for a record's head.

  Each stop carries `data-state`, and the testids `<testid>-step-<id>`, `<testid>-pick-<id>` and
  `<testid>-meta-<id>`, so a page's tests find a step by its id.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @states [:done, :kept, :run, :wait, :fail, :stopped, :skipped, :todo]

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

  @doc "The pill of a step's state."
  attr(:state, :atom, required: true)
  attr(:testid, :string, default: nil)

  @spec pill(map()) :: Phoenix.LiveView.Rendered.t()
  def pill(assigns) do
    assigns = assign(assigns, :entry, state(assigns.state))

    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
        pill_class(@entry.tone)
      ]}
      data-testid={@testid}
      data-state={@state}
    >
      <span class={[
        "h-1.5 w-1.5 flex-none rounded-full",
        dot_class(@entry.tone),
        @state in [:run, :wait] && "animate-pulse"
      ]}></span>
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
    assigns = assign(assigns, :last, length(assigns.steps) - 1)

    ~H"""
    <ol
      class={["m-0 flex list-none p-0", list_class(@orientation)]}
      data-testid={@testid}
      data-orientation={@orientation}
    >
      <li
        :for={{step, index} <- Enum.with_index(@steps)}
        class={["flex min-w-0", item_class(@orientation)]}
        data-testid={"#{@testid}-step-#{step.id}"}
        data-state={step.state}
      >
        <div class={["flex items-center", stop_row_class(@orientation)]}>
          <span class={[
            "h-[3px] flex-1",
            line_shown(@orientation),
            index == 0 && "bg-transparent",
            index > 0 && line(step.state)
          ]} />
          <button
            type="button"
            disabled={is_nil(@event)}
            phx-click={@event}
            phx-target={@target}
            phx-value-step={step.id}
            aria-pressed={to_string(step.id == @selected)}
            aria-label={gettext("Show the record of %{step}", step: step.name)}
            title={step.name}
            data-testid={"#{@testid}-pick-#{step.id}"}
            class={[
              "relative flex size-11 flex-none items-center justify-center rounded-full border-2 p-0",
              stop(step.state),
              step.id == @selected && "ring-2 ring-[#6d69e6] ring-offset-2",
              @event && "cursor-pointer"
            ]}
          >
            <svg
              class="size-[18px]"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              stroke-width="2"
              stroke-linecap="round"
              stroke-linejoin="round"
              aria-hidden="true"
            >
              <path d={icon(step.state)} />
            </svg>
            <span
              :if={step.state == :run}
              class="absolute -inset-[5px] animate-spin rounded-full border-2 border-transparent border-t-[#6d69e6]"
            />
          </button>
          <span class={[
            "h-[3px] flex-1",
            line_shown(@orientation),
            index == @last && "bg-transparent",
            index < @last && line(Enum.at(@steps, index + 1).state)
          ]} />
        </div>
        <div class={text_class(@orientation)}>
          <div class="truncate text-[12px] font-bold text-[#17161a]">{step.name}</div>
          <div class="mt-1"><.pill state={step.state} /></div>
          <div
            :if={step[:meta]}
            class="mt-1 text-[11px] font-semibold text-[#6f6d68]"
            data-testid={"#{@testid}-meta-#{step.id}"}
          >
            {step.meta}
          </div>
        </div>
      </li>
    </ol>
    """
  end

  defp list_class(:responsive),
    do: "flex-col gap-3 sm:flex-row sm:items-start sm:gap-0 sm:overflow-x-auto"

  defp list_class(:horizontal), do: "flex-row items-start overflow-x-auto"
  defp list_class(:vertical), do: "flex-col gap-3"

  defp item_class(:responsive),
    do: "items-center gap-3 sm:min-w-[110px] sm:flex-[1_1_0] sm:flex-col sm:gap-0 sm:text-center"

  defp item_class(:horizontal), do: "min-w-[110px] flex-[1_1_0] flex-col items-center text-center"
  defp item_class(:vertical), do: "items-center gap-3"

  defp stop_row_class(:responsive), do: "sm:w-full"
  defp stop_row_class(:horizontal), do: "w-full"
  defp stop_row_class(:vertical), do: nil

  defp line_shown(:responsive), do: "hidden sm:block"
  defp line_shown(:horizontal), do: "block"
  defp line_shown(:vertical), do: "hidden"

  defp text_class(:responsive), do: "min-w-0 sm:mt-2 sm:px-1"
  defp text_class(:horizontal), do: "mt-2 min-w-0 px-1"
  defp text_class(:vertical), do: "min-w-0"

  defp line(state) when state in [:done, :kept, :run, :wait, :fail, :stopped], do: "bg-[#1f9d6b]"
  defp line(_state), do: "bg-[#e4e2dc]"

  defp stop(:done), do: "border-[#1f9d6b] bg-[#e9f6ef] text-[#1f7a55]"
  defp stop(:kept), do: "border-[#bfe3cf] bg-[#f3faf6] text-[#5c8f75]"
  defp stop(:run), do: "border-[#6d69e6] bg-[#f2f1fc] text-[#4f4bcc]"
  defp stop(:wait), do: "border-[#e0a23a] bg-[#fdf3dc] text-[#8a5a00]"
  defp stop(:fail), do: "border-[#c8546d] bg-[#fbeef1] text-[#a23a52]"
  defp stop(:stopped), do: "border-[#a8a5a0] bg-[#f2f1ec] text-[#5c5a54]"
  defp stop(:skipped), do: "border-dashed border-[#d6d3cb] bg-[#faf9f6] text-[#b2afa8]"
  defp stop(_todo), do: "border-[#e4e2dc] bg-white text-[#9a978e]"

  defp pill_class(:ok), do: "bg-[#e6f6ee] text-[#1f7a55]"
  defp pill_class(:info), do: "bg-[#eeedfb] text-[#4f4bcc]"
  defp pill_class(:warn), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp pill_class(:bad), do: "bg-[#fbeef1] text-[#a23a52]"
  defp pill_class(_mute), do: "bg-[#f2f1ec] text-[#5c5a54]"

  defp dot_class(:ok), do: "bg-[#1f9d6b]"
  defp dot_class(:info), do: "bg-[#6d69e6]"
  defp dot_class(:warn), do: "bg-[#e0a23a]"
  defp dot_class(:bad), do: "bg-[#c8546d]"
  defp dot_class(_mute), do: "bg-[#a8a5a0]"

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
