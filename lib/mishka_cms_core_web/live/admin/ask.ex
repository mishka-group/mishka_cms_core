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

  ## A question that asks why

  With `reason: [label: "Why", placeholder: "Replaced by a newer workflow", required: true]` in
  `confirm` the window asks for a few words instead of a word to type: a box under the sentence,
  with its label and placeholder. A needed reason left empty keeps the window open with "Please say
  why, in a few words."; otherwise the answer runs the kept event with the words in its params as
  `"reason"` (an empty text when none was given). A question that asks why runs a page event, not a
  function.

  Its Cancel, Escape and a press on the shade ask "Discard your changes?" while words stand in the
  box, over the question:
  Keep editing goes back to it with the words, Discard closes both. With an empty box it closes at
  once, and one with a `cancel_event:` runs that event as it is, since its Cancel is a choice.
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

  With `cancel_event:` in `confirm`, closing the window (its Cancel, Escape, or the backdrop of a
  question with no reason to write) runs that event of the page with the same `params` instead of
  only closing it: a choice of two ways, both of which leave the page.
  """
  @spec ask(Phoenix.LiveView.Socket.t(), keyword(), term(), run(), map()) ::
          Phoenix.LiveView.Socket.t()
  def ask(socket, confirm, subject, run, params \\ %{})
      when is_binary(run) or is_function(run, 1) do
    {cancel_event, confirm} = Keyword.pop(confirm, :cancel_event)
    {reason, confirm} = Keyword.pop(confirm, :reason)

    question =
      confirm
      |> Question.build(subject)
      |> Map.merge(%{event: run, params: params, cancel_event: cancel_event})
      |> with_reason(reason, run)

    assign(socket, :question, question)
  end

  defp with_reason(question, nil, _run), do: question

  defp with_reason(question, reason, run) when is_list(reason) and is_binary(run) do
    Map.put(question, :reason, %{
      label: Keyword.get(reason, :label, gettext("Why")),
      placeholder: Keyword.get(reason, :placeholder),
      required: Keyword.get(reason, :required, false)
    })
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

  attr :under?, :boolean,
    default: false,
    doc: "whether another question is open over this one and hears Escape alone"

  @spec window(map()) :: Phoenix.LiveView.Rendered.t()
  def window(%{question: %{over: %{}}} = assigns) do
    assigns = assign(assigns, :ui, @ui)

    ~H"""
    <.window question={@question.over} id={@id} under? />
    <Question.window question={@question} id={@id <> "-discard"} ui={@ui} />
    """
  end

  def window(%{question: %{reason: %{}}} = assigns) do
    ~H"""
    <div
      id={@id}
      data-role="admin-question"
      data-tone={@question.tone}
      phx-hook="MishkaGervaz.UIAdapters.Tailwind.QuestionFocus"
      data-focus={"#" <> @id <> "-reason"}
      phx-window-keydown={!@under? && "question_cancel"}
      phx-key="escape"
      class="fixed inset-0 z-[60] flex items-center justify-center px-6 py-8 max-[640px]:items-end max-[640px]:p-0"
    >
      <div
        id={@id <> "-backdrop"}
        aria-hidden="true"
        phx-click="question_cancel"
        class="absolute inset-0 bg-[#17161a]/40"
      />
      <form
        id={@id <> "-dialog"}
        role="alertdialog"
        aria-modal="true"
        aria-labelledby={@id <> "-title"}
        phx-submit="question_confirm"
        phx-change="question_typed"
        class="relative w-[460px] max-w-full rounded-[18px] bg-white px-[22px] pt-[22px] pb-[18px] shadow-[0_30px_80px_rgba(23,22,26,0.32)] max-[640px]:w-full max-[640px]:rounded-b-none"
      >
        <.focus_wrap id={@id <> "-focus"}>
          <h2 id={@id <> "-title"} class="text-[17px] font-semibold text-[#17161a]">
            {@question.title}
          </h2>
          <p
            :if={@question.body}
            class="mt-[7px] text-[12.5px] font-medium leading-[1.6] text-[#5c5a54]"
          >
            {@question.body}
          </p>
          <label
            for={@id <> "-reason"}
            class="mt-[14px] mb-[7px] block text-[12px] font-bold text-[#3a382f]"
          >
            {@question.reason.label}
            <span :if={@question.reason.required} class="text-[#b3445c]">*</span>
          </label>
          <textarea
            id={@id <> "-reason"}
            name="reason"
            rows="2"
            maxlength="500"
            placeholder={@question.reason.placeholder}
            aria-invalid={@question.error && "true"}
            aria-describedby={@question.error && @id <> "-error"}
            data-role="admin-question-reason"
            phx-mounted={Phoenix.LiveView.JS.focus()}
            class="box-border w-full resize-none rounded-[11px] border border-[#e2e0d9] px-3 py-2.5 text-[13px] font-medium text-[#17161a] outline-none focus:border-[#8b87ea] focus:shadow-[0_0_0_3px_rgba(109,105,230,0.16)]"
          >{@question.typed}</textarea>
          <p
            :if={@question.error}
            id={@id <> "-error"}
            role="alert"
            class="mt-[6px] text-[12px] font-semibold text-[#a23a52]"
          >
            {@question.error}
          </p>
          <div class="mt-[18px] flex justify-end gap-2 max-[640px]:flex-col-reverse">
            <button
              type="button"
              phx-click="question_cancel"
              class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-[15px] text-[12.5px] font-semibold text-[#3a382f] transition-colors hover:bg-[#f7f6f3] max-[640px]:min-h-[48px]"
            >
              {@question.cancel_label || gettext("Cancel")}
            </button>
            <button
              type="submit"
              data-role="admin-question-confirm"
              phx-disable-with={@question[:loading_label]}
              class={[
                "h-10 rounded-[11px] px-[17px] text-[13px] font-bold text-white max-[640px]:min-h-[48px]",
                tone_class(@question.tone)
              ]}
            >
              {@question.confirm_label}
            </button>
          </div>
        </.focus_wrap>
      </form>
    </div>
    """
  end

  def window(assigns) do
    assigns = assign(assigns, :ui, @ui)

    ~H"""
    <Question.window question={@question} id={@id} ui={@ui} />
    """
  end

  defp tone_class(:warn), do: "bg-[#a5691a] hover:bg-[#8a5a00]"
  defp tone_class(:info), do: "bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] hover:opacity-95"
  defp tone_class(_danger), do: "bg-[#b3445c] hover:bg-[#9c3a50]"

  defp answer("question_cancel", _params, %{assigns: %{question: %{over: under}}} = socket),
    do: {:halt, assign(socket, :question, under)}

  defp answer(
         "question_cancel",
         _params,
         %{assigns: %{question: %{cancel_event: event} = question}} = socket
       )
       when is_binary(event) do
    closed = assign(socket, :question, nil)
    {:halt, run(closed, %{question | event: event})}
  end

  defp answer(
         "question_cancel",
         _params,
         %{assigns: %{question: %{reason: %{}} = asked}} = socket
       ) do
    case String.trim(asked.typed || "") do
      "" ->
        {:halt, assign(socket, :question, nil)}

      _words ->
        body = gettext("What you typed in this window is lost.")
        {:halt, socket |> discard(body, & &1) |> over(asked)}
    end
  end

  defp answer("question_cancel", _params, socket), do: {:halt, assign(socket, :question, nil)}

  defp answer(
         "question_typed",
         params,
         %{assigns: %{question: %{reason: %{}} = question}} = socket
       ) do
    typed = %{question | typed: to_string(params["reason"] || ""), error: nil}
    {:halt, assign(socket, :question, typed)}
  end

  defp answer("question_typed", params, %{assigns: %{question: %{} = question}} = socket) do
    typed = Question.put_typed(question, params["answer"])
    {:halt, assign(socket, :question, typed)}
  end

  defp answer(
         "question_confirm",
         params,
         %{assigns: %{question: %{reason: reason} = question}} = socket
       ) do
    typed = String.trim(to_string(params["reason"] || question.typed || ""))

    case reason.required and typed == "" do
      true ->
        error = gettext("Please say why, in a few words.")
        {:halt, assign(socket, :question, %{question | typed: typed, error: error})}

      false ->
        closed = assign(socket, :question, nil)
        {:halt, run(closed, %{question | params: Map.put(question.params, "reason", typed)})}
    end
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

  defp over(%{assigns: %{question: question}} = socket, asked),
    do: assign(socket, :question, Map.put(question, :over, asked))

  defp run(socket, %{event: run}) when is_function(run, 1), do: run.(socket)

  defp run(socket, %{event: event, params: params}) do
    {:noreply, ran} = socket.view.handle_event(event, params, socket)
    ran
  end
end
