# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Panel do
  @moduledoc """
  A block of an admin page that reads its own data after the page connects, so one slow or
  failing read never holds the page or the other blocks: `MishkaGervaz.Messages.assign_async/4`
  (LiveView's, run in the page's locale) and `<.async_result>`, with the admin's skeleton and
  error block.

      def mount(_params, _session, socket) do
        {:ok, Panel.read(socket, :runs, fn -> MyExtension.recent_runs(user) end)}
      end

      <Panel.panel :let={runs} async={@runs} key={:runs}>
        <.run_row :for={run <- runs} run={run} />
      </Panel.panel>

  The read answers `{:ok, value}` or `{:error, reason}`. While it reads, the block shows a
  skeleton, drawn only after 0.2 s so a quick read never flickers. When it fails, the block says so
  in a sentence with "Try again", which reads again in place (the reason goes to the log, never to
  the page); a crash of the read is a failure too. `read/3` attaches the one hook that answers
  "Try again" (the event `panel_retry`), so the page writes no handler.

  ## Telemetry

    * `[:mishka_cms, :panel, :retried]` when "Try again" reads a block again, with the measurement
      `:count` (`1`) and the metadata `:page` (the LiveView module) and `:key`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4, put_private: 3]

  require Logger

  @reads :mishka_cms_panel_reads
  @retried [:mishka_cms, :panel, :retried]

  @typedoc "What a block reads: `{:ok, value}` or `{:error, reason}`."
  @type read :: (-> {:ok, term()} | {:error, term()})

  @doc "The telemetry event of a block read again, see the moduledoc."
  @spec retried_event() :: [atom()]
  def retried_event, do: @retried

  @doc "Reads the block `key` with `read`, after the page connects (see the moduledoc)."
  @spec read(Phoenix.LiveView.Socket.t(), atom(), read()) :: Phoenix.LiveView.Socket.t()
  def read(socket, key, read) when is_atom(key) and is_function(read, 0) do
    reads = Map.get(socket.private, @reads)

    socket
    |> retry_hook(reads)
    |> put_private(@reads, Map.put(reads || %{}, Atom.to_string(key), {key, read}))
    |> start(key, read, false)
  end

  defp retry_hook(socket, nil), do: attach_hook(socket, @reads, :handle_event, &retry/3)
  defp retry_hook(socket, _reads), do: socket

  defp start(socket, key, read, reset?) do
    MishkaGervaz.Messages.assign_async(socket, key, fn -> answer(key, read.()) end, reset: reset?)
  end

  defp answer(key, {:ok, value}), do: {:ok, %{key => value}}

  defp answer(key, {:error, reason}) do
    Logger.warning("an admin panel could not read #{key}: #{inspect(reason)}")
    {:error, reason}
  end

  defp retry("panel_retry", %{"key" => name}, socket) do
    case socket.private[@reads] do
      %{^name => {key, read}} ->
        :telemetry.execute(@retried, %{count: 1}, %{page: socket.view, key: key})
        {:halt, start(socket, key, read, true)}

      _unknown ->
        {:halt, socket}
    end
  end

  defp retry(_event, _params, socket), do: {:cont, socket}

  @doc """
  The block of `async` (the page's assign `key`): a skeleton while it reads, its error block when
  it failed, and the inner block given the value once it is read.
  """
  attr(:async, :any, required: true, doc: "the `Phoenix.LiveView.AsyncResult` of the block")
  attr(:key, :atom, required: true)
  attr(:rows, :integer, default: 3)
  attr(:error, :string, default: nil, doc: "the sentence of a failed read")
  attr(:class, :any, default: nil)
  slot(:inner_block, required: true)

  @spec panel(map()) :: Phoenix.LiveView.Rendered.t()
  def panel(assigns) do
    ~H"""
    <div class={@class} data-testid={"panel-#{@key}"}>
      <.async_result :let={value} assign={@async}>
        <:loading>
          <div
            class="flex flex-col gap-2 py-2 opacity-100 transition-opacity delay-200 duration-150 starting:opacity-0"
            aria-busy="true"
            aria-label={gettext("Loading")}
            data-testid={"panel-#{@key}-loading"}
          >
            <div :for={_ <- 1..@rows} class="h-[38px] animate-pulse rounded-[10px] bg-[#f2f1ec]">
            </div>
          </div>
        </:loading>
        <:failed :let={_reason}>
          <div
            role="alert"
            class="flex flex-col items-center gap-3 px-6 py-8 text-center"
            data-testid={"panel-#{@key}-error"}
          >
            <p class="m-0 text-[13px] font-semibold text-[#a23a52]">
              {@error || gettext("This part could not be read.")}
            </p>
            <button
              type="button"
              phx-click="panel_retry"
              phx-value-key={@key}
              data-testid={"panel-#{@key}-retry"}
              class="h-9 rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-bold text-[#3a382f] hover:bg-[#f7f6f3]"
            >
              {gettext("Try again")}
            </button>
          </div>
        </:failed>
        {render_slot(@inner_block, value)}
      </.async_result>
    </div>
    """
  end
end
