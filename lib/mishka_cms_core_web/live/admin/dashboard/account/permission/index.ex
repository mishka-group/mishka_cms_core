# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Dashboard.Account.Permission.Index do
  @moduledoc false
  use MishkaCmsCore.ExtensionLiveView
  alias MishkaGervaz.Table.Web.UrlSync
  alias MishkaCmsCore.Accounts.Permission
  alias MishkaCmsCoreWeb.Live.Admin.Components.PermissionDetailsModal
  alias MishkaCmsCoreWeb.Live.Admin.{Leave, Windows}

  defp default_permission_modal,
    do: %{
      record: nil,
      edit_mode?: false,
      loading?: false,
      form_record_id: nil
    }

  defp show_permission_modal(socket),
    do: Windows.open(socket, PermissionDetailsModal.modal_id(), :modal)

  defp close_permission_modal(socket),
    do: Windows.close(socket, PermissionDetailsModal.modal_id())

  defp permission_modal_closed(socket, _id),
    do: assign(socket, :permission_modal, default_permission_modal())

  @impl true
  def mount(_params, _session, socket) do
    socket = assign_new(socket, :current_user, fn -> nil end)

    new_socket =
      socket
      |> assign(:page_title, gettext("Listing Permissions"))
      |> assign(:permission_modal, default_permission_modal())
      |> assign(:url_state, nil)
      |> Windows.attach(closed: &permission_modal_closed/2)
      |> Leave.attach()
      |> MishkaGervaz.Table.Realtime.attach()

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    url_state = UrlSync.decode(params, uri, Permission)
    {:noreply, assign(socket, :url_state, url_state)}
  end

  @impl true
  def handle_info({:put_flash, kind, message}, socket) do
    {:noreply, put_flash(socket, kind, message)}
  end

  @impl true
  def handle_info({:row_action, "show_permission_modal", %{"id" => id}}, socket),
    do: {:noreply, open_permission_modal(socket, id, false)}

  @impl true
  def handle_info({:row_action, "edit_permission_modal", %{"id" => id}}, socket),
    do: {:noreply, open_permission_modal(socket, id, true)}

  @impl true
  def handle_info({:form_saved, _mode, _result}, socket) do
    {:noreply,
     socket
     |> close_permission_modal()
     |> put_flash(:success, gettext("Permission saved successfully"))}
  end

  # Cancel closes the modal, as on every other page — opened from a row's Edit or from the details.
  # Going back to the details would show them over a form Gervaz has already emptied.
  @impl true
  def handle_info({:form_cancelled, _resource}, socket),
    do: {:noreply, close_permission_modal(socket)}

  @impl true
  def handle_info(_msg, socket), do: {:noreply, socket}

  @impl true
  def handle_async({:load_permission_modal, _id}, {:ok, %{permission: permission}}, socket) do
    modal = %{socket.assigns.permission_modal | record: permission, loading?: false}
    {:noreply, assign(socket, :permission_modal, modal)}
  end

  def handle_async({:load_permission_modal, _id}, {:exit, _reason}, socket) do
    {:noreply,
     assign(socket, :permission_modal, %{socket.assigns.permission_modal | loading?: false})}
  end

  @impl true
  def handle_event("permission_modal_toggle_edit", _params, socket),
    do:
      {:noreply,
       assign(socket, :permission_modal, %{socket.assigns.permission_modal | edit_mode?: true})}

  # + Add Permission → open the modal straight into an empty create form.
  def handle_event("permission_modal_add", _params, socket) do
    send_update(MishkaGervaz.Form.Web.Live,
      id: MishkaGervaz.Resource.Info.Form.component_id(Permission),
      record_id: nil,
      reset: true
    )

    {:noreply,
     socket
     |> assign(:permission_modal, %{default_permission_modal() | edit_mode?: true})
     |> show_permission_modal()}
  end

  def handle_event("noop", _params, socket), do: {:noreply, socket}

  defp open_permission_modal(socket, id, edit?) do
    current_user = socket.assigns.current_user

    socket
    |> assign(:permission_modal, %{
      default_permission_modal()
      | edit_mode?: edit?,
        loading?: true,
        form_record_id: id
    })
    |> show_permission_modal()
    |> MishkaGervaz.Messages.start_async({:load_permission_modal, id}, fn ->
      %{permission: get_permission(id, current_user)}
    end)
  end

  # Master users (`site_id` nil) read through `:master_get`, tenant users through `:tenant_get`
  # under their own site. No other shape reads anything: the load exits and `handle_async` clears
  # the spinner.
  defp get_permission(id, %{site_id: site_id} = actor) when is_binary(site_id),
    do: Ash.get!(Permission, id, action: :tenant_get, actor: actor, tenant: site_id)

  defp get_permission(id, %{site_id: nil} = actor),
    do: Ash.get!(Permission, id, action: :master_get, actor: actor)
end
