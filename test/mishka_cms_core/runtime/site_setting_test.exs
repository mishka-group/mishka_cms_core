# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SiteSettingTest do
  @moduledoc """
  The settings page's work as `MishkaCmsCore.Runtime.SiteSetting` actions, the ones the page and an
  agent both run. A site admin reads and writes their own site's settings and is refused another
  site's, a user without a dashboard permission is refused, and a master runs the twin on any site
  or on Global. A save is checked whole before anything is written, and a secret is never answered.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @secret_key "mailer.resend.api_key"

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()

    site = create_site!()
    other = create_site!()

    %{
      site: site,
      other: other,
      master: create_user_with_permissions!(["admin:dashboard:setting"]),
      admin: create_user_with_permissions!(["admin:dashboard:setting"], site_id: site.id),
      page_admin:
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id),
      nobody: create_user_with_permissions!([], site_id: site.id)
    }
  end

  defp setting(%{settings: settings}, key), do: Enum.find(settings, &(&1.key == key))

  describe ":read" do
    test "a site admin reads their own site's settings, each with its value", ctx do
      {:ok, _} = Settings.put("site.title", "Acme", site_id: ctx.site.id)

      assert {:ok, answer} =
               Runtime.read_site_settings(%{category: "general"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert %{value: "Acme", editable: true} = setting(answer, "site.title")
      assert answer.site_id == ctx.site.id
    end

    test "lists only what the actor may change, and nothing a master's setting hides", ctx do
      {:ok, answer} = Runtime.read_site_settings(actor: ctx.page_admin, tenant: ctx.site.id)
      refute setting(answer, "site.title")

      {:ok, answer} = Runtime.read_site_settings(actor: ctx.admin, tenant: ctx.site.id)
      refute Enum.any?(answer.settings, &(&1.scope == :master))
    end

    test "is refused on another site and to a user under no dashboard permission", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.read_site_settings(actor: ctx.admin, tenant: ctx.other.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.read_site_settings(actor: ctx.nobody, tenant: ctx.site.id)

      assert {:error, _refused} =
               Runtime.master_read_site_settings(%{site_id: ctx.other.id}, actor: ctx.admin)
    end

    test "a master reads any site, and Global with no site_id", ctx do
      {:ok, _} = Settings.put("site.title", "Globex", site_id: ctx.other.id)

      assert {:ok, answer} =
               Runtime.master_read_site_settings(%{site_id: ctx.other.id}, actor: ctx.master)

      assert %{value: "Globex"} = setting(answer, "site.title")

      assert {:ok, %{site_id: nil} = global} =
               Runtime.master_read_site_settings(actor: ctx.master)

      assert Enum.any?(global.settings, &(&1.scope == :master))
    end
  end

  describe ":put" do
    test "a site admin saves their own site's setting, and a second save writes nothing", ctx do
      assert {:ok, %{saved: ["site.tagline"], unchanged: []}} =
               Runtime.put_site_settings(%{"site.tagline" => "Acme tagline"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert Settings.get("site.tagline", nil, ctx.site.id) == "Acme tagline"

      assert {:ok, %{saved: [], unchanged: ["site.tagline"]}} =
               Runtime.put_site_settings(%{"site.tagline" => "Acme tagline"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end

    test "is refused on another site, to a user without the setting, and as the master's twin",
         ctx do
      values = %{"site.tagline" => "Taken tagline"}

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.put_site_settings(values, actor: ctx.admin, tenant: ctx.other.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.put_site_settings(values, actor: ctx.page_admin, tenant: ctx.site.id)

      assert {:error, _refused} =
               Runtime.master_put_site_settings(ctx.other.id, values, actor: ctx.admin)

      assert Settings.get_own("site.tagline", nil, ctx.other.id) == nil
      assert Settings.get_own("site.tagline", nil, ctx.site.id) == nil
    end

    test "a master saves any site's setting with the twin, and Global with no site_id", ctx do
      values = %{"site.tagline" => "Globex tagline"}

      assert {:ok, %{saved: ["site.tagline"]}} =
               Runtime.master_put_site_settings(ctx.other.id, values, actor: ctx.master)

      assert Settings.get_own("site.tagline", nil, ctx.other.id) == "Globex tagline"
      assert Settings.get_own("site.tagline", nil, ctx.site.id) == nil
    end

    test "refuses the whole save, naming each key, when one key is wrong", ctx do
      values = %{
        "site.tagline" => "Acme tagline",
        "no.such.setting" => "x",
        "notify.retention_read_days" => "40"
      }

      assert {:error, %Ash.Error.Invalid{errors: errors}} =
               Runtime.put_site_settings(values, actor: ctx.admin, tenant: ctx.site.id)

      assert errors |> Enum.map(& &1.path) |> Enum.sort() ==
               [["no.such.setting"], ["notify.retention_read_days"]]

      assert Settings.get_own("site.tagline", nil, ctx.site.id) == nil
    end

    test "refuses a number out of its bounds, which the cast would bound in silence", ctx do
      assert {:error, %Ash.Error.Invalid{errors: [%{path: ["security.sign_in_per_account"]}]}} =
               Runtime.master_put_site_settings(nil, %{"security.sign_in_per_account" => "0"},
                 actor: ctx.master
               )
    end
  end

  describe "a secret" do
    test "is saved, never answered, kept by an empty save and removed by clear_secret", ctx do
      typed = "re_secret_key_#{System.unique_integer([:positive])}"

      assert {:ok, saved} =
               Runtime.put_site_settings(%{@secret_key => typed},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      refute inspect(saved) =~ typed
      assert Settings.secret(@secret_key, ctx.site.id) == typed

      {:ok, answer} = Runtime.read_site_settings(actor: ctx.admin, tenant: ctx.site.id)
      refute inspect(answer) =~ typed
      refute inspect(answer) =~ String.slice(typed, -4, 4)
      assert %{value: nil, stored: :set} = setting(answer, @secret_key)

      assert {:ok, %{unchanged: [@secret_key]}} =
               Runtime.put_site_settings(%{@secret_key => ""},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert Settings.secret(@secret_key, ctx.site.id) == typed

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.clear_site_secret(@secret_key, actor: ctx.admin, tenant: ctx.other.id)

      assert {:ok, %{key: @secret_key}} =
               Runtime.clear_site_secret(@secret_key, actor: ctx.admin, tenant: ctx.site.id)

      assert Settings.secret(@secret_key, ctx.site.id) == nil
    end

    test "clear_secret refuses a setting that is not a secret", ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.clear_site_secret("site.title", actor: ctx.admin, tenant: ctx.site.id)
    end

    test "an agent never sets or clears one, and is told a person sets it in the admin", ctx do
      agent = [context: %{shared: %{hub: %{client_id: "agent"}}}]
      {:ok, _} = Settings.put(@secret_key, "re_kept", site_id: ctx.site.id)

      assert {:error, %Ash.Error.Invalid{errors: [refusal]}} =
               Runtime.put_site_settings(
                 %{@secret_key => "re_from_agent", "site.title" => "Agent title"},
                 [actor: ctx.admin, tenant: ctx.site.id] ++ agent
               )

      assert refusal.path == [@secret_key]
      assert refusal.message =~ "ask a person to set it in the admin"
      assert Settings.secret(@secret_key, ctx.site.id) == "re_kept"
      refute Settings.get_own("site.title", nil, ctx.site.id) == "Agent title"

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.master_put_site_settings(
                 ctx.site.id,
                 %{@secret_key => "re_from_agent"},
                 [actor: ctx.master] ++ agent
               )

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.clear_site_secret(
                 @secret_key,
                 [actor: ctx.admin, tenant: ctx.site.id] ++ agent
               )

      assert Settings.secret(@secret_key, ctx.site.id) == "re_kept"

      assert {:ok, %{saved: ["site.title"]}} =
               Runtime.put_site_settings(
                 %{"site.title" => "Agent title"},
                 [actor: ctx.admin, tenant: ctx.site.id] ++ agent
               )
    end

    test "a master clears any site's with the twin", ctx do
      {:ok, _} = Settings.put(@secret_key, "re_other", site_id: ctx.other.id)

      assert {:ok, _cleared} =
               Runtime.master_clear_site_secret(ctx.other.id, @secret_key, actor: ctx.master)

      assert Settings.secret(@secret_key, ctx.other.id) == nil
    end
  end

  describe ":reset" do
    test "takes a site's own value away so it reads Global again, and refuses a secret", ctx do
      {:ok, _} = Settings.put("site.title", "Globex")
      {:ok, _} = Settings.put("site.title", "Acme", site_id: ctx.site.id)

      assert {:ok, %{saved: ["site.title"]}} =
               Runtime.reset_site_settings(["site.title"], actor: ctx.admin, tenant: ctx.site.id)

      assert Settings.get_own("site.title", :none, ctx.site.id) == :none
      assert Settings.get("site.title", nil, ctx.site.id) == "Globex"

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.reset_site_settings([@secret_key], actor: ctx.admin, tenant: ctx.site.id)
    end

    test "is refused on another site, and a master resets any site's", ctx do
      {:ok, _} = Settings.put("site.title", "Globex", site_id: ctx.other.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.reset_site_settings(["site.title"], actor: ctx.admin, tenant: ctx.other.id)

      assert {:ok, %{saved: ["site.title"]}} =
               Runtime.master_reset_site_settings(ctx.other.id, ["site.title"], actor: ctx.master)
    end
  end

  describe "the master site's email settings" do
    @provider "mailer.provider"
    @secret "mailer.resend.api_key"

    setup do
      head = create_site!(master: true)
      head_admin = create_user_with_permissions!(["admin:dashboard:setting"], site_id: head.id)
      {:ok, _} = Settings.put(@provider, "resend", site_id: head.id)
      {:ok, _} = Settings.put(@secret, "re_head_key_0001", site_id: head.id)

      %{head: head, head_admin: head_admin}
    end

    test "are read by its site admin, not editable, and never the key", ctx do
      assert {:ok, answer} =
               Runtime.read_site_settings(%{category: "email"},
                 actor: ctx.head_admin,
                 tenant: ctx.head.id
               )

      assert %{value: "resend", editable: false} = setting(answer, @provider)
      assert %{value: nil, stored: :set, editable: false} = setting(answer, @secret)
      refute inspect(answer) =~ "0001"
    end

    test "are refused to its site admin on every write: put, reset, clear, test email", ctx do
      opts = [actor: ctx.head_admin, tenant: ctx.head.id]

      for refused <- [
            Runtime.put_site_settings(%{@provider => "none"}, opts),
            Runtime.put_site_settings(%{"mailer.from" => "me@example.com"}, opts),
            Runtime.reset_site_settings([@provider], opts),
            Runtime.clear_site_secret(@secret, opts)
          ] do
        assert {:error, %Ash.Error.Invalid{errors: [%{message: "is set by a master"}]}} = refused
      end

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.send_test_email("someone@example.com", opts)

      assert Settings.get_own(@provider, nil, ctx.head.id) == "resend"
      assert Settings.secret(@secret, ctx.head.id) == "re_head_key_0001"
    end

    test "are refused to its site admin by the row's own policies, a stopped provider's too",
         ctx do
      opts = [site_id: ctx.head.id, category: "email"]

      for key <- [@provider, @secret, "mailer.reply_to", "mailer.stopped_provider.token"] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 Settings.put_as(ctx.head_admin, key, "none", opts)
      end

      for key <- [@provider, @secret] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 Settings.delete_as(ctx.head_admin, key, ctx.head.id)
      end

      MishkaCmsCore.Runtime.Setting
      |> Ash.Query.for_read(:read, %{}, actor: ctx.head_admin, tenant: ctx.head.id)
      |> Ash.read!()
      |> Ash.bulk_destroy(:destroy, %{},
        actor: ctx.head_admin,
        tenant: ctx.head.id,
        strategy: :stream
      )

      SettingsState.refresh()
      assert Settings.secret(@secret, ctx.head.id) == "re_head_key_0001"
      assert Settings.get_own(@provider, nil, ctx.head.id) == "resend"
    end

    test "are a master's, as every other site's are its own admin's", ctx do
      assert {:ok, %{saved: [@provider]}} =
               Runtime.master_put_site_settings(ctx.head.id, %{@provider => "none"},
                 actor: ctx.master
               )

      acting = MishkaCmsCore.Accounts.AdminSite.acting(ctx.master, ctx.head.id)

      assert {:ok, %{saved: [@provider]}} =
               Runtime.put_site_settings(%{@provider => "resend"},
                 actor: acting,
                 tenant: ctx.head.id
               )

      assert {:ok, %{saved: [@provider]}} =
               Runtime.put_site_settings(%{@provider => "none"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.master_put_site_settings(nil, %{@provider => "none"}, actor: ctx.master)
    end

    test "are its admin's own again once another site is the master", ctx do
      refute Settings.master_writes?(@provider, ctx.site.id)
      assert Settings.master_writes?(@provider, ctx.head.id)
      refute Settings.master_writes?("site.title", ctx.head.id)
      refute Settings.master_writes?(@provider, nil)
    end
  end

  describe "the tests" do
    test "a test email is refused to a user without the email settings, and on another site",
         ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.send_test_email("someone@example.com",
                 actor: ctx.page_admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.send_test_email("someone@example.com",
                 actor: ctx.admin,
                 tenant: ctx.other.id
               )
    end

    test "a site admin sends a test email from their own site, a master from any site", ctx do
      assert {:ok, %{to: "someone@example.com"}} =
               Runtime.send_test_email("someone@example.com",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert {:ok, %{to: "someone@example.com"}} =
               Runtime.master_send_test_email(ctx.other.id, "someone@example.com",
                 actor: ctx.master
               )
    end

    test "a test email names the site whose settings it goes out with", ctx do
      assert {:error, %Ash.Error.Invalid{errors: [%{field: :to, message: message}]}} =
               Runtime.master_send_test_email(nil, "someone@example.com", actor: ctx.master)

      assert message =~ "pick the site first"
    end

    test "a test email to what is not an address is refused with the reason", ctx do
      assert {:error, %Ash.Error.Invalid{errors: [%{field: :to}]}} =
               Runtime.send_test_email("not an address",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end

    test "a captcha test with none chosen says it did not pass, and is refused elsewhere", ctx do
      assert {:ok, %{passed: false, message: message}} =
               Runtime.test_captcha(nil, actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, ^message} = MishkaCmsCore.Captcha.test(ctx.site.id, nil, %{remote_ip: nil})

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.test_captcha(nil, actor: ctx.admin, tenant: ctx.other.id)

      assert {:ok, %{passed: false}} =
               Runtime.master_test_captcha(ctx.other.id, nil, actor: ctx.master)
    end
  end
end
