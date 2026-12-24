# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.MailTest do
  @moduledoc """
  `MishkaCmsCore.Mail`: one email, from the site it is for, through that site's own provider —
  the key sealed in Settings, no borrowing between sites, a master's email with the master site's
  settings, the plugin seams, the queue, and Resend
  answered by a `Req.Test` stub instead of the network.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory
  import Swoosh.TestAssertions

  @repo Application.compile_env!(:mishka_cms_core, :repo)
  use Oban.Testing, repo: @repo

  require Ash.Query

  alias MishkaCmsCore.Accounts.User.Senders.{SendMagicLinkEmail, SendPasswordResetEmail}
  alias MishkaCmsCore.Mail
  alias MishkaCmsCore.Mail.{Delivery, Provider}
  alias MishkaCmsCore.Mail.Workers.DeliverWorker
  alias MishkaCmsCore.Runtime.Idna
  alias MishkaCmsCore.Runtime.Setting
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}
  alias MishkaCmsCore.Settings
  alias MishkaInstaller.Event.{Event, EventHandler}

  @key "mailer.resend.api_key"

  defmodule ResendStub do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "mail:deliver:before"

    @impl true
    def call(%{email: email} = data),
      do:
        {:reply,
         %{
           data
           | email: Swoosh.Email.put_private(email, :client_options, plug: {Req.Test, __MODULE__})
         }}
  end

  defmodule Suppress do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "mail:deliver:before"

    @impl true
    def call(data), do: {:reply, :halt, Map.put(data, :suppress, true)}
  end

  setup do
    snapshot = SettingsState.snapshot()
    Settings.load_definitions()

    site = create_site!(name: "acme", host: "acme.test", active: true)

    :ok =
      SiteState.save(%{
        id: site.id,
        name: site.name,
        host: site.host,
        priority: site.priority,
        active: site.active,
        master: site.master
      })

    on_exit(fn ->
      SettingsState.restore(snapshot)
      SiteState.delete(site.id)
    end)

    %{site: site}
  end

  defp register(module, event) do
    {:ok, _} =
      Event.write(%{name: module, event: event, extension: :mishka_installer, status: :started})

    :ok = EventHandler.do_compile(event, :start, false)

    on_exit(fn ->
      Event.unregister(:name, module, false)
      EventHandler.do_compile(event, :start, false)
    end)
  end

  defp use_req_client do
    previous = Application.get_env(:swoosh, :api_client)
    Application.put_env(:swoosh, :api_client, Swoosh.ApiClient.Req)
    on_exit(fn -> Application.put_env(:swoosh, :api_client, previous) end)
  end

  defp resend!(site_id, key) do
    {:ok, _} = Settings.put("mailer.provider", "resend", site_id: site_id)
    {:ok, _} = Settings.put(@key, key, site_id: site_id)
  end

  # The master site, `head.test`, in the table and the sites' cache.
  defp master_site! do
    site = create_site!(name: "head", host: "head.test", active: true, master: true)
    :ok = site |> Map.take([:id, :name, :host, :priority, :active, :master]) |> SiteState.save()
    site
  end

  defp email(site_id, to \\ "ada@example.com"),
    do: Mail.email(site_id, to: to, subject: "Hello", html: "<p>Hi</p>", text: "Hi")

  defp delivery!(id, site_id), do: Ash.get!(Delivery, id, authorize?: false, tenant: site_id)

  describe "a provider key in Settings" do
    test "is stored sealed, and only secret/2 opens it", %{site: site} do
      {:ok, _} = Settings.put(@key, "re_live_abcdef123456", site_id: site.id)

      row =
        Setting
        |> Ash.Query.filter(key == ^@key and site_id == ^site.id)
        |> Ash.read_one!(authorize?: false)

      refute inspect(row.value) =~ "re_live_abcdef123456"
      refute Settings.get_own(@key, nil, site.id) =~ "re_live"
      assert Settings.secret(@key, site.id) == "re_live_abcdef123456"
      assert Settings.secret_hint(@key, site.id) == "3456"
    end

    # The code under test is `config/config.exs`'s `:filter_parameters`, which only Phoenix reads.
    # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
    test "never reaches a request or event log" do
      params = %{"settings" => %{@key => "re_live_abcdef123456", "mailer.from" => "a@b.test"}}

      assert %{"settings" => %{@key => "[FILTERED]", "mailer.from" => "a@b.test"}} =
               Phoenix.Logger.filter_values(params)
    end

    test "is never borrowed: a site without its own reads none, whatever the master site holds",
         %{site: site} do
      master_site = master_site!()
      {:ok, _} = Settings.put(@key, "re_master_site_key_0001", site_id: master_site.id)

      assert Settings.secret(@key, master_site.id) == "re_master_site_key_0001"
      assert Settings.secret(@key, site.id) == nil
    end
  end

  describe "the registry" do
    test "lists the core's providers as plugins, with Resend's own settings on the Email tab" do
      ids = Enum.map(Provider.offered(), & &1.id())

      assert "resend" in ids
      assert "dev_mailbox" in ids

      keys = Enum.map(Settings.definitions("email"), & &1.key)
      assert ["mailer.provider", "mailer.from" | _] = keys
      assert @key in keys
      assert %{type: :secret, resolve: :own} = Settings.definition(@key)
    end
  end

  describe "deliver/2" do
    test "sends from the site's own sender and records it", %{site: site} do
      {:ok, _} = Settings.put("mailer.from", "hello@acme.test", site_id: site.id)
      {:ok, _} = Settings.put("mailer.from_name", "Acme", site_id: site.id)
      {:ok, _} = Settings.put("mailer.reply_to", "help@acme.test", site_id: site.id)

      assert {:ok, %Delivery{} = delivery} =
               Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      assert_email_sent(
        from: {"Acme", "hello@acme.test"},
        to: "ada@example.com",
        subject: "Hello",
        reply_to: "help@acme.test"
      )

      assert %{status: :sent, purpose: "welcome", recipient: "ada@example.com"} =
               delivery!(delivery.id, site.id)
    end

    test "turns each line break in the subject and the sender's name into a space", %{site: site} do
      {:ok, _} = Settings.put("mailer.from", "hello@acme.test", site_id: site.id)
      {:ok, _} = Settings.put("mailer.from_name", "Acme\r\nBcc: x@evil.test", site_id: site.id)

      written =
        Mail.email(site.id,
          to: "ada@example.com",
          subject: "Hi\r\nBcc: x@evil.test\nok",
          html: ""
        )

      assert written.subject == "Hi Bcc: x@evil.test ok"
      assert written.from == {"Acme Bcc: x@evil.test", "hello@acme.test"}
    end

    test "a site that set no address sends from its own domain, not the master site's", %{
      site: site
    } do
      {:ok, _} = Settings.put("mailer.from", "owner@head.test", site_id: master_site!().id)

      Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      assert_email_sent(fn email -> assert elem(email.from, 1) == "noreply@acme.test" end)
    end

    test "an unset sender shows empty, and a master's email comes from the master site's domain" do
      assert Settings.definition("mailer.from").default == ""

      master_site!()
      assert Mail.from_address(nil) == "noreply@head.test"
    end

    test "a site that chose no provider sends nothing, and says why", %{site: site} do
      {:ok, _} = Settings.put("mailer.provider", "none", site_id: site.id)

      assert {:error, :not_configured} =
               Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      refute_email_sent()

      assert [%{status: :not_configured, error: error}] =
               Ash.read!(Delivery, authorize?: false, tenant: site.id)

      assert error =~ "No email provider"
    end

    test "while the providers' plugins cannot run, a site sends nothing, and says why", %{
      site: site
    } do
      MishkaCmsCore.Test.EventCannotRun.stub!(Provider.event())

      assert {:error, :not_configured} =
               Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      refute_email_sent()

      assert [%{status: :not_configured, error: error}] =
               Ash.read!(Delivery, authorize?: false, tenant: site.id)

      assert error =~ "plugins are not loaded"
    end

    test "a site on Resend without its own key sends nothing, though the master site has one", %{
      site: site
    } do
      use_req_client()
      register(ResendStub, "mail:deliver:before")
      resend!(master_site!().id, "re_master_site_key_0001")
      {:ok, _} = Settings.put("mailer.provider", "resend", site_id: site.id)

      Req.Test.stub(ResendStub, fn _conn -> flunk("Resend was called without the site's key") end)

      assert {:error, :not_configured} =
               Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      assert [%{status: :not_configured, error: error}] =
               Ash.read!(Delivery, authorize?: false, tenant: site.id)

      assert error =~ "missing its key"
    end

    test "a plugin on mail:deliver:before can stop an email", %{site: site} do
      register(Suppress, "mail:deliver:before")

      assert {:ok, :suppressed} =
               Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      refute_email_sent()
      assert [] = Ash.read!(Delivery, authorize?: false, tenant: site.id)
    end
  end

  describe "a master's email" do
    setup do
      %{head: master_site!()}
    end

    test "a sign-in link, a reset and a test go out with the master site's provider, key and sender",
         %{head: head} do
      master = create_user!()
      use_req_client()
      register(ResendStub, "mail:deliver:before")
      resend!(head.id, "re_master_site_key_0001")
      {:ok, _} = Settings.put("mailer.from", "hello@head.test", site_id: head.id)
      {:ok, _} = Settings.put("mailer.from_name", "Head", site_id: head.id)
      {:ok, _} = Settings.put("mailer.reply_to", "help@head.test", site_id: head.id)
      test = self()

      Req.Test.stub(ResendStub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)

        send(test, {:sent, Plug.Conn.get_req_header(conn, "authorization"), JSON.decode!(body)})
        Req.Test.json(conn, %{"id" => "msg_master"})
      end)

      for {purpose, sent} <- [
            {"magic_link", fn -> SendMagicLinkEmail.send(master, "link-token", []) end},
            {"password_reset", fn -> SendPasswordResetEmail.send(master, "reset-token", []) end},
            {"test", fn -> Mail.send_test(head.id, to_string(master.email), actor: master) end}
          ] do
        sent.()

        assert_received {:sent, ["Bearer re_master_site_key_0001"], email}, purpose
        assert email["from"] =~ "hello@head.test"
        assert email["from"] =~ "Head"
        assert email |> Map.get("reply_to") |> List.wrap() == ["help@head.test"]

        assert [%{status: :sent, provider: "resend", site_id: nil}] =
                 Delivery
                 |> Ash.Query.filter(
                   purpose == ^purpose and recipient == ^to_string(master.email)
                 )
                 |> Ash.read!(authorize?: false)
      end
    end

    test "reads nothing an earlier version stored in Global, which loading the settings keeps", %{
      site: site
    } do
      stored = %{
        "mailer.provider" => "resend",
        "mailer.from" => "owner@global.test",
        "mailer.from_name" => "Global sender",
        "mailer.reply_to" => "reply@global.test",
        @key => "re_global_key_0001"
      }

      for {key, value} <- stored, do: {:ok, _} = Settings.put(key, value, site_id: nil)
      Settings.load_definitions()

      for site_id <- [nil, site.id] do
        sent = email(site_id)
        assert {:ok, delivery} = Mail.deliver(sent, site_id: site_id, purpose: "welcome")

        assert %{provider: "dev_mailbox"} = delivery!(delivery.id, site_id)
        refute inspect({sent.from, sent.reply_to}) =~ ~r/global/i
      end

      kept =
        Setting
        |> Ash.Query.filter(is_nil(site_id) and key in ^Map.keys(stored))
        |> Ash.read!(authorize?: false)

      assert Enum.sort(Enum.map(kept, & &1.key)) == stored |> Map.keys() |> Enum.sort()
      assert Settings.open(Enum.find(kept, &(&1.key == @key)).value["value"]) == stored[@key]
    end

    test "is not sent while the master site has no provider, and its row says why", %{head: head} do
      {:ok, _} = Settings.put("mailer.provider", "none", site_id: head.id)

      assert {:error, :not_configured} =
               Mail.deliver(email(nil), site_id: nil, purpose: "password_reset")

      refute_email_sent()
      refute Mail.configured?(nil)
      assert Mail.not_sending(nil) == "No email provider is chosen."

      assert [%{status: :not_configured, error: error}] =
               Delivery |> Ash.Query.filter(is_nil(site_id)) |> Ash.read!(authorize?: false)

      assert error =~ "No email provider"
    end

    test "is a master's to read: the master site's admins see neither it nor a test sent there",
         %{head: head} do
      admin = create_user_with_permissions!(["admin:dashboard:setting"], site_id: head.id)
      master = create_user_with_permissions!(["admin:dashboard:setting"])

      {:ok, link} = Mail.deliver(email(nil), site_id: nil, purpose: "magic_link")
      {:ok, _id} = Mail.send_test(head.id, "boss@example.com", actor: master)
      {:ok, own} = Mail.deliver(email(head.id), site_id: head.id, purpose: "welcome")

      for tenant <- [head.id, nil] do
        theirs = Ash.read!(Delivery, action: :history, actor: admin, tenant: tenant)
        assert own.id in Enum.map(theirs, & &1.id)
        assert Enum.all?(theirs, &(&1.site_id == head.id))
        refute Enum.any?(theirs, &(&1.recipient == "boss@example.com"))
      end

      every = Ash.read!(Delivery, action: :history, actor: master)
      assert link.id in Enum.map(every, & &1.id)
      assert Enum.any?(every, &(&1.purpose == "test" and &1.recipient == "boss@example.com"))
    end

    test "is named for the master site in the history, marked as the masters'", %{head: head} do
      {:ok, link} = Mail.deliver(email(nil), site_id: nil, purpose: "magic_link")
      {:ok, own} = Mail.deliver(email(head.id), site_id: head.id, purpose: "welcome")

      site =
        MishkaGervaz.Table.Web.State.init("mail-history", Delivery, %{
          id: "mail-history",
          site_id: nil,
          role: :admin
        })
        |> Map.fetch!(:static)
        |> Map.fetch!(:columns)
        |> Enum.find(&(Map.get(&1, :name) == :site))

      drawn = fn row ->
        row
        |> Ash.load!(:site, authorize?: false)
        |> site.render.()
        |> Phoenix.LiveViewTest.rendered_to_string()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        |> String.replace(["\u2068", "\u2069"], "")
        |> String.trim()
      end

      assert drawn.(link) == "head (masters)"
      assert drawn.(own) == "head"
    end
  end

  describe "the sender's address" do
    defp cached_site!(fields) do
      id = Ecto.UUID.generate()

      base = %{id: id, name: "s-#{id}", host: "api-#{id}.example.com", priority: 0, active: true}
      :ok = SiteState.save(Map.merge(base, fields))

      on_exit(fn -> SiteState.delete(id) end)
      id
    end

    test "noreply@ takes the frontend domain's host alone, with no scheme or port" do
      for domain <- [
            "app.example.com:3000",
            "https://app.example.com:8443",
            "HTTPS://App.Example.com",
            "app.example.com"
          ] do
        site_id = cached_site!(%{frontend_domain: domain})
        assert Mail.from_address(site_id) == "noreply@app.example.com", domain
      end
    end

    test "noreply@ takes an international domain in its ACE form" do
      for domain <- ["xn--bcher-kva.de", "https://bücher.de:8443"] do
        site_id = cached_site!(%{frontend_domain: domain})
        assert Mail.from_address(site_id) == "noreply@xn--bcher-kva.de", domain
      end
    end

    test "noreply@ an IP address or a dotless host is a .test name, as the installer offers" do
      assert "127.0.0.1" |> then(&cached_site!(%{host: &1})) |> Mail.from_address() ==
               "noreply@localhost.test"

      assert "intranet" |> then(&cached_site!(%{host: &1})) |> Mail.from_address() ==
               "noreply@intranet.test"
    end

    test "mailer.from and mailer.reply_to are checked when saved and stored in ACE form" do
      for key <- ["mailer.from", "mailer.reply_to"] do
        definition = Settings.definition(key)

        assert Settings.cast(definition, "info@BÜCHER.de") == {:ok, "info@xn--bcher-kva.de"}
        assert Settings.cast(definition, "") == {:ok, ""}

        for {bad, reason} <- [
              {"info@xn--zz.com", :punycode_invalid},
              {"müller@bücher.de", :local_part},
              {"info", :no_at}
            ] do
          assert Settings.cast(definition, bad) == {:error, Idna.message(reason)}, "#{key} #{bad}"
        end

        assert {:error, sentence} = Settings.cast(definition, "info@example")
        assert MishkaGervaz.Errors.sentence?(sentence)
      end
    end
  end

  describe "Resend" do
    setup %{site: site} do
      use_req_client()
      register(ResendStub, "mail:deliver:before")
      resend!(site.id, "re_site_key_abcdef1234")
      :ok
    end

    test "posts with the site's key and the idempotency key, and keeps the message id", %{
      site: site
    } do
      Req.Test.stub(ResendStub, fn conn ->
        assert Plug.Conn.get_req_header(conn, "authorization") == [
                 "Bearer re_site_key_abcdef1234"
               ]

        assert Plug.Conn.get_req_header(conn, "idempotency-key") == ["password_reset/abc"]
        Req.Test.json(conn, %{"id" => "msg_0001"})
      end)

      assert {:ok, delivery} =
               Mail.deliver(email(site.id),
                 site_id: site.id,
                 purpose: "password_reset",
                 idempotency_key: "password_reset/abc"
               )

      assert %{status: :sent, provider: "resend", message_id: "msg_0001"} =
               delivery!(delivery.id, site.id)
    end

    test "records what Resend refused, in its own words", %{site: site} do
      Req.Test.stub(ResendStub, fn conn ->
        conn
        |> Plug.Conn.put_status(403)
        |> Req.Test.json(%{
          "statusCode" => 403,
          "name" => "validation_error",
          "message" => "The acme.test domain is not verified."
        })
      end)

      {:ok, delivery} = Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      assert %{status: :failed, error: "403: The acme.test domain is not verified."} =
               delivery!(delivery.id, site.id)
    end

    test "a test email goes to any address and is recorded", %{site: site} do
      Req.Test.stub(ResendStub, fn conn -> Req.Test.json(conn, %{"id" => "msg_test"}) end)

      admin = create_user!(site_id: site.id)

      assert {:ok, "msg_test"} = Mail.send_test(site.id, "delivered@resend.dev", actor: admin)
      assert {:error, "That is not an email address."} = Mail.send_test(site.id, "nobody")

      assert {:error, "That is not an email address."} =
               Mail.send_test(site.id, "nobody@xn--zz.com")

      assert [%{purpose: "test", status: :sent, recipient: "delivered@resend.dev"} = sent] =
               Delivery
               |> Ash.Query.filter(purpose == "test")
               |> Ash.read!(authorize?: false, tenant: site.id)

      assert sent.user_id == admin.id
    end

    test "a test email to an international domain goes to its ACE form", %{site: site} do
      Req.Test.stub(ResendStub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert %{"to" => ["ada@xn--bcher-kva.de"]} = JSON.decode!(body)
        Req.Test.json(conn, %{"id" => "msg_idn"})
      end)

      assert {:ok, "msg_idn"} = Mail.send_test(site.id, "ada@Bücher.de")

      assert [%{recipient: "ada@xn--bcher-kva.de"}] =
               Delivery
               |> Ash.Query.filter(purpose == "test")
               |> Ash.read!(authorize?: false, tenant: site.id)
    end

    # A MAIL IS NOT A PAGE: its subject and its plain text carry no bidi isolates around the site's
    # name, the HTML part keeps them for a right-to-left name in a left-to-right sentence.
    test "a test email's subject and plain text name the site with no bidi marks", %{site: site} do
      {:ok, _} = Settings.put("site.title", "متجر أكمي", site_id: site.id)
      me = self()

      Req.Test.stub(ResendStub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(me, {:posted, Jason.decode!(body)})
        Req.Test.json(conn, %{"id" => "msg_test"})
      end)

      MishkaCmsCore.Runtime.Languages.speak("en")
      assert {:ok, "msg_test"} = Mail.send_test(site.id, "delivered@resend.dev")
      assert_received {:posted, %{"subject" => subject, "text" => text, "html" => html}}

      assert subject == "Test email from متجر أكمي"
      assert text =~ "This is a test email from متجر أكمي. If you can read it"
      refute subject <> text =~ ~r/[\x{2066}-\x{2069}]/u
      assert html =~ "This is a test email from \u2068متجر أكمي\u2069."
    end

    test "retry?/1 retries what may pass later and nothing else" do
      resend = MishkaCmsCore.Mail.Providers.Resend

      assert resend.retry?({429, %{"name" => "rate_limit_exceeded"}})
      assert resend.retry?({503, %{"name" => "service_unavailable"}})
      assert resend.retry?({409, %{"name" => "concurrent_idempotent_requests"}})
      assert resend.retry?(%Req.TransportError{reason: :timeout})
      refute resend.retry?({429, %{"name" => "daily_quota_exceeded"}})
      refute resend.retry?({403, %{"name" => "validation_error"}})
      refute resend.retry?({401, %{"name" => "restricted_api_key"}})
    end
  end

  describe "the queue" do
    setup %{site: site} do
      Application.put_env(:mishka_cms_core, :env_test?, false)
      on_exit(fn -> Application.put_env(:mishka_cms_core, :env_test?, true) end)
      %{site: site}
    end

    test "a job carries the email sealed and no key, and sends it when it runs", %{site: site} do
      link = "https://acme.test/auth/password-reset/secret-token/"

      email =
        Mail.email(site.id, to: "ada@example.com", subject: "Reset", html: link, text: link)

      assert {:ok, delivery} = Mail.deliver(email, site_id: site.id, purpose: "password_reset")
      refute_email_sent()

      assert [job] = all_enqueued(worker: DeliverWorker)
      refute inspect(job.args) =~ "secret-token"
      assert job.args["delivery_id"] == delivery.id

      assert :ok = perform_job(DeliverWorker, job.args)
      assert_email_sent(subject: "Reset")
      assert %{status: :sent, attempts: 1} = delivery!(delivery.id, site.id)
    end

    test "a failure Resend may get past is retried, then the last attempt fails the delivery", %{
      site: site
    } do
      use_req_client()
      register(ResendStub, "mail:deliver:before")
      resend!(site.id, "re_site_key_abcdef1234")

      Req.Test.stub(ResendStub, fn conn ->
        conn |> Plug.Conn.put_status(503) |> Req.Test.json(%{"name" => "service_unavailable"})
      end)

      {:ok, delivery} = Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")
      [job] = all_enqueued(worker: DeliverWorker)

      assert {:error, _retry} = perform_job(DeliverWorker, job.args, attempt: 1)
      assert %{status: :queued, attempts: 1} = delivery!(delivery.id, site.id)

      assert {:cancel, _given_up} = perform_job(DeliverWorker, job.args, attempt: 5)
      assert %{status: :failed} = delivery!(delivery.id, site.id)
    end
  end

  describe "the history" do
    test "a site's admin reads its own site's emails, a master every site's", %{site: site} do
      other = create_site!(name: "other", host: "other.test", active: true)
      Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")
      Mail.deliver(email(other.id), site_id: other.id, purpose: "welcome")

      admin = create_user_with_permissions!(["admin:dashboard:setting"], site_id: site.id)
      master = create_user_with_permissions!(["admin:dashboard:setting"])
      nobody = create_user!(site_id: site.id)

      theirs = Ash.read!(Delivery, action: :history, actor: admin, tenant: site.id)
      assert Enum.any?(theirs, &(&1.purpose == "welcome"))
      assert Enum.all?(theirs, &(&1.site_id == site.id))

      every = Ash.read!(Delivery, action: :history, actor: master)
      assert Enum.any?(every, &(&1.site_id == other.id))
      assert Enum.any?(every, &(&1.site_id == site.id))

      assert {:error, _forbidden} =
               Ash.read(Delivery, action: :history, actor: nobody, tenant: site.id)
    end

    test "a site's next email deletes what is older than mailer.history_days", %{site: site} do
      {:ok, old} = Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")

      @repo.query!(
        "UPDATE cms_mail_deliveries SET inserted_at = now() - interval '40 days' WHERE id = $1",
        [Ecto.UUID.dump!(old.id)]
      )

      Application.put_env(:mishka_cms_core, :env_test?, false)
      on_exit(fn -> Application.put_env(:mishka_cms_core, :env_test?, true) end)

      {:ok, new} = Mail.deliver(email(site.id), site_id: site.id, purpose: "welcome")
      [job] = all_enqueued(worker: DeliverWorker)
      assert :ok = perform_job(DeliverWorker, job.args)

      assert [%{id: id}] = Ash.read!(Delivery, authorize?: false, tenant: site.id)
      assert id == new.id
    end

    test "a failed email's error keeps its status cell wide enough to read" do
      status =
        MishkaGervaz.Table.Web.State.init("mail-history", Delivery, %{
          id: "mail-history",
          site_id: nil,
          role: :admin
        })
        |> Map.fetch!(:static)
        |> Map.fetch!(:columns)
        |> Enum.find(&(Map.get(&1, :source) == :status))

      failed =
        %{status: :failed, provider: "resend", error: "403: The domain is not verified."}
        |> status.render.()
        |> Phoenix.LiveViewTest.rendered_to_string()
        |> LazyHTML.from_fragment()

      assert [_error] =
               failed |> LazyHTML.query(~s(div[class~="min-w-[240px]"] p)) |> Enum.to_list()

      assert [_label] =
               failed |> LazyHTML.query(~s(div[class~="whitespace-nowrap"])) |> Enum.to_list()

      sent =
        %{status: :sent, provider: "resend", error: nil}
        |> status.render.()
        |> Phoenix.LiveViewTest.rendered_to_string()

      refute sent =~ "min-w-[240px]"
    end
  end
end
