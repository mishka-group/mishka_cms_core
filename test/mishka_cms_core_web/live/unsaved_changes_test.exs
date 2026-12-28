# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.UnsavedChangesTest do
  @moduledoc """
  The media library and the redirects ask "Discard your changes?" before a file that is chosen and
  not uploaded, or what is typed in a form, is lost: by a window's close button and Escape
  (`MishkaCmsCoreWeb.Live.Admin.Windows`), and by a link or the browser's Back off the page
  (`MishkaCmsCoreWeb.Live.Admin.Leave`).

  A file is only chosen here, never stored; the case is not async, as the site it is drawn for is
  the application's.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Test.Files

  @moduletag :capture_log

  @medias "/admin/dashboard/runtime/medias"
  @redirects "/admin/dashboard/runtime/redirects"
  @await 5_000
  @guard "#admin-leave-guard"
  @question "#admin-question-dialog"
  @upload "#media_form-form"
  @folder "media-category-form-modal"
  @redirect "redirect-form-modal"

  setup %{conn: conn} do
    SiteState.clear()
    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)
    site |> Map.take([:id, :name, :host, :priority, :active, :master]) |> SiteState.save()
    :persistent_term.put(:mishka_installed, true)

    on_exit(fn ->
      :persistent_term.erase(:mishka_installed)
      SiteState.clear()
    end)

    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])

    {:ok,
     conn: conn,
     site: site,
     admin: create_user_with_permissions!(["*"], site_id: site.id),
     master: create_user_with_permissions!(["*"])}
  end

  defp visit(ctx, path), do: visit(ctx.conn, ctx.admin, path)

  defp visit(conn, user, path) do
    {:ok, view, _html} =
      conn
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, true)
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> live(path)

    settle(view)
  end

  defp settle(view) do
    render_async(view, @await)
    view
  end

  defp press(view, selector) do
    view |> element(selector) |> render_click()
    settle(view)
  end

  defp cancel(view, form) do
    view |> element("#{form}-wrapper button", "Cancel") |> render_click()
    settle(view)
  end

  defp type(view, form, params) do
    view
    |> form(form, %{"form" => params})
    |> render_change(%{"_target" => ["form", params |> Map.keys() |> hd()]})

    settle(view)
  end

  defp choose(view, name, type) do
    file =
      file_input(view, @upload, :media_files_media_form, [
        %{name: name, content: Files.png("chosen"), type: type}
      ])

    view |> form(@upload) |> render_change(file)
    settle(view)
  end

  defp leave(view, params) do
    view |> element(@guard) |> render_hook("leaving", params)
    view
  end

  # Hiding a window starts by letting the presses through, which showing one does not.
  defp assert_hides(view, window),
    do:
      assert_push_event(view, "gervaz:exec-js", %{target: ^window, js: "[[\"add_class\"" <> _js})

  defp refute_hides(view, window),
    do:
      refute_push_event(
        view,
        "gervaz:exec-js",
        %{target: ^window, js: "[[\"add_class\"" <> _js},
        0
      )

  describe "a file chosen in the media library and not uploaded" do
    test "is asked about before the page is left, for a site's admin and for a master", ctx do
      for user <- [ctx.admin, ctx.master] do
        view = visit(ctx.conn, user, @medias)
        assert has_element?(view, "#{@guard}[phx-hook=PbLeaveGuard][data-armed=false]")

        choose(view, "cover.png", "image/png")
        assert has_element?(view, "#{@guard}[data-armed=true]")

        leave(view, %{"to" => "/admin/dashboard"})
        assert has_element?(view, @question, "Discard your changes?")
        assert has_element?(view, "#{@guard}[data-armed=false][data-asking=true]")

        press(view, "#{@question} [phx-click=question_cancel]")
        refute has_element?(view, @question)
        assert has_element?(view, @upload, "cover.png")

        leave(view, %{"to" => "/admin/dashboard"})
        view |> element(@question) |> render_submit()
        assert_redirect(view, "/admin/dashboard")
      end
    end

    test "counts as nothing once it is taken off", ctx do
      view = ctx |> visit(@medias) |> choose("cover.png", "image/png")
      press(view, "#{@upload} [phx-click=cancel_upload]")

      assert has_element?(view, "#{@guard}[data-armed=false]")
      leave(view, %{"to" => "/admin/dashboard"})
      assert_redirect(view, "/admin/dashboard")
    end

    test "stays chosen in another folder, so that link asks nothing", ctx do
      folder = create_media_category!(site_id: ctx.site.id, name: "Photos")
      view = ctx |> visit(@medias) |> choose("cover.png", "image/png")
      to = "#{@medias}?filter_media_category_id=#{folder.id}"

      leave(view, %{"to" => to, "patch" => true})
      refute has_element?(view, @question)
      assert_patch(view, to)
      assert has_element?(settle(view), @upload, "cover.png")
    end

    test "is asked about by the browser's Back, which Discard then takes", ctx do
      view = ctx |> visit(@medias) |> choose("cover.png", "image/png")

      leave(view, %{"to" => "/admin/dashboard", "step" => true, "patch" => false})
      refute_push_event(view, "pb:leave-step", %{}, 0)

      view |> element(@question) |> render_submit()
      assert_push_event(view, "pb:leave-step", %{})
    end
  end

  for {name, path, add, window, form, field} <- [
        {"a folder", @medias, "#media-add-category", @folder, "#media_category_form-form",
         "name"},
        {"a redirect", @redirects, "#redirect-add", @redirect, "#redirect_form-form", "from_path"}
      ] do
    describe "the window of #{name}" do
      @path path
      @add add
      @window window
      @form form
      @field field

      test "closes at once while nothing is typed", ctx do
        view = ctx |> visit(@path) |> press(@add) |> press("##{@window}-close")

        refute has_element?(view, @question)
        assert_hides(view, @window)
      end

      test "asks before what was typed is lost, by its close button and by Escape", ctx do
        view = ctx |> visit(@path) |> press(@add) |> type(@form, %{@field => "/spring"})

        press(view, "##{@window}-close")
        assert has_element?(view, @question, "Discard your changes?")
        press(view, "#{@question} [phx-click=question_cancel]")

        view |> element("##{@window}-panel") |> render_keydown(%{"key" => "Escape"})
        assert has_element?(settle(view), @question, "Discard your changes?")
        refute_hides(view, @window)

        view |> element(@question) |> render_submit()
        assert_hides(view, @window)
      end

      test "the form's Cancel asks too, and closes at once while nothing is typed", ctx do
        view = ctx |> visit(@path) |> press(@add) |> cancel(@form)
        refute has_element?(view, @question)
        assert_hides(view, @window)

        view |> press(@add) |> type(@form, %{@field => "/spring"}) |> cancel(@form)
        assert has_element?(view, @question, "What you typed or chose in this form is lost.")
        refute_hides(view, @window)

        press(view, "#{@question} [phx-click=question_cancel]")
        assert view |> element("#{@form} [name='form[#{@field}]']") |> render() =~ "spring"

        cancel(view, @form)
        view |> element(@question) |> render_submit()
        settle(view)
        assert_hides(view, @window)
        refute view |> element("#{@form} [name='form[#{@field}]']") |> render() =~ "spring"
      end

      test "a link off the page asks too", ctx do
        view = ctx |> visit(@path) |> press(@add) |> type(@form, %{@field => "/spring"})

        leave(view, %{"to" => "/admin/dashboard"})
        assert has_element?(view, @question, "What you typed in this window is lost.")
      end
    end
  end

  describe "Cancel of the media library's form" do
    @description "#{@upload} [name='form[description]']"

    @name "#{@upload} [name='form[name]']"

    # A new upload takes files; a file's name is in the form of an edit alone.
    defp assert_new_upload(view) do
      refute has_element?(view, @name)
      assert has_element?(view, "#{@upload} input[type=file]")
    end

    defp edit(view, media) do
      press(view, "button[title='Edit'][phx-click*='#{media.id}']")
    end

    test "asks before a typed Description is lost, for a site's admin and for a master", ctx do
      media = create_media!(site_id: ctx.site.id, description: "Before")

      for user <- [ctx.admin, ctx.master] do
        view = ctx.conn |> visit(user, @medias) |> edit(media)
        assert view |> element(@description) |> render() =~ "Before"

        view |> type(@upload, %{"description" => "After"}) |> cancel(@upload)
        assert has_element?(view, @question, "Discard your changes?")

        press(view, "#{@question} [phx-click=question_cancel]")
        assert view |> element(@description) |> render() =~ "After"

        cancel(view, @upload)
        view |> element(@question) |> render_submit()
        settle(view)

        assert_new_upload(view)
        assert has_element?(view, "#{@guard}[data-armed=false]")
        assert view |> edit(media) |> element(@description) |> render() =~ "Before"
      end
    end

    test "asks before a chosen file is lost", ctx do
      view = ctx |> visit(@medias) |> choose("cover.png", "image/png") |> cancel(@upload)
      assert has_element?(view, @question, "What you typed or chose in this form is lost.")

      view |> element(@question) |> render_submit()
      refute view |> settle() |> has_element?(@upload, "cover.png")
      assert has_element?(view, "#{@guard}[data-armed=false]")
    end

    test "asks nothing while nothing changed, and takes the file out of the form", ctx do
      media = create_media!(site_id: ctx.site.id, description: "Before")
      view = ctx |> visit(@medias) |> edit(media)
      assert has_element?(view, @name)

      cancel(view, @upload)
      refute has_element?(view, @question)
      assert_new_upload(view)
    end

    test "is pressed by Escape in the form, once what was typed is sent", ctx do
      media = create_media!(site_id: ctx.site.id, description: "Before")
      view = ctx |> visit(@medias) |> edit(media)

      assert [["dispatch", blur], ["dispatch", _focusout], ["dispatch", click]] =
               view
               |> element("#media-upload-card[phx-key=Escape]")
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.attribute("phx-window-keydown")
               |> hd()
               |> JSON.decode!()

      assert %{"event" => "blur", "to" => "#media-upload-card " <> _field} = blur
      assert %{"event" => "click", "to" => "#media-upload-card:focus-within " <> button} = click

      view |> element("#media-upload-card #{button}", "Cancel") |> render_click()
      view |> settle() |> assert_new_upload()
    end
  end

  test "an address of another site is not opened", ctx do
    view = visit(ctx, @redirects)
    for to <- ["//evil.com", "/\\evil.com", "https://evil.com"], do: leave(view, %{"to" => to})

    assert has_element?(view, "#redirect-add")
  end
end
