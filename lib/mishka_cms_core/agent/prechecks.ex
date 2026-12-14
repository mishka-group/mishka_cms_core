# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.Prechecks do
  @moduledoc """
  The `"agent:prechecks"` event: whether an action certainly refuses an agent's call of it, asked
  before a person is asked to approve the call. A reader of the agent actions, such as the CMS
  hub's door, calls `check/1` before it opens an Ask first card, so a call the action would refuse
  anyway is refused at once, with the action's own sentence, and nobody is asked about it.

  A plugin is handed `%{resource:, action:, input:, site_id:, actor:, refused: nil}`, `input` the
  call's input as it came (text or atom keys), and sets `refused` to one sentence when it is
  certain the action refuses this input for an agent. It never runs the action and writes
  nothing, and reads only what is cheap. Whatever it is not sure of it leaves alone: the action
  still decides every call it lets through.

      defmodule MyExtension.Agent.Prechecks do
        use MishkaInstaller.Event.Hook, event: "agent:prechecks", initial: %{priority: 50}

        @impl true
        def call(%{resource: MyExtension.Order, action: :refund, input: input, refused: nil} = data),
          do: {:reply, %{data | refused: refused(input)}}

        def call(data), do: {:reply, data}
      end

  The core's own answers are `MishkaCmsCore.Agent.CorePrechecks`.
  """

  alias MishkaInstaller.Event.Hook

  @event "agent:prechecks"

  @doc "The event's name."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  Asks the plugins about one call (see the moduledoc): `:ok`, or `{:refused, sentence}` when one
  of them is certain the action refuses it. `call` names `resource` and `action`, and may hold
  `input`, `site_id` and `actor`.
  """
  @spec check(map()) :: :ok | {:refused, String.t()}
  def check(%{resource: resource, action: action} = call) when is_atom(resource) do
    asked = %{
      resource: resource,
      action: action,
      input: Map.get(call, :input) || %{},
      site_id: Map.get(call, :site_id),
      actor: Map.get(call, :actor),
      refused: nil
    }

    case Hook.call(@event, asked) do
      %{refused: sentence} when is_binary(sentence) -> {:refused, sentence}
      _passed -> :ok
    end
  end
end
