# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.CancelAsks do
  @moduledoc """
  The events of a gervaz form whose Cancel asks "Discard your changes?" while the form holds
  changes, as the close button and Escape of its window do. A resource names it for its form:

      mishka_gervaz do
        form do
          events MishkaCmsCoreWeb.Live.Admin.CancelAsks
        end
      end

  The page asks, not the form, so one question at a time is open and Escape closes that one. It is
  answered by `MishkaCmsCoreWeb.Live.Admin.Windows`, which the page attaches, on a form mounted with
  `notify_dirty`; any other form, and one that holds no changes, cancels at once. Discard starts the
  form over and tells the page `{:form_cancelled, resource}` where Cancel would (a form with an
  `on_cancel` hook; the hook itself is not run). Keep editing leaves what was typed. Every other
  event is gervaz's own, and a form's `events` block takes this module beside its handlers:

      events MishkaCmsCoreWeb.Live.Admin.CancelAsks do
        submit MyExtension.PriceSubmit
      end

  Give the form the `on_cancel` hook (`on_cancel fn state -> state end`) with it: a form without one
  tells the page nothing, and Cancel of an edit opens the same record again.

  A client command of the form's Cancel (`hooks`' `js on_cancel`) runs on the press, before anybody
  is asked: what closes the form belongs to the page's `{:form_cancelled, resource}`.
  """
  use MishkaGervaz.Form.Web.Events

  alias MishkaGervaz.Form.Web.Events

  @asked :mishka_cms_form_cancel

  @typedoc """
  The form that asks: its component id, the resource to tell the page of (`nil` when Cancel tells it
  nothing), and the record and the step it starts over on.
  """
  @type form :: %{
          id: String.t(),
          tells: module() | nil,
          record_id: String.t() | nil,
          step: atom() | nil
        }

  @doc false
  @spec asked() :: atom()
  def asked, do: @asked

  @impl true
  def handle(
        "cancel",
        _params,
        %{assigns: %{notify_dirty: true, form_state: %{dirty?: true} = state}} = socket
      ) do
    send(self(), {@asked, form(state, Events.has_hook?(state, :on_cancel), socket.assigns)})
    {:noreply, socket}
  end

  def handle(event, params, socket), do: super(event, params, socket)

  defp form(%{static: static}, true, _assigns),
    do: %{id: static.id, tells: static.resource, record_id: nil, step: nil}

  defp form(%{static: static} = state, false, assigns),
    do: %{id: static.id, tells: nil, record_id: assigns.record_id, step: state.current_step}
end
