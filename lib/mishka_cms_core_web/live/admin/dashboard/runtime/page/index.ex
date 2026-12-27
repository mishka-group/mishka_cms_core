# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Page.Index do
  @moduledoc """
  The admin's page list, and the modal that makes a new one.

  ## Two ways to create, both on the "+ Add" button

  The button that opens the create modal carries a caret, and the caret holds the two ways of ending
  up in the visual editor with a new page:

    * **Fill in the details, then open the editor** — pressing it records the intent in
      `open_builder?` and opens the ordinary modal, less its Active switch: the record is saved
      inactive, as one the editor makes itself is, because Publish there is what puts it live
      (`PreviewHelpers.open_new/2`). The guarded `{:form_saved, :create, result}` clause below turns
      the save into a redirect. The question is asked where the reader is choosing how to make one,
      not at the bottom of a modal they have already committed to.
    * **Create empty & open editor** — the button's main half, a plain link to the editor's address
      for a new page. It LEAVES without opening the modal at all, so none of this form's validations
      fire on a form the reader has just said they do not want to fill in; the editor asks for the
      two or three things a record cannot exist without and makes it there.

  Both ask `runtime:document:editor_url` for that address (`Section.editor_url/2`). With no editor
  installed it answers `nil`: the main half opens the full form and the first way is not offered.

  ## One modal for everything

  Creating, viewing and editing all happen in the inspector modal's Configuration tab
  (`MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.PreviewHelpers`). There is no separate
  `page-form-modal`: two mounts of one form component on a page collide on their DOM id, and the form
  is what an author edits after reading the very tabs beside it.

  ## Add translation

  A row's "Add translation" asks two things — which of the site's languages, and at what path — and
  then creates the page through its own create action, as the reader: see
  `MishkaCmsCore.Runtime.PageEditions.translate/4`. The path follows the language until the reader
  types one of their own. The new edition opens on the inspector's Configuration tab, inactive.

  ## Head code

  The header's "Head code" button opens `MishkaCmsCoreWeb.Live.Admin.Components.HeadCodeModal`: the
  site's own head code entries, the one being edited, and what extensions add. It is drawn only
  while open, and its button is a writer's (`MishkaCmsCore.Runtime.HeadCodes.writes?/1`). A page's
  Configuration tab lists the entries that reach it, and each opens here.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.RuntimeStatusLive
  alias MishkaCmsCore.Runtime.{HeadCode, HeadCodes, Languages, Page, PageEditions}
  alias MishkaCmsCore.Runtime.Authoring.Section
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, Windows}
  alias MishkaCmsCoreWeb.Live.Admin.Components.HeadCodeModal
  alias MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.PreviewHelpers
  alias MishkaGervaz.Table.Web.UrlSync

  @translation_modal "page-translation-modal"

  @impl true
  def mount(_params, session, socket) do
    socket = assign_new(socket, :current_user, fn -> nil end)
    socket = PreviewHelpers.assign_access(socket, MishkaCmsCore.Runtime.Page)

    if connected?(socket),
      do: PreviewHelpers.subscribe_drafts(socket.assigns.current_user, MishkaCmsCore.Runtime.Page)

    socket =
      RuntimeStatusLive.setup(socket,
        resource: MishkaCmsCore.Runtime.Page,
        table_id: "pages-table",
        master_load: [:site, :layout],
        tenant_load: [:site, :tenant_layout]
      )

    socket = PreviewHelpers.setup(socket)

    socket =
      MishkaCmsCoreWeb.Live.Admin.Components.ActivityFeed.setup(socket,
        resources: [MishkaCmsCore.Runtime.Page, HeadCode],
        feed_id: "pages-activity"
      )

    # The pages table and the head code modal's table place their own rows (`realtime`); the page
    # hears them too, for the open row's status.
    socket = MishkaGervaz.Table.Realtime.attach(socket, halt: false)

    new_socket =
      socket
      |> assign(:page_title, gettext("Listing Pages"))
      |> assign(:url_state, nil)
      |> assign(:translation, nil)
      |> assign(:translation_modal, @translation_modal)
      |> assign(:head_code, nil)
      |> assign(:head_code_site_id, head_code_site(socket.assigns.current_user, session))
      |> assign(:head_code_writer?, HeadCodes.writes?(socket.assigns.current_user))
      |> Windows.attach(closed: &window_closed/2)
      |> Leave.attach()

    {:ok,
     new_socket
     |> assign(:open_builder?, false)
     |> assign(:editor_url, Section.editor_url("page"))}
  end

  @impl true
  def handle_params(params, uri, socket) do
    url_state = UrlSync.decode(params, uri, MishkaCmsCore.Runtime.Page)
    {:noreply, assign(socket, :url_state, url_state)}
  end

  @impl true
  def handle_info({:form_saved, action, %HeadCode{}}, socket) do
    message =
      case action do
        :create -> gettext("Head code entry created")
        _update -> gettext("Head code entry updated")
      end

    {:noreply, socket |> head_code_form(nil) |> put_flash(:success, message)}
  end

  def handle_info({:form_cancelled, HeadCode}, socket),
    do: {:noreply, socket |> head_code_rows(HeadCodeModal.collapse_row()) |> head_code_form(nil)}

  # The table has unfolded the row by now, and the row open before took its form away. Over an entry
  # still being typed above the table, the row folds again until the reader has answered.
  def handle_info({:head_code_expand, id}, socket) do
    typed? = Windows.dirty?(socket.assigns, HeadCodeModal.form_id())

    case {socket.assigns.head_code_writer?, typed?} do
      {true, true} ->
        unfold = fn discarded ->
          discarded |> head_code_form(nil) |> head_code_rows(HeadCodeModal.expand_row(id))
        end

        {:noreply,
         socket
         |> head_code_rows(HeadCodeModal.collapse_row())
         |> Windows.before_loss(entry_lost(), unfold)}

      {true, false} ->
        send(self(), {:form_dirty, HeadCodeModal.row_form_id(), false})

        send_update(MishkaGervaz.Table.Web.Live,
          id: HeadCodeModal.table_id(),
          expanded_html: HeadCodeModal.entry_form(id, socket.assigns.current_user)
        )

        {:noreply, head_code_form(socket, nil)}

      {false, _typed} ->
        send_update(MishkaGervaz.Table.Web.Live,
          id: HeadCodeModal.table_id(),
          expanded_error: :forbidden
        )

        {:noreply, put_flash(socket, :error, gettext("Only a master writes head code."))}
    end
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: "head_code" <> _}, socket),
    do: {:noreply, socket}

  # THE EDITOR IS ASKED AGAIN, NOT REMEMBERED from mount: it answers with the new record's own
  # address, and an editor gone since the menu was drawn leaves the plain create behind.
  # A redirect rather than a live navigation, for the reason the menu's main half is a plain link.
  def handle_info({:form_saved, :create, result}, %{assigns: %{open_builder?: true}} = socket) do
    socket = assign(socket, :open_builder?, false)

    case Section.editor_url("page", result.id) do
      nil -> {:noreply, created(socket)}
      url -> {:noreply, redirect(socket, to: url)}
    end
  end

  def handle_info({:form_saved, :create, _result}, socket), do: {:noreply, created(socket)}

  @impl true
  def handle_info({:form_saved, :update, _result}, socket) do
    {:noreply,
     socket
     |> PreviewHelpers.dismiss()
     |> put_flash(:success, gettext("Page updated successfully"))}
  end

  @impl true
  # AND FORGOTTEN IF THE FORM IS ABANDONED, or the next ordinary Create would carry someone else's
  # answer into the editor.
  def handle_info({:form_cancelled, _resource}, socket) do
    {:noreply, socket |> assign(:open_builder?, false) |> PreviewHelpers.dismiss()}
  end

  @impl true
  def handle_info({:row_action, "show_preview_modal", %{"id" => id}}, socket),
    do: {:noreply, PreviewHelpers.open(socket, id)}

  @impl true
  def handle_info({:row_action, "edit_preview_modal", %{"id" => id}}, socket),
    do: {:noreply, PreviewHelpers.open_configuration(socket, id)}

  @impl true
  def handle_info({:row_action, "add_translation", %{"id" => id}}, socket) do
    case readable_page(id, socket.assigns.current_user) do
      {:ok, page} ->
        {:noreply,
         socket
         |> assign(:translation, translation(page, PageEditions.language_suggestions(page)))
         |> Windows.open(@translation_modal, :drawn)}

      _gone ->
        {:noreply, put_flash(socket, :error, gettext("That page is no longer there."))}
    end
  end

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "page_draft" <> _,
          payload: %Ash.Notifier.Notification{data: data}
        },
        socket
      ) do
    user = socket.assigns.current_user

    {:noreply, PreviewHelpers.sync_draft(socket, data, user)}
  end

  @impl true
  def handle_info({:put_flash, kind, message}, socket) do
    {:noreply, put_flash(socket, kind, message)}
  end

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "page" <> _,
          payload: %Ash.Notifier.Notification{} = notification
        },
        socket
      ) do
    {:noreply, RuntimeStatusLive.refresh_if_match(socket, notification)}
  end

  @impl true
  def handle_info({:expand_row, id}, socket) do
    {:noreply, RuntimeStatusLive.expand(socket, id)}
  end

  @impl true
  def handle_async(name, result, socket),
    do: {:noreply, PreviewHelpers.async_result(socket, name, result)}

  ## Preview modal

  @impl true
  # THE INTENT IS RECORDED BEFORE THE FORM IS FILLED, because that is where the reader chooses it:
  # the caret beside "+ Add" asks how they want to make one, and this remembers the answer until the
  # save arrives. It used to ride the form as a hidden param on a second submit button, which put the
  # question at the bottom of a modal the reader had already committed to.
  def handle_event("create_and_open", _params, socket) do
    {:noreply,
     socket |> assign(:open_builder?, true) |> PreviewHelpers.open_new(for_editor: true)}
  end

  @impl true
  def handle_event("preview_add", _params, socket),
    do: {:noreply, socket |> assign(:open_builder?, false) |> PreviewHelpers.open_new()}

  # A language chip on a row opens that edition, the way the eye opens the row's own.
  @impl true
  def handle_event("show_edition", %{"id" => id}, socket),
    do: {:noreply, PreviewHelpers.open(socket, id)}

  @impl true
  def handle_event("translation_change", %{"translation" => params}, socket) do
    case socket.assigns.translation do
      nil -> {:noreply, socket}
      translation -> {:noreply, typed(socket, follow(translation, params))}
    end
  end

  @impl true
  def handle_event("translation_create", %{"translation" => params}, socket) do
    case socket.assigns.translation do
      nil -> {:noreply, socket}
      translation -> {:noreply, create_translation(socket, translation, params)}
    end
  end

  @impl true
  def handle_event("preview_force_compile", _params, socket),
    do: {:noreply, PreviewHelpers.force_compile(socket)}

  def handle_event("preview_set_tab", %{"tab" => tab}, socket),
    do: {:noreply, PreviewHelpers.set_tab(socket, tab)}

  @impl true
  def handle_event("preview_set_device", %{"device" => device}, socket),
    do: {:noreply, PreviewHelpers.set_device(socket, device)}

  @impl true
  def handle_event("preview_set_source", %{"source" => source}, socket),
    do: {:noreply, PreviewHelpers.set_preview_source(socket, source)}

  @impl true
  def handle_event("preview_set_state", %{"state" => state}, socket),
    do: {:noreply, PreviewHelpers.set_preview_state(socket, state)}

  @impl true
  def handle_event("close_preview_modal", _params, socket),
    do: {:noreply, PreviewHelpers.close(socket)}

  @impl true
  def handle_event("preview_versions_page", %{"page" => page}, socket),
    do: {:noreply, PreviewHelpers.versions_paginate(socket, page)}

  @impl true
  def handle_event("preview_version_toggle", %{"id" => id}, socket),
    do: {:noreply, PreviewHelpers.toggle_version(socket, id)}

  @impl true
  def handle_event("preview_version_restore", %{"id" => id}, socket),
    do: {:noreply, PreviewHelpers.restore_version(socket, id)}

  @impl true
  def handle_event("preview_edit_code", _params, socket),
    do: {:noreply, PreviewHelpers.edit_code(socket)}

  @impl true
  def handle_event("preview_cancel_edit", _params, socket),
    do: {:noreply, PreviewHelpers.cancel_edit(socket)}

  @impl true
  def handle_event("preview_code_change", %{"source" => source} = params, socket),
    do: {:noreply, PreviewHelpers.type_code(socket, source, params["label"])}

  @impl true
  def handle_event("preview_code_submit", %{"op" => "save", "source" => source} = params, socket),
    do: {:noreply, PreviewHelpers.save_draft(socket, source, Map.get(params, "label"))}

  @impl true
  def handle_event("preview_code_submit", %{"source" => source}, socket),
    do: {:noreply, PreviewHelpers.rerender(socket, source)}

  @impl true
  def handle_event("preview_select_draft", %{"id" => id}, socket),
    do: {:noreply, PreviewHelpers.select_draft(socket, id)}

  @impl true
  def handle_event("preview_new_draft", _params, socket),
    do: {:noreply, PreviewHelpers.new_draft(socket)}

  @impl true
  def handle_event("preview_drafts_page", %{"page" => page}, socket),
    do: {:noreply, PreviewHelpers.drafts_paginate(socket, page)}

  @impl true
  def handle_event("preview_publish_draft", _params, socket),
    do: {:noreply, PreviewHelpers.publish_draft(socket)}

  @impl true
  def handle_event("preview_discard_draft", params, socket),
    do: {:noreply, PreviewHelpers.discard_draft(socket, params["id"])}

  ## Head code

  @impl true
  def handle_event("head_code_open", _params, socket), do: {:noreply, open_head_code(socket)}

  def handle_event("head_code_add", _params, socket),
    do: {:noreply, Windows.before_loss(socket, entry_lost(), &new_head_code/1)}

  # A page's Configuration tab names the entries that reach it; each opens here, on its form.
  def handle_event("head_code_edit", %{"id" => id}, socket) do
    {:noreply,
     socket
     |> PreviewHelpers.close()
     |> open_head_code()
     |> head_code_form(id)}
  end

  ## Add translation

  # READ AS THE READER, so the row id in the event cannot name a page they could not have opened.
  defp readable_page(id, %{site_id: nil} = user),
    do: Ash.get(Page, id, action: :master_get, actor: user)

  defp readable_page(id, %{site_id: site_id} = user),
    do: Ash.get(Page, id, tenant: site_id, actor: user)

  defp translation(page, languages) do
    language = List.first(languages)
    form = translation_form(page, language)

    %{
      page: page,
      languages: languages,
      error: nil,
      unreachable: unreachable_language(%{page: page}, language),
      form: form,
      opened_with: form.params
    }
  end

  # This form is no gervaz form, so the page says itself whether it holds changes.
  defp typed(socket, %{form: form, opened_with: opened_with} = translation) do
    send(self(), {:form_dirty, @translation_modal, form.params != opened_with})
    assign(socket, :translation, translation)
  end

  # A `lang` CAPTURE ANSWERS ONLY THE SITE'S LANGUAGES — `WebRunTimeMetaDataState` passes the pattern
  # over otherwise — so a translation of `/:lang/…` into a language the site does not list is a page
  # nothing can reach. A literal path has no such rule, which is why this is a sentence beside the
  # path and not a refusal.
  defp unreachable_language(%{page: page}, language) do
    String.contains?(page.path, ":" <> Languages.capture()) and
      language not in Languages.site(page.site_id)
  end

  defp translation_form(page, language, path \\ nil) do
    to_form(
      %{
        "language" => language,
        "path" => path || (language && PageEditions.translation_path(page, language))
      },
      as: :translation
    )
  end

  # THE PATH FOLLOWS THE LANGUAGE while it is still the one this form suggested; a path the reader
  # typed stays theirs.
  defp follow(%{page: page, form: form} = translation, %{"language" => language} = params) do
    path =
      case params["path"] == PageEditions.translation_path(page, form.params["language"]) do
        true -> nil
        false -> params["path"]
      end

    %{
      translation
      | form: translation_form(page, language, path),
        error: nil,
        unreachable: unreachable_language(translation, language)
    }
  end

  defp follow(translation, _params), do: translation

  defp create_translation(socket, translation, %{"language" => language, "path" => path})
       when is_binary(path) do
    case PageEditions.translate(
           translation.page,
           language,
           String.trim(path),
           socket.assigns.current_user
         ) do
      {:ok, created} ->
        socket
        |> Windows.close(@translation_modal)
        |> put_flash(
          :success,
          gettext("Translation created as inactive — translate it, then activate it to go live.")
        )
        |> PreviewHelpers.open_configuration(created.id)

      {:error, %Ash.Error.Invalid{errors: errors}} ->
        refuse_translation(socket, translation, Enum.map_join(errors, ", ", &reason/1))

      {:error, _refused} ->
        refuse_translation(
          socket,
          translation,
          gettext("The translation could not be created.")
        )
    end
  end

  defp create_translation(socket, translation, _params),
    do: refuse_translation(socket, translation, gettext("Choose a language and a path."))

  # The error's own sentence, without the breadcrumbs `Exception.message/1` puts in front of it.
  defp reason(%{message: message} = error) when is_binary(message),
    do: MishkaGervaz.Errors.translate_error(message, Map.get(error, :vars))

  defp reason(error), do: MishkaGervaz.Errors.translate_error(Exception.message(error), [])

  defp refuse_translation(socket, translation, message),
    do: assign(socket, :translation, %{translation | error: message})

  defp window_closed(socket, @translation_modal), do: assign(socket, :translation, nil)
  defp window_closed(socket, _head_code), do: assign(socket, :head_code, nil)

  defp open_head_code(socket) do
    case socket.assigns.head_code do
      nil ->
        socket
        |> assign(:head_code, %{
          form: nil,
          extensions: HeadCodes.from_extensions(socket.assigns.head_code_site_id)
        })
        |> Windows.open(HeadCodeModal.modal_id(), :drawn)

      _open ->
        socket
    end
  end

  defp new_head_code(socket) do
    if socket.assigns.head_code && socket.assigns.head_code.form,
      do:
        send_update(MishkaGervaz.Form.Web.Live,
          id: HeadCodeModal.form_id(),
          record_id: nil,
          reset: true
        )

    socket |> head_code_rows(HeadCodeModal.collapse_row()) |> head_code_form(:new)
  end

  defp entry_lost, do: gettext("What you typed for this entry is lost.")

  defp head_code_rows(socket, js) do
    push_event(socket, "gervaz:exec-js", %{
      target: HeadCodeModal.table_id(),
      js: Jason.encode!(js.ops)
    })
  end

  defp head_code_form(%{assigns: %{head_code: %{} = head_code}} = socket, form) do
    case form != nil and not socket.assigns.head_code_writer? do
      true -> put_flash(socket, :error, gettext("Only a master writes head code."))
      false -> assign(socket, :head_code, %{head_code | form: form})
    end
  end

  defp head_code_form(socket, _form), do: socket

  # The site whose extensions the modal lists: a site user's own, else the site the admin is served
  # on.
  defp head_code_site(%{site_id: site_id}, _session) when is_binary(site_id), do: site_id
  defp head_code_site(_user, %{"current_site" => %{id: site_id}}), do: site_id
  defp head_code_site(_user, _session), do: nil

  defp created(socket),
    do:
      socket
      |> PreviewHelpers.dismiss()
      |> put_flash(:success, gettext("Page created successfully"))
end
