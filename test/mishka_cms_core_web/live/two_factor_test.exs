# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.TwoFactorTest do
  @moduledoc """
  The authenticator app in the dashboard (`MishkaCmsCore.Accounts.SecondFactor`): the signed-in
  account turns it on and off on the settings page's Preferences tab and makes its recovery codes
  there, and an admin of its site turns it off from the Users table for someone who lost the app,
  with a code from their own.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.{SecondFactor, User}
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}
  alias MishkaCmsCore.Settings

  @preferences "/admin/dashboard/settings?tab=preferences"
  @users "/admin/dashboard/account/users"
  @password "Password123!"

  setup %{conn: conn} do
    SiteState.clear()
    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)

    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: site.active,
      master: site.master
    })

    :persistent_term.put(:mishka_installed, true)
    on_exit(fn -> :persistent_term.erase(:mishka_installed) end)

    {:ok, conn: conn, site: site}
  end

  describe "the Preferences tab" do
    test "says that one is set up already when another tab set it up, and offers to turn it off",
         ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      [first, second, third] = for _tab <- 1..3, do: open(ctx.conn, admin, @preferences)
      for tab <- [first, second], do: tab |> element("#two-factor-start") |> render_click()

      for tab <- [first, second] do
        secret = tab |> element("#two-factor-secret") |> render() |> secret()

        tab
        |> form("#two-factor-confirm", %{"code" => NimbleTOTP.verification_code(secret)})
        |> render_submit()
      end

      kept = reload(admin).totp_secret
      third |> element("#two-factor-start") |> render_click()

      for tab <- [second, third] do
        assert has_element?(tab, "#two-factor-message", "An authenticator is already set up")
        assert has_element?(tab, "#two-factor-status", "On")
        assert has_element?(tab, "#two-factor-disable")
        refute has_element?(tab, "#two-factor-setup")
      end

      assert reload(admin).totp_secret == kept
    end

    test "sets one up with a code from the app, and turns it off with another", ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      view = open(ctx.conn, admin, @preferences)

      assert view |> element("#two-factor-status") |> render() =~ "Off"

      view |> element("#two-factor-start") |> render_click()
      secret = view |> element("#two-factor-secret") |> render() |> secret()

      view
      |> form("#two-factor-confirm", %{"code" => "000000"})
      |> render_submit()

      assert has_element?(view, "#two-factor-confirm #two-factor-code-error", "did not match")
      refute has_element?(view, "#two-factor-message")
      refute SecondFactor.enabled?(reload(admin))

      view
      |> form("#two-factor-confirm", %{"code" => NimbleTOTP.verification_code(secret)})
      |> render_submit()

      assert view |> element("#two-factor-status") |> render() =~ "On"
      assert SecondFactor.enabled?(reload(admin))

      view
      |> form("#two-factor-disable", %{"code" => "000000"})
      |> render_submit()

      assert SecondFactor.enabled?(reload(admin))

      later!(admin)

      view
      |> form("#two-factor-disable", %{"code" => NimbleTOTP.verification_code(secret)})
      |> render_submit()

      assert view |> element("#two-factor-status") |> render() =~ "Off"
      refute SecondFactor.enabled?(reload(admin))
    end
  end

  describe "a person who does not hold the user area" do
    test "sets one up, makes recovery codes twice and turns it off", ctx do
      for permissions <- [["admin:dashboard:blog:*"], ["admin:dashboard:blog:post:view"]] do
        person = admin!(ctx.site, permissions)
        view = open(ctx.conn, person, @preferences)

        refute render(view) =~ "Could not read your sign-in settings"
        assert view |> element("#two-factor-status") |> render() =~ "Off"
        assert has_element?(view, "#recovery-codes-off")

        view |> element("#two-factor-start") |> render_click()
        secret = view |> element("#two-factor-secret") |> render() |> secret()
        with_code(view, "#two-factor-confirm", secret)
        render_async(view)
        assert view |> element("#two-factor-status") |> render() =~ "On"
        assert SecondFactor.enabled?(reload(person))

        first = recovery_codes(view, person, secret)
        assert length(first) == 10
        view |> element("#recovery-codes-hide") |> render_click()

        second = recovery_codes(view, person, secret)
        assert length(second) == 10
        assert first -- second == first

        later!(person)
        with_code(view, "#two-factor-disable", secret)
        assert view |> element("#two-factor-status") |> render() =~ "Off"
        refute SecondFactor.enabled?(reload(person))
      end
    end

    test "opens the dashboard of a site that requires it once it is set up", ctx do
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      {:ok, _put} = Settings.put("security.two_step", "required", site_id: ctx.site.id)

      person = admin!(ctx.site, ["admin:dashboard:blog:*"])
      view = open(ctx.conn, person, @preferences)
      assert has_element?(view, "#two-factor-policy", "requires")

      view |> element("#two-factor-start") |> render_click()
      secret = view |> element("#two-factor-secret") |> render() |> secret()
      with_code(view, "#two-factor-confirm", secret)

      assert ctx.conn |> open(person, "/admin/dashboard") |> has_element?("#admin-sidebar")
    end
  end

  describe "an account with no role at all" do
    test "sets up, makes codes for and turns off its own authenticator, and nobody else's", ctx do
      person = admin!(ctx.site, [])
      other = admin!(ctx.site, [])
      opts = [actor: person, tenant: ctx.site.id]

      assert {:ok, %{id: id}} = SecondFactor.own_account(person)
      assert id == person.id

      assert {:error, %{errors: [%Ash.Error.Query.NotFound{}]}} =
               Ash.get(User, other.id, [action: :read_current_user] ++ opts)

      person |> enable!() |> later!()
      code = fn -> NimbleTOTP.verification_code(secret_of(person)) end

      for _round <- 1..2 do
        {:ok, stored} = SecondFactor.own_account(person)

        assert %{__metadata__: %{recovery_codes: [_code | _more]}} =
                 stored
                 |> Ash.Changeset.for_update(:generate_recovery_codes, %{code: code.()}, opts)
                 |> Ash.update!()

        later!(person)
      end

      enable!(other)

      for {action, params} <- [
            setup_with_totp: %{},
            confirm_setup_with_totp: %{setup_token: "none", code: "000000"},
            generate_recovery_codes: %{code: code.()},
            disable_totp: %{code: code.()}
          ] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 other
                 |> reload()
                 |> Ash.Changeset.for_update(action, params, opts)
                 |> Ash.update()
      end

      assert SecondFactor.enabled?(reload(other))

      {:ok, stored} = SecondFactor.own_account(person)

      stored
      |> Ash.Changeset.for_update(:disable_totp, %{code: code.()}, opts)
      |> Ash.update!()

      refute SecondFactor.enabled?(reload(person))
    end
  end

  describe "a code that is not six digits" do
    test "is answered in the card, and turns nothing on", ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      view = open(ctx.conn, admin, @preferences)

      view |> element("#two-factor-start") |> render_click()

      for short <- ["", "12", "12345a"] do
        view |> form("#two-factor-confirm", %{"code" => short}) |> render_submit()

        assert has_element?(view, "#two-factor-confirm #two-factor-code-error", "6-digit")
      end

      refute SecondFactor.enabled?(reload(admin))
    end
  end

  describe "what is wrong with a code" do
    test "is said under the box it was typed in, which names it, and goes with a right one",
         ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      secret = admin |> enable!() |> secret_of()
      later!(admin)
      view = open(ctx.conn, admin, @preferences)

      assert has_element?(
               view,
               "#two-factor-disable label[for=two-factor-disable-code]",
               "Current code from your authenticator app"
             )

      refute has_element?(view, "#two-factor-disable-code[aria-invalid]")

      for {form, box} <- [
            {"#two-factor-disable", "two-factor-disable-code"},
            {"#recovery-codes-form", "recovery-codes-code"}
          ] do
        view |> form(form, %{"code" => "000000"}) |> render_submit()

        assert has_element?(view, "#{form} ##{box}-error[role=alert]", "did not match")
        assert has_element?(view, "##{box}[aria-invalid=true][aria-describedby='#{box}-error']")
      end

      refute has_element?(view, "#two-factor-message")

      with_code(view, "#two-factor-disable", secret)

      assert has_element?(view, "#two-factor-message", "turned off")
      refute has_element?(view, "#two-factor-disable-code-error")
    end
  end

  describe "recovery codes" do
    test "are asked for by their own card, only while there are none", ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      view = open(ctx.conn, admin, @preferences)

      view |> element("#two-factor-start") |> render_click()
      secret = view |> element("#two-factor-secret") |> render() |> secret()
      with_code(view, "#two-factor-confirm", secret)
      render_async(view)

      assert has_element?(view, "#two-factor-message", "is set up")
      refute has_element?(view, "#two-factor-message", "recovery codes")
      assert has_element?(view, "#recovery-codes-form", "Make them now")

      assert [_code | _more] = recovery_codes(view, admin, secret)
      view |> element("#recovery-codes-hide") |> render_click()
      refute has_element?(view, "#recovery-codes-form", "Make them now")
    end

    test "come after the authenticator, made with its code, shown once, then counted", ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      view = open(ctx.conn, admin, @preferences)

      assert has_element?(view, "#recovery-codes-off")
      refute has_element?(view, "#recovery-codes-form")

      view |> element("#two-factor-start") |> render_click()
      secret = view |> element("#two-factor-secret") |> render() |> secret()

      view
      |> form("#two-factor-confirm", %{"code" => NimbleTOTP.verification_code(secret)})
      |> render_submit()

      render_async(view)
      assert has_element?(view, "#recovery-codes-form")

      view |> form("#recovery-codes-form", %{"code" => "000000"}) |> render_submit()

      assert has_element?(
               view,
               "#recovery-codes-form #recovery-codes-code-error",
               "did not match"
             )

      refute has_element?(view, "#recovery-codes-shown")

      later!(admin)

      view
      |> form("#recovery-codes-form", %{"code" => NimbleTOTP.verification_code(secret)})
      |> render_submit()

      assert has_element?(
               view,
               "#recovery-codes-list li",
               ~r/\A\s*[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}\s*\z/
             )

      assert has_element?(view, "#recovery-codes-download[download='recovery-codes.txt']")

      view |> element("#recovery-codes-hide") |> render_click()

      refute has_element?(view, "#recovery-codes-shown")
      assert view |> element("#recovery-codes-status") |> render() =~ "10 left"
    end
  end

  describe "a code that was being typed when the page reconnected" do
    test "is still in the box of the setup form", ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      view = open(ctx.conn, admin, @preferences)

      view |> element("#two-factor-start") |> render_click()
      view |> form("#two-factor-confirm", %{"code" => "123 45"}) |> render_change()

      assert view |> element("#two-factor-code") |> render() =~ ~s(value="123 45")

      view |> element("#two-factor-cancel") |> render_click()
      view |> element("#two-factor-start") |> render_click()

      refute view |> element("#two-factor-code") |> render() =~ "123 45"
    end

    test "is still in the box of the turn-off and the recovery-code forms", ctx do
      admin = admin!(ctx.site, ["admin:dashboard:*"])
      enable!(admin)
      view = open(ctx.conn, admin, @preferences)

      view |> form("#two-factor-disable", %{"code" => "9876"}) |> render_change()
      assert view |> element("#two-factor-disable-code") |> render() =~ ~s(value="9876")

      view |> form("#recovery-codes-form", %{"code" => "5432"}) |> render_change()
      assert view |> element("#recovery-codes-code") |> render() =~ ~s(value="5432")
    end

    test "is still in the box of the admin's turn-off step in the Users table", ctx do
      owner = admin!(ctx.site, ["admin:dashboard:blog:*"])
      enable!(owner)
      master = admin!(nil, ["admin:dashboard:*"])
      master |> enable!()

      view = open(ctx.conn, master, @users)

      view
      |> element(
        "button[phx-value-event=turn_off_two_step_modal][phx-value-values*='#{owner.id}']"
      )
      |> render_click()

      render_async(view)

      view |> form("#user-modal-turn-off-form", %{"code" => "246810"}) |> render_change()

      assert view |> element("#user-modal-turn-off-code") |> render() =~ ~s(value="246810")

      view |> element("button[phx-click=user_modal_turn_off_cancel]") |> render_click()

      refute has_element?(view, "#user-modal-turn-off-form")
    end
  end

  describe "the Users table" do
    test "shows who has one, and turns it off with the admin's own code", ctx do
      owner = admin!(ctx.site, ["admin:dashboard:blog:*"])
      enable!(owner)
      master = admin!(nil, ["admin:dashboard:*"])
      secret = master |> enable!() |> secret_of()
      later!(master)

      view = open(ctx.conn, master, @users)

      turn_off =
        "button[phx-value-event=turn_off_two_step_modal][phx-value-values*='#{owner.id}']"

      assert has_element?(view, turn_off)

      view |> element(turn_off) |> render_click()
      render_async(view)

      view
      |> form("#user-modal-turn-off-form", %{"code" => NimbleTOTP.verification_code(secret)})
      |> render_submit()

      render_async(view)

      refute has_element?(view, turn_off)
      refute SecondFactor.enabled?(reload(owner))
    end
  end

  # ---------------------------------------------------------------------------------------------

  defp admin!(site, permissions) do
    create_user_with_permissions!(permissions,
      site_id: site && site.id,
      password: @password,
      password_confirmation: @password
    )
  end

  defp open(conn, user, path) do
    {:ok, view, _html} =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, is_nil(user.site_id))
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> live(path)

    render_async(view)
    view
  end

  defp with_code(view, form, secret),
    do:
      view
      |> form(form, %{"code" => NimbleTOTP.verification_code(secret)})
      |> render_submit()

  defp recovery_codes(view, person, secret) do
    later!(person)
    html = with_code(view, "#recovery-codes-form", secret)

    for item <- html |> LazyHTML.from_fragment() |> LazyHTML.query("#recovery-codes-list li"),
        do: item |> LazyHTML.text() |> String.trim()
  end

  defp secret(html) do
    [_whole, key] = Regex.run(~r/>\s*([A-Z2-7 ]+?)\s*</, html)
    key |> String.replace(" ", "") |> Base.decode32!(padding: false)
  end

  defp enable!(user) do
    started =
      user
      |> Ash.Changeset.for_update(:setup_with_totp, %{}, actor: user, tenant: user.site_id)
      |> Ash.update!()

    secret =
      started.__metadata__.totp_url
      |> URI.parse()
      |> Map.fetch!(:query)
      |> URI.decode_query()
      |> Map.fetch!("secret")
      |> Base.decode32!(padding: false)

    user
    |> Ash.Changeset.for_update(
      :confirm_setup_with_totp,
      %{
        setup_token: started.__metadata__.setup_token,
        code: NimbleTOTP.verification_code(secret)
      },
      actor: user,
      tenant: user.site_id
    )
    |> Ash.update!()
  end

  # As if the next 30-second period had come: the code that confirmed the setup is spent.
  defp later!(user) do
    user
    |> reload()
    |> Ash.Changeset.for_update(:record_totp_use, %{}, tenant: user.site_id, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:last_totp_at, DateTime.add(DateTime.utc_now(), -60))
    |> Ash.update!()
  end

  defp secret_of(user), do: reload(user).totp_secret

  defp reload(user), do: Ash.get!(User, user.id, tenant: user.site_id, authorize?: false)
end
