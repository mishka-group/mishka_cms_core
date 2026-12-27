# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.DetailWindowsAskTest do
  @moduledoc """
  The windows of a site, of a translation, of the head code and of a page's "Add translation" ask
  "Discard your changes?" before what is typed in them is lost: by the close button, by Escape and
  by a link off the page (`MishkaCmsCoreWeb.Live.Admin.Windows`, `Leave`), and by what replaces the
  form inside an open window: another language, or another head code entry.

  The case is not async, as the site it is drawn for is the application's.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.{HeadCode, Translation}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  @moduletag :capture_log

  @sites "/admin/dashboard/runtime/sites"
  @translations "/admin/dashboard/runtime/translations"
  @pages "/admin/dashboard/runtime/pages"
  @await 5_000
  @guard "#admin-leave-guard"
  @users "/admin/dashboard/account/users"
  @permissions "/admin/dashboard/account/permissions"
  @question "#admin-question-dialog"
  @entry_form "#head_code_form-form"
  @code ~s(<meta name="verify" content="1">)

  setup %{conn: conn} do
    SiteState.clear()
    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)
    site |> Map.take([:id, :name, :host, :priority, :active, :master]) |> SiteState.save()
    :persistent_term.put(:mishka_installed, true)
    MishkaCmsCore.DataCase.forget_settings(~w(site.languages), [site.id])
    {:ok, _saved} = Settings.put("site.languages", ["en", "he"], site_id: site.id)

    on_exit(fn ->
      :persistent_term.erase(:mishka_installed)
      SiteState.clear()
    end)

    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, true)
      |> AshAuthentication.Plug.Helpers.store_in_session(create_user_with_permissions!(["*"]))

    {:ok, conn: conn, site: site}
  end

  defp visit(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settle(view)
  end

  # A press is answered one message later, and the form it brings reads its record after that.
  defp settle(view) do
    _handled = :sys.get_state(view.pid)
    render_async(view, @await)
    render_async(view, @await)
    view
  end

  defp press(view, selector) do
    view |> element(selector) |> render_click()
    settle(view)
  end

  defp row_action(view, action, id) do
    send(view.pid, {:row_action, action, %{"id" => id}})
    settle(view)
  end

  defp type(view, form, field, value) do
    view
    |> element(form)
    |> render_change(%{"_target" => ["form", field], "form" => %{field => value}})

    settle(view)
  end

  defp discard(view) do
    view |> element(@question) |> render_submit()
    settle(view)
  end

  defp keep(view), do: press(view, "#{@question} [phx-click=question_cancel]")

  defp asks?(view), do: has_element?(view, @question, "Discard your changes?")

  defp press_cancel(view, form) do
    view |> element("#{form}-wrapper button", "Cancel") |> render_click()
    settle(view)
  end

  # The head code window stays open over its list: only the form goes, a row's by folding the row.
  defp cancelled?(view, :head_code, _gone),
    do: has_element?(view, "#head-code-modal") and not has_element?(view, @entry_form)

  defp cancelled?(view, :head_code_row, _gone) do
    assert_push_event(view, "gervaz:exec-js", %{target: "head-codes-table", js: js})
    js =~ "close_expanded"
  end

  defp cancelled?(view, _window, gone), do: not has_element?(view, gone)

  defp word!(site) do
    key = "Hello #{System.unique_integer([:positive])}"

    Ash.create!(Translation, %{key: key, language: "en", site_id: site.id},
      action: :master_create,
      authorize?: false
    )
  end

  defp entry!(site, name) do
    Ash.create!(HeadCode, %{site_id: site.id, name: name, code: @code, published: true},
      action: :master_create,
      authorize?: false
    )
  end

  defp open_window(:site, conn, site),
    do: conn |> visit(@sites) |> row_action("edit_site_modal", site.id)

  defp open_window(:new_site, conn, _site) do
    view = visit(conn, @sites)
    view |> element("#site-add") |> render_click(%{"time_zone" => "Asia/Tokyo"})
    settle(view)
  end

  defp open_window(:user, conn, site) do
    user = create_user!(site_id: site.id)
    conn |> visit(@users) |> row_action("edit_user_modal", user.id)
  end

  defp open_window(:new_user, conn, _site), do: conn |> visit(@users) |> press("#add-user")

  defp open_window(:permission, conn, _site) do
    permission = create_permission!(name: "admin:probe:#{System.unique_integer([:positive])}")
    conn |> visit(@permissions) |> row_action("edit_permission_modal", permission.id)
  end

  defp open_window(:new_permission, conn, _site),
    do: conn |> visit(@permissions) |> press("button[phx-click=permission_modal_add]")

  defp open_window(:translation, conn, site),
    do: conn |> visit(@translations) |> row_action("edit_translation", word!(site).id)

  defp open_window(:head_code, conn, _site),
    do: conn |> visit(@pages) |> press("#head-code-open") |> press("#head-code-add")

  defp open_window(:head_code_row, conn, site) do
    entry = entry!(site, "Probe")
    conn |> visit(@pages) |> press("#head-code-open") |> unfold(entry)
  end

  defp open_window(:page_translation, conn, site) do
    page = create_page!(site_id: site.id, name: "about", path: "/about")
    conn |> visit(@pages) |> row_action("add_translation", page.id)
  end

  defp unfold(view, entry) do
    press(
      view,
      ~s(#head-codes-table button[phx-click="expand_row"][phx-value-id="#{entry.id}"])
    )
  end

  defp typed(view, :page_translation, _form, _field) do
    view
    |> form("#page-translation-form", translation: %{language: "he", path: "/he/typed"})
    |> render_change()

    settle(view)
  end

  defp typed(view, _window, form, field), do: type(view, form, field, "typed")

  @site_form "#site_form-form"
  @user_form "#user_form-form"
  @permission_form "#permission_form-form"
  # These two keep their form mounted, hidden while the window is closed.
  @user_drawn "div:not(.hidden) > #user_form-form-wrapper"
  @permission_drawn "div:not(.hidden) > #permission_form-form-wrapper"
  @word_form "#translation_form-form"
  @row_form "#head-code-row-form-form"
  @page_form "#page-translation-form"

  for {window, id, form, field, gone} <- [
        {:site, "site-details-modal", @site_form, "name", @site_form},
        {:new_site, "site-details-modal", @site_form, "name", @site_form},
        {:user, "user-details-modal", @user_form, "email", @user_drawn},
        {:new_user, "user-details-modal", @user_form, "email", @user_drawn},
        {:permission, "permission-details-modal", @permission_form, "name", @permission_drawn},
        {:new_permission, "permission-details-modal", @permission_form, "name",
         @permission_drawn},
        {:translation, "translation-modal", @word_form, "value", "#translation-group"},
        {:head_code, "head-code-modal", @entry_form, "name", "#head-code-modal"},
        {:head_code_row, "head-code-modal", @row_form, "name", "#head-code-modal"},
        {:page_translation, "page-translation-modal", @page_form, nil, "#page-translation-modal"}
      ] do
    describe "the window of #{window}" do
      @window window
      @close "##{id} button[aria-label=close]"
      @escape "##{id} [phx-key=escape]"
      @form form
      @field field
      @gone gone

      test "closes at once while nothing is typed", %{conn: conn, site: site} do
        view = open_window(@window, conn, site)
        assert has_element?(view, @form)

        press(view, @close)

        refute asks?(view)
        refute has_element?(view, @gone)
      end

      test "asks before what was typed is lost, by the close button and by Escape", %{
        conn: conn,
        site: site
      } do
        view = @window |> open_window(conn, site) |> typed(@window, @form, @field)
        assert has_element?(view, @gone)

        press(view, @close)
        assert asks?(view)
        keep(view)
        assert has_element?(view, @form)

        view |> element(@escape) |> render_keydown(%{"key" => "Escape"})
        assert view |> settle() |> asks?()

        discard(view)
        refute asks?(view)
        refute has_element?(view, @gone)
      end

      if field do
        test "the form's Cancel closes at once while nothing is typed, else asks", %{
          conn: conn,
          site: site
        } do
          view = open_window(@window, conn, site)
          press_cancel(view, @form)
          refute asks?(view)
          assert cancelled?(view, @window, @gone)

          view = @window |> open_window(conn, site) |> typed(@window, @form, @field)
          press_cancel(view, @form)
          assert asks?(view)
          keep(view)
          assert view |> element("#{@form} [name='form[#{@field}]']") |> render() =~ "typed"
          assert has_element?(view, "#{@guard}[data-armed=true]")

          press_cancel(view, @form)
          discard(view)
          assert cancelled?(view, @window, @gone)
          assert has_element?(view, "#{@guard}[data-armed=false]")
        end
      end

      test "a link off the page asks too", %{conn: conn, site: site} do
        view = @window |> open_window(conn, site) |> typed(@window, @form, @field)
        assert has_element?(view, "#{@guard}[phx-hook=PbLeaveGuard][data-armed=true]")

        view |> element(@guard) |> render_hook("leaving", %{"to" => "/admin/dashboard"})
        assert asks?(view)

        view |> element(@question) |> render_submit()
        assert_redirect(view, "/admin/dashboard")
      end
    end
  end

  describe "a site's window" do
    test "keeps what was typed over a visit to Overview, and asks from there", ctx do
      view = :site |> open_window(ctx.conn, ctx.site) |> type(@site_form, "name", "Shop")

      press(view, "#site-details-modal button[phx-value-tab=overview]")
      refute asks?(view)

      press(view, "#site-details-modal button[aria-label=close]")
      assert asks?(view)
    end

    test "opened again after Discard shows what is stored", ctx do
      view = :site |> open_window(ctx.conn, ctx.site) |> type(@site_form, "name", "Shop")
      view |> press("#site-details-modal button[aria-label=close]") |> discard()

      row_action(view, "edit_site_modal", ctx.site.id)

      assert has_element?(view, ~s(#{@site_form} input[name="form[name]"][value=localhost]))
      press(view, "#site-details-modal button[aria-label=close]")
      refute asks?(view)
    end
  end

  describe "a word's window" do
    test "asks before another language takes the form over", ctx do
      view = :translation |> open_window(ctx.conn, ctx.site) |> type(@word_form, "value", "Hi")
      he = "#translation-group-language-he"

      press(view, he)
      assert asks?(view)
      keep(view)
      assert has_element?(view, "#translation-group-language-en[aria-pressed=true]")

      view |> press(he) |> discard()
      assert has_element?(view, "#{he}[aria-pressed=true]")

      press(view, "#translation-modal button[aria-label=close]")
      refute asks?(view)
    end

    test "asks before a language is added", ctx do
      view = :translation |> open_window(ctx.conn, ctx.site) |> type(@word_form, "value", "Hi")

      view |> form("#translation-group-add-language", language: "de") |> render_submit()
      assert view |> settle() |> asks?()
      refute has_element?(view, "#translation-group-language-de")

      discard(view)
      assert has_element?(view, "#translation-group-language-de[aria-pressed=true]")
    end

    test "asks nothing after a save", ctx do
      view = open_window(:translation, ctx.conn, ctx.site)

      type(view, @word_form, "value", "Hi")
      view |> element(@word_form) |> render_submit(%{"form" => %{"value" => "Hi"}})
      settle(view)

      press(view, "#translation-modal button[aria-label=close]")
      refute asks?(view)
      refute has_element?(view, "#translation-group")
    end

    test "of a new word asks as well", ctx do
      view = ctx.conn |> visit(@translations) |> press("#translations-add")
      type(view, @word_form, "key", "half.typed")

      press(view, "#translation-modal button[aria-label=close]")
      assert asks?(view)
    end

    test "opened over the unused words is the one Escape closes", ctx do
      word = word!(ctx.site)
      view = ctx.conn |> visit(@translations) |> press("#translations-purge-unused")
      row_action(view, "edit_translation", word.id)

      for id <- ~w(translation-modal translations-unused-modal),
          do: view |> element("##{id} [phx-key=escape]") |> render_keydown(%{"key" => "Escape"})

      settle(view)
      refute has_element?(view, "#translation-group")
      assert has_element?(view, "#translations-unused")
    end
  end

  describe "the head code window" do
    test "Add entry asks before it takes a row's form away", ctx do
      view = :head_code_row |> open_window(ctx.conn, ctx.site) |> type(@row_form, "name", "New")

      press(view, "#head-code-add")
      assert asks?(view)
      refute has_element?(view, @entry_form)

      discard(view)
      assert has_element?(view, @entry_form)
      assert_push_event(view, "gervaz:exec-js", %{target: "head-codes-table", js: js})
      assert js =~ "close_expanded"
    end

    test "a row unfolded over a new entry folds and asks, and unfolds after Discard", ctx do
      entry = entry!(ctx.site, "Probe")
      view = :head_code |> open_window(ctx.conn, ctx.site) |> type(@entry_form, "name", "New")
      assert_push_event(view, "gervaz:exec-js", %{target: "head-codes-table"})

      unfold(view, entry)
      assert asks?(view)
      assert has_element?(view, @entry_form)
      assert_push_event(view, "gervaz:exec-js", %{target: "head-codes-table", js: folds})
      assert folds =~ "close_expanded"

      discard(view)
      refute has_element?(view, @entry_form)
      assert_push_event(view, "gervaz:exec-js", %{target: "head-codes-table", js: unfolds})

      assert [["push", %{"event" => "expand_row", "value" => %{"id" => id}}]] =
               JSON.decode!(unfolds)

      assert id == entry.id
    end

    test "asks nothing for a row's form another row took away", ctx do
      other = entry!(ctx.site, "Other")
      view = :head_code_row |> open_window(ctx.conn, ctx.site) |> type(@row_form, "name", "New")

      view |> unfold(other) |> press("#head-code-modal button[aria-label=close]")
      refute asks?(view)
    end

    test "asks nothing after a form was cancelled", ctx do
      for {window, form} <- [{:head_code, @entry_form}, {:head_code_row, @row_form}] do
        view = window |> open_window(ctx.conn, ctx.site) |> type(form, "name", "New")

        press_cancel(view, form)
        view |> discard() |> press("#head-code-modal button[aria-label=close]")

        refute asks?(view), "#{window} still counted"
        refute has_element?(view, "#head-code-modal")
      end
    end

    test "asks nothing after a row was saved", ctx do
      view = :head_code_row |> open_window(ctx.conn, ctx.site) |> type(@row_form, "name", "New")
      view |> element(@row_form) |> render_submit(%{"form" => %{"name" => "New"}})
      settle(view)

      press(view, "#head-code-modal button[aria-label=close]")
      refute asks?(view)
    end
  end

  test "a page's translation created from the window leaves nothing to ask about", ctx do
    view = open_window(:page_translation, ctx.conn, ctx.site)

    view
    |> form("#page-translation-form", translation: %{language: "he", path: "/he/about"})
    |> render_submit()

    settle(view)
    refute has_element?(view, "#page-translation-modal")
    assert has_element?(view, "#{@guard}[data-armed=false]")
  end
end
