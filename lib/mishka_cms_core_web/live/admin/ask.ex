# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Ask do
  @moduledoc """
  The question a button of an admin LiveView asks before it acts, in gervaz's question window
  (`MishkaGervaz.Question`): a title, a sentence, a tone, its own button labels and, with `answer`,
  a word the admin types before the button answers.

  A gervaz table's row action and a form's button ask the same window through their own
  `confirm: [...]`; this is the way for a page's own button. The page calls `attach/1` once in
  `mount/3`, opens a question with `ask/5` from its event, and draws `window/1` last in its markup:

      def handle_event("pay_out", _params, socket) do
        confirm = [title: gettext("Pay out now?"), tone: :warn, confirm_label: gettext("Pay out")]
        {:noreply, Ask.ask(socket, confirm, nil, "do_pay_out")}
      end

      def handle_event("do_pay_out", _params, socket), do: ...

      <Ask.window question={@question} />

  The window's typing, Cancel and button are answered by one hook (`question_typed`,
  `question_cancel`, `question_confirm`) and never reach the page. A confirm whose answer matches
  runs what the question kept: an event of the page, with the values it kept, through the page's
  own `handle_event/3`, or a function of the socket. Only a press of the window's button runs it,
  so the question cannot be skipped by sending the kept event's name: the page answers that name
  as any other event, and the server keeps what the question runs.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaGervaz.Question

  @ui MishkaCmsCoreWeb.UIAdapters.Admin
  @events ~w(question_typed question_cancel question_confirm)

  @typedoc "What a question runs when it is answered: an event of the page, or a function."
  @type run :: String.t() | (Phoenix.LiveView.Socket.t() -> Phoenix.LiveView.Socket.t())

  @doc "Puts the hook that answers the window's events on the page, with no question open."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket) do
    socket
    |> assign(:question, nil)
    |> attach_hook(:mishka_cms_ask, :handle_event, &answer/3)
  end

  @doc """
  Opens the question `confirm` (the keys of `MishkaGervaz.Question`: `title`, `body`, `tone`,
  `answer`, `answer_label`, `confirm_label`, `loading_label`, `cancel_label`) about `subject`
  (what its functions are given), keeping `run` and its `params` for when it is answered.

  With `cancel_event:` in `confirm`, closing the window (its Cancel, the backdrop or Escape) runs
  that event of the page with the same `params` instead of only closing it: a choice of two ways,
  both of which leave the page.
  """
  @spec ask(Phoenix.LiveView.Socket.t(), keyword(), term(), run(), map()) ::
          Phoenix.LiveView.Socket.t()
  def ask(socket, confirm, subject, run, params \\ %{})
      when is_binary(run) or is_function(run, 1) do
    {cancel_event, confirm} = Keyword.pop(confirm, :cancel_event)

    question =
      confirm
      |> Question.build(subject)
      |> Map.merge(%{event: run, params: params, cancel_event: cancel_event})

    assign(socket, :question, question)
  end

  @doc """
  Opens "Discard your changes?" over something of the page that holds changes: `body` says what is
  lost, Discard runs `run` (the page's `"discard"` event by default) and Keep editing closes the
  question.
  """
  @spec discard(Phoenix.LiveView.Socket.t(), String.t(), run(), map()) ::
          Phoenix.LiveView.Socket.t()
  def discard(socket, body, run \\ "discard", params \\ %{}) do
    confirm = [
      title: gettext("Discard your changes?"),
      body: body,
      tone: :danger,
      confirm_label: gettext("Discard"),
      cancel_label: gettext("Keep editing")
    ]

    ask(socket, confirm, nil, run, params)
  end

  @doc "The window of the open question, or nothing while none is open. Draw it last in the page."
  attr :question, :map, default: nil
  attr :id, :string, default: "admin-question"

  @spec window(map()) :: Phoenix.LiveView.Rendered.t()
  def window(assigns) do
    assigns = assign(assigns, :ui, @ui)

    ~H"""
    <Question.window question={@question} id={@id} ui={@ui} />
    """
  end

  defp answer(
         "question_cancel",
         _params,
         %{assigns: %{question: %{cancel_event: event} = question}} = socket
       )
       when is_binary(event) do
    closed = assign(socket, :question, nil)
    {:halt, run(closed, %{question | event: event})}
  end

  defp answer("question_cancel", _params, socket), do: {:halt, assign(socket, :question, nil)}

  defp answer("question_typed", params, %{assigns: %{question: %{} = question}} = socket) do
    typed = Question.put_typed(question, params["answer"])
    {:halt, assign(socket, :question, typed)}
  end

  defp answer("question_confirm", _params, %{assigns: %{question: %{} = question}} = socket) do
    case Question.answered?(question) do
      true ->
        closed = assign(socket, :question, nil)
        {:halt, run(closed, question)}

      false ->
        {:halt, assign(socket, :question, Question.refuse(question))}
    end
  end

  defp answer(event, _params, socket) when event in @events, do: {:halt, socket}
  defp answer(_event, _params, socket), do: {:cont, socket}

  defp run(socket, %{event: run}) when is_function(run, 1), do: run.(socket)

  defp run(socket, %{event: event, params: params}) do
    {:noreply, ran} = socket.view.handle_event(event, params, socket)
    ran
  end
end
