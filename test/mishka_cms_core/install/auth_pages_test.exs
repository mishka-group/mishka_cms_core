# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# The sign-in page's handlers are called with a bare socket, and the socket they return is the contract.
# credo:disable-for-this-file Jump.CredoChecks.AvoidSocketAssignsInTest
defmodule MishkaCmsCore.Install.AuthPagesTest do
  @moduledoc """
  The sign-in content one site is given by `MishkaCmsCore.Install.StarterContent.ensure_auth!/1`:
  its rows, the layout and pages compiled from them, and the events those pages answer.

  The content is installed and compiled once, in `setup_all` (`module_sandbox/0`), and every test
  reads it or presses the compiled pages with users of its own. A test of what an install writes
  under other conditions, a held page, another language, a second site, is in
  `MishkaCmsCore.Install.AuthContentTest` and `MishkaCmsCore.Install.AuthContentGlobalStateTest`, on
  a site of its own.

  `async: false`: `SiteState`, the settings cache and the rate limit's application env are the
  node's.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.AuthContent
  import MishkaCmsCoreWeb.Test.AuthTestHelpers, only: [emailed_link: 2, link_token: 1]

  require Ash.Query

  alias MishkaCmsCore.Accounts.{AuthRateLimit, Token, User}
  alias MishkaCmsCore.Install.StarterContent
  alias MishkaCmsCore.Runtime.{Layout, Page, PageProvision}
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Compilers.LiveViewCompiler
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}
  alias MishkaCmsCore.Test.EventCannotRun
  alias MishkaCmsCoreWeb.ReturnTo

  @robots [%{"tag" => "meta", "attrs" => %{"name" => "robots"}, "content" => "noindex, nofollow"}]

  setup_all do
    context = module_sandbox()
    name = "authpages#{System.unique_integer([:positive])}"
    site = create_site!(name: name, host: "#{name}.test", active: true)
    cache!(site)

    report = StarterContent.ensure_auth!(site)
    layout = compiled!(auth_layout(site), site, "Layout")
    pages = Map.new(auth_pages(site), &{&1.path, compiled!(&1, site, "Page")})

    Map.merge(context, %{site: site, report: report, layout_module: layout, pages: pages})
  end

  describe "ensure_auth!/1" do
    test "writes the auth layout and one page per flow, and says so", %{
      site: site,
      report: report
    } do
      assert report.layouts == ["auth"]
      assert Enum.sort(report.pages) == Enum.sort(Map.keys(roles()))
      assert report.renamed_pages == []
      assert report.skipped_pages == []
      # The English words with plural forms (`Try again in %{count} seconds.`), as MF2 rows.
      assert report.translations == 2
      assert report.layout_id == auth_layout(site).id
    end

    test "every page carries its role, the auth layout, and stays out of every index", %{
      site: site,
      report: %{layout_id: layout_id}
    } do
      pages = auth_pages(site)
      assert length(pages) == map_size(roles())

      for page <- pages do
        role = Map.fetch!(roles(), page.path)

        assert page.extra["auth_role"] == role, page.path

        assert Map.get(page.extra, "visitors_only") ==
                 if(role in ~w(sign_out confirm_new_user), do: nil, else: true),
               page.path

        assert Map.get(page.extra, "signed_in_only") == if(role == "sign_out", do: true),
               page.path

        assert PageProvision.serves_all_languages?(page), page.path
        assert PageProvision.ours?(page, :mishka_cms_core), page.path
        assert page.layout_id == layout_id, page.path
        assert page.precompile, page.path
        assert page.active, page.path
        assert page.permissions == [], page.path
        assert page.section == "auth", page.path
        assert stringified(page.seo_tags) == @robots, page.path
      end
    end

    test "the layout is precompiled, unindexed, titles its pages, and shows the messages", %{
      site: site
    } do
      layout = auth_layout(site)

      assert layout.path == "/layouts/auth"
      assert layout.precompile

      assert stringified(layout.seo_tags) ==
               @robots ++
                 [
                   %{
                     "tag" => "title",
                     "attrs" => %{},
                     "content" => "{{page.title}} · {{site.name}}"
                   }
                 ]

      assert LiveViewCompiler.shows_messages?(layout)
    end

    # CODE A VISITOR NEVER SEES FAIL: the create compiles every page (`PageCodeCompiles`), the
    # `setup_all` compiled the layout and every page through the runtime, and they render here,
    # helpers and all.
    test "the layout and every page compile, and render with the assigns a request has", %{
      site: site,
      layout_module: layout_module,
      pages: pages
    } do
      html =
        %{flash: %{"info" => "Heads up", "success" => "Saved"}, page: %{language: "en"}}
        |> layout_module.render({:safe, ~s(<p id="inner">card</p>)})
        |> Phoenix.LiveViewTest.rendered_to_string()

      assert html =~ ~s(id="inner")
      assert html =~ ~s(id="auth-theme-dark")
      assert html =~ ~s(id="flash-info")
      assert html =~ ~s(id="flash-success")
      assert html =~ ~s(id="auth-quote-0")
      assert html =~ ~s(id="auth-quote-2")

      assert map_size(pages) == map_size(roles())

      for {path, module} <- pages do
        html = page_html(module, site, "en", %{"token" => "the-token"})

        refute html =~ "failed to render", path
      end
    end

    # A STORE'S BUYER SIGNS IN TO THE STORE: the frame and the sign-in page name the site, and the
    # product only where no site is assigned, as on the builder's canvas.
    test "the frame and the sign-in page are named after the site, not the CMS", %{
      site: site,
      layout_module: layout_module,
      pages: pages
    } do
      framed =
        %{flash: %{}, page: %{language: "en"}, current_site: site}
        |> layout_module.render({:safe, ""})
        |> Phoenix.LiveViewTest.rendered_to_string()

      assert framed =~ site.name
      refute framed =~ "MishkaCMS"

      canvas =
        %{flash: %{}, page: %{language: "en"}}
        |> layout_module.render({:safe, ""})
        |> Phoenix.LiveViewTest.rendered_to_string()

      assert canvas =~ "Mishka CMS"

      sign_in = page_html(pages["/:lang/auth"], site)

      assert sign_in =~ "New to #{site.name}?"
      refute sign_in =~ "MishkaCMS"
    end

    # WHAT A PRODUCTION INSTALL MAY NOT HAVE, and what the content security policy refuses.
    test "no sign-in markup needs the kit, an inline style or a script", %{site: site} do
      for record <- [auth_layout(site) | auth_pages(site)], source <- sources(record) do
        refute source =~ "chelekom-", record.path
        refute source =~ "<.input", record.path
        refute source =~ "style=", record.path
        refute source =~ "<script", record.path
      end
    end

    # ONE SIGN-IN PAGE FOR EVERY ACCOUNT: buyers and members sign in where the site's team does, so
    # it does not speak of managing the site.
    test "the sign-in page speaks to every account, not only the site's team", %{site: site} do
      sources = for record <- auth_pages(site), source <- sources(record), do: source

      assert Enum.any?(sources, &(&1 =~ ~s|t("Sign in to your account.")|))
      refute Enum.any?(sources, &(&1 =~ "manage your content"))
    end

    # NO ADDRESS ONLY THE OLD MARKETING PROJECT HAD. `/mish-*` pages exist on no installed site; the
    # footer's Docs and Support lead to Mishka's own site.
    test "no sign-in link leads to an address no site has", %{site: site} do
      for record <- [auth_layout(site) | auth_pages(site)], source <- sources(record) do
        refute source =~ "/mish-", record.path
      end

      template = auth_layout(site).template
      assert template =~ ~s(href="https://mishka.tools/cms/extensions/documentation")
      assert template =~ ~s(href="https://mishka.tools/hire-us")
    end

    # A SCREEN READER NAMES EVERY SUBMIT BY ITS IDLE LABEL, whichever of the busy and idle labels is
    # drawn; a form the LiveView submits is pressed only once it is connected, never before.
    test "every submit button has a name, and a LiveView form waits for its connection", %{
      site: site,
      pages: pages
    } do
      for {path, module} <- pages do
        html = page_html(module, site, "en", %{"token" => "t"})
        document = LazyHTML.from_fragment(html)

        for button <- document |> LazyHTML.query("button[type=submit]") |> Enum.to_list() do
          assert [name] = LazyHTML.attribute(button, "aria-label"), path
          assert String.trim(name) != "", path
        end

        for button <-
              document |> LazyHTML.query("form[phx-submit] button[type=submit]") |> Enum.to_list() do
          assert LazyHTML.attribute(button, "disabled") == [""], path
          assert [mounted] = LazyHTML.attribute(button, "phx-mounted"), path
          assert mounted =~ "remove_attr", path
          assert [_] = LazyHTML.attribute(button, "phx-connected"), path
          assert [_] = LazyHTML.attribute(button, "phx-disconnected"), path
        end
      end
    end

    # A MASTER ACCOUNT IS NEVER SELF-REGISTERED: the master sign-in has no tenant.
    test "the master sign-in offers no new account, a site's sign-in does", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth"]

      assert page_html(module, site) =~ ~s(id="auth-go-signup")
      refute page_html(module, site, "en", %{}, %{current_tenant: nil}) =~ "auth-go-signup"
      assert page_html(module, site, "en", %{}, %{current_site: nil}) =~ ~s(id="auth-go-signup")
    end

    # EDITABLE IN THE BUILDER, which reads a template through its own parser.
    test "the builder can read every sign-in template", %{site: site} do
      for record <- [auth_layout(site) | auth_pages(site)] do
        assert {:ok, _tree} = Tree.parse(record.template), record.path
      end
    end

    # A TOKEN THIS APPLICATION SIGNED IS CARRIED ON, into the links and the form action; a stranger's
    # string is dropped at the door.
    test "a verified return_to travels on, and any other is dropped", %{site: site, pages: pages} do
      module = pages["/:lang/auth"]
      token = ReturnTo.sign(MishkaCmsCore.TestEndpoint, "/en/members")

      carried = page_html(module, site, "en", %{"return_to" => token})
      query = URI.encode_query(%{"return_to" => token})

      assert carried =~ ~s(href="/auth/register?#{query}")
      assert carried =~ "sign_in?#{query}"

      dropped = page_html(module, site, "en", %{"return_to" => "https://evil.example"})

      refute dropped =~ "return_to"
    end

    test "a second run writes nothing", %{site: site} do
      before = {rows(Page, site), rows(Layout, site)}

      report = StarterContent.ensure_auth!(site)

      assert report.layouts == []
      assert report.pages == []
      assert report.renamed_pages == []
      assert report.translations == 0
      assert Enum.all?(report.skipped_pages, &PageProvision.answered?/1)
      assert {rows(Page, site), rows(Layout, site)} == before
    end
  end

  # THE LOGIC IS AUTHLIVE'S, run here against the compiled page itself with the socket a request has.
  describe "the events a sign-in page answers" do
    test "a wrong password says so, and signs nobody in", %{site: site, pages: pages} do
      user = user!(site)
      module = pages["/:lang/auth"]

      {:noreply, socket} =
        module.handle_event(
          "sign_in",
          %{"user" => %{"email" => to_string(user.email), "password" => "not-the-password"}},
          socket(site)
        )

      assert socket.assigns.message.title == "Invalid email or password"
      refute socket.redirected
    end

    test "the right password goes to the route that sets the session, return_to and all", %{
      site: site,
      pages: pages
    } do
      user = user!(site)
      module = pages["/:lang/auth"]
      token = ReturnTo.sign(MishkaCmsCore.TestEndpoint, "/en/members")

      {:noreply, socket} =
        module.handle_event(
          "sign_in",
          %{"user" => %{"email" => to_string(user.email), "password" => "Password123!"}},
          socket(site, %{"return_to" => token})
        )

      assert {:redirect, %{to: to}} = socket.redirected

      %URI{path: path, query: query} = URI.parse(to)

      assert path == "/api/auth/user/password/sign_in_with_token"
      assert %{"return_to" => ^token, "token" => signed} = URI.decode_query(query)
      assert {:ok, %{"sub" => subject}} = AshAuthentication.Jwt.peek(signed)
      assert subject == "user?id=#{user.id}"
    end

    test "a registration goes to the route that signs it in, return_to and all", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth/register"]
      token = ReturnTo.sign(MishkaCmsCore.TestEndpoint, "/en/members")

      typed = %{
        "email" => "returning#{System.unique_integer([:positive])}@example.com",
        "password" => "Abcdefg1!",
        "password_confirmation" => "Abcdefg1!"
      }

      {:noreply, socket} =
        module.handle_event("register", %{"user" => typed}, socket(site, %{"return_to" => token}))

      assert {:redirect, %{to: to}} = socket.redirected
      %URI{path: path, query: query} = URI.parse(to)

      assert path == "/api/auth/user/password/sign_in_with_token"
      assert %{"return_to" => ^token} = URI.decode_query(query)
    end

    test "a registration on a site that closed sign-in is made, and says that sign-in is closed",
         %{
           site: site,
           pages: pages
         } do
      module = pages["/:lang/auth/register"]
      close_sign_in(site)
      email = "closed#{System.unique_integer([:positive])}@example.com"
      register = &module.handle_event("register", %{"user" => &1}, socket(site))

      typed = %{
        "email" => email,
        "password" => "Abcdefg1!",
        "password_confirmation" => "Abcdefg1!"
      }

      {:noreply, socket} = register.(typed)

      assert {:live, :redirect, %{to: to}} = socket.redirected
      assert URI.parse(to).path =~ ~r{/auth$}
      assert socket.assigns.flash["info"] =~ "Your account has been made"
      assert socket.assigns.flash["info"] =~ "switched off"

      assert %User{} =
               user =
               User
               |> Ash.Query.filter(email == ^email)
               |> Ash.read_one!(tenant: site.id, authorize?: false)

      # The sign-in token made with the account is revoked, as nobody is handed it.
      subject = "user?id=#{user.id}"
      tokens = Token |> Ash.Query.filter(subject == ^subject) |> Ash.read!(authorize?: false)
      assert "revocation" in Enum.map(tokens, & &1.purpose)
      refute "sign_in" in Enum.map(tokens, & &1.purpose)

      # An address that has an account already is told what it always was, closed or not.
      {:noreply, again} = register.(typed)
      refute again.redirected
      assert again.assigns.message.title == "Could not create your account"
    end

    test "a registration signs in whom a site that closed sign-in still allows", %{
      site: site,
      pages: pages
    } do
      email = "allowed#{System.unique_integer([:positive])}@example.com"
      close_sign_in(site)
      {:ok, _} = MishkaCmsCore.Settings.put("auth.allowed_emails", [email], site_id: site.id)

      typed = %{
        "email" => email,
        "password" => "Abcdefg1!",
        "password_confirmation" => "Abcdefg1!"
      }

      {:noreply, socket} =
        pages["/:lang/auth/register"].handle_event("register", %{"user" => typed}, socket(site))

      assert {:redirect, %{to: to}} = socket.redirected
      assert to =~ "sign_in_with_token"
    end

    test "a sign-in refused for its rate says how long to wait while auth:live:rate_limited cannot run",
         %{site: site, pages: pages} do
      one_try!()
      EventCannotRun.stub!("auth:live:rate_limited")
      user = user!(site)
      module = pages["/:lang/auth"]
      params = %{"user" => %{"email" => to_string(user.email), "password" => "not-the-password"}}

      {:noreply, _first} = module.handle_event("sign_in", params, socket(site))
      {:noreply, socket} = module.handle_event("sign_in", params, socket(site))

      assert socket.assigns.message.id == "auth-rate-limited"
      refute socket.redirected
    end

    test "too many codes say how long to wait after a sign-in link as after the password", %{
      site: site,
      pages: pages
    } do
      user = site |> user!() |> with_authenticator!()
      steps = code_steps(site, user)
      [_after_password, after_link] = code_steps(site, user)
      one_try!()

      # A right code starts the count again, so a wrong one is the account's one try. It is sent by
      # another visitor and with no password, which counts as a try to sign in of its own.
      assert %{title: "That code did not match"} =
               refused_code(pages, after_link, %{"totp_code" => "000000"})

      for socket <- steps do
        message = refused_code(pages, socket, %{"totp_code" => "000000"})
        assert %{id: "auth-rate-limited", title: "Too many authenticator codes"} = message
        assert message.text =~ "Try again in"
      end
    end

    test "a wrong recovery code is not told to use the authenticator app", %{
      site: site,
      pages: pages
    } do
      user = site |> user!() |> with_authenticator!()

      for socket <- code_steps(site, user) do
        assert %{title: "That code did not match"} =
                 refused_code(pages, socket, %{"totp_code" => "000000"})

        assert refused_code(
                 pages,
                 Phoenix.Component.assign(socket, :recovery?, true),
                 %{"recovery_code" => "AAAAA-AAAAA"}
               ) == %{
                 id: "auth-second-factor-invalid",
                 title: "That recovery code did not match",
                 text: "It was mistyped or used already. Each code works once."
               }
      end
    end

    test "a rate refusal says how long to wait in AuthRateLimit's own words", %{
      pages: pages,
      site: site
    } do
      module = pages["/:lang/auth"]
      :ok = MishkaCmsCore.Runtime.Languages.speak("en")
      :ok = MishkaCmsCore.Runtime.Translations.put_site(site.id)
      _cached = :sys.get_state(MishkaCmsCore.Runtime.States.TranslationsState)

      for seconds <- [1, 2, 59, 60, 61, 90, 3600],
          {action, key} <- [
            sign_in: :ip,
            reset_request: :ip,
            magic_link: :account,
            reset_request: :cooldown,
            magic_link: :cooldown
          ] do
        limited = %{action: action, key: key, retry_after: seconds}

        assert module.rate_limit_message(limited) ==
                 limited |> AuthRateLimit.describe() |> Map.put(:id, "auth-rate-limited")
      end
    end

    test "a sent sign-in link holds its resend for the cooldown, counted down by the server", %{
      site: site,
      pages: pages
    } do
      previous = Application.fetch_env(:mishka_cms_core, AuthRateLimit)
      Application.delete_env(:mishka_cms_core, AuthRateLimit)
      snapshot = SettingsState.snapshot()

      on_exit(fn ->
        with {:ok, env} <- previous, do: Application.put_env(:mishka_cms_core, AuthRateLimit, env)
        SettingsState.restore(snapshot)
      end)

      SettingsState.put(nil, "security.magic_link_per_ip", %{"value" => 1_000_000})
      module = pages["/:lang/auth/magic-link"]
      email = "wait-#{System.unique_integer([:positive])}@example.com"

      {:noreply, socket} =
        module.handle_event("request_magic_link", %{"user" => %{"email" => email}}, socket(site))

      assert %{email: ^email, wait: wait, tick: tick} = socket.assigns.sent
      assert wait in 55..60

      html = page_html(module, site, "en", %{}, %{sent: socket.assigns.sent})
      button = html |> LazyHTML.from_fragment() |> LazyHTML.query("#auth-resend-link")

      assert LazyHTML.attribute(button, "disabled") == [""]
      assert LazyHTML.attribute(button, "phx-disable-with") == ["Sending…"]
      assert LazyHTML.text(button) =~ "Send again in #{wait} s"

      {:noreply, counted} = module.handle_info({:auth_resend_tick, tick}, socket)
      assert %{wait: left, tick: next} = counted.assigns.sent
      assert left <= wait and next != tick

      {:noreply, stale} = module.handle_info({:auth_resend_tick, tick}, counted)
      assert stale.assigns.sent == counted.assigns.sent

      # ASKING AGAIN INSIDE THE COOLDOWN is answered with the same panel and its one countdown, and
      # a refusal shown before it goes.
      earlier = Phoenix.Component.assign(counted, :message, %{title: "Earlier", text: "Refusal"})

      {:noreply, socket} =
        module.handle_event("resend_magic_link", %{"email" => email}, earlier)

      assert socket.assigns.message == nil
      assert %{email: ^email, wait: again} = socket.assigns.sent
      assert again in 1..60

      html = page_html(module, site, "en", %{}, %{sent: socket.assigns.sent})

      refute html =~ "Try again in"
      refute socket.assigns.sent.text =~ "on its way"
      assert socket.assigns.sent.text =~ "no new one was sent"
      assert length(Regex.scan(~r/Send again in \d+ s/, html)) == 1

      ready = Map.put(socket.assigns.sent, :wait, 0)
      html = page_html(module, site, "en", %{}, %{sent: ready})
      button = html |> LazyHTML.from_fragment() |> LazyHTML.query("#auth-resend-link")

      assert LazyHTML.attribute(button, "disabled") == []
      assert LazyHTML.text(button) =~ "Resend link"
    end

    test "a reset request answers the same whether or not the account exists", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth/forgot-password"]

      {:noreply, socket} =
        module.handle_event(
          "request_reset",
          %{"user" => %{"email" => "nobody@example.com"}},
          socket(site)
        )

      assert socket.assigns.sent == %{
               email: "nobody@example.com",
               text: "If an account exists for that email, a reset link is on its way."
             }

      assert socket.assigns.reset_form == nil
    end

    test "the register form scores the password as it is typed, and the eye shows both", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth/register"]

      typed = %{
        "email" => "new@example.com",
        "password" => "Abcdefg1!",
        "password_confirmation" => "Abcdefg1!"
      }

      {:noreply, socket} =
        module.handle_event("validate_register", %{"user" => typed}, socket(site))

      assert module.password_score(socket.assigns.register_form) == 4
      assert module.confirm_state(socket.assigns.register_form).matched?

      {:noreply, socket} = module.handle_event("toggle_register_password", %{}, socket)

      assert socket.assigns.reg_pw_visible
    end

    # THE SET-A-PASSWORD PAGE POSTS THE LINK'S `return_to` ON: the reset route it posts to is where
    # the visitor is signed in and sent to it.
    test "the set-a-password form posts to the reset route with the link's return_to", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth/password-reset/:token"]
      token = ReturnTo.sign(MishkaCmsCore.TestEndpoint, "/library", max_age: 86_400)

      carried =
        page_html(module, site, "en", %{"token" => "the-reset-token", "return_to" => token})

      assert carried =~ ~s(id="auth-new-password-form")
      assert carried =~ ~s(value="the-reset-token")

      assert carried =~
               "/api/auth/user/password/reset?#{URI.encode_query(%{"return_to" => token})}"

      dropped =
        page_html(module, site, "en", %{"token" => "t", "return_to" => "//evil.example"})

      refute dropped =~ "return_to"
    end

    # THE OTHER EMAILED LINKS' PAGES DO THE SAME: each posts its token to its strategy's route with
    # the link's `return_to`, and a stranger's string is dropped.
    test "the sign-in link and confirmation pages post their token with the link's return_to", %{
      site: site,
      pages: pages
    } do
      token = ReturnTo.sign(MishkaCmsCore.TestEndpoint, "/buy/x", max_age: 86_400)
      query = URI.encode_query(%{"return_to" => token})

      for {path, route, field} <- [
            {"/:lang/auth/magic-link/:token", "/api/auth/user/magic_link", "user[token]"},
            {"/:lang/auth/confirm-new-user/:token", "/api/auth/user/confirm_new_user",
             "user[confirm]"}
          ] do
        module = pages[path]

        carried = page_html(module, site, "en", %{"token" => "emailed", "return_to" => token})

        assert carried =~ ~s(action="#{route}?#{query}"), path
        assert carried =~ ~s(name="#{field}" value="emailed"), path
        assert carried =~ ~s(name="_csrf_token"), path

        dropped =
          page_html(module, site, "en", %{"token" => "emailed", "return_to" => "//evil.example"})

        assert dropped =~ ~s(action="#{route}"), path
      end
    end

    # ONLY WHERE THE FLAG PICKED THE MASTERS' ACCOUNTS, which leaves the page without a tenant: a
    # page of any other site has one, and never sends the flag on.
    test "the token pages and the way back to sign in stay with the masters' accounts", %{
      site: site,
      pages: pages
    } do
      query = %{"token" => "emailed", "master_user" => "true"}

      for {path, route} <- [
            {"/:lang/auth/magic-link/:token", "/api/auth/user/magic_link"},
            {"/:lang/auth/confirm-new-user/:token", "/api/auth/user/confirm_new_user"},
            {"/:lang/auth/password-reset/:token", "/api/auth/user/password/reset"}
          ] do
        masters = page_html(pages[path], site, "en", query, %{current_tenant: nil})
        assert masters =~ ~s(action="#{route}?master_user=true"), path
        assert masters =~ ~s(href="/auth?master_user=true"), path

        refute page_html(pages[path], site, "en", query) =~ "master_user", path
      end
    end

    test "a sign-in link's code step signs a master in as a master", %{site: site, pages: pages} do
      master = create_user!(email: "coded#{System.unique_integer([:positive])}@example.com")
      {:ok, pending} = MishkaCmsCore.Accounts.SecondFactor.Pending.token(master)
      query = %{"second_step" => pending, "master_user" => "true"}

      html = page_html(pages["/:lang/auth"], site, "en", query, %{current_tenant: nil})
      assert html =~ ~s(id="auth-second-factor-form")
      assert html =~ ~s(href="/auth?master_user=true")

      {:noreply, socket} =
        pages["/:lang/auth"].handle_event(
          "sign_in",
          %{"user" => %{"totp_code" => "123456"}},
          socket(site, query, nil)
        )

      {:redirect, %{to: to}} = socket.redirected

      assert %URI{path: "/api/auth/user/password/sign_in_with_token", query: carried} =
               URI.parse(to)

      assert %{"master_user" => "true", "token" => _token} = URI.decode_query(carried)
    end

    # A REQUEST'S EMAIL LINKS BACK: the form a request is sent with carries the verified path in its
    # context, where the sender reads it (`MishkaCmsCore.Accounts.Helper.requested_return_to/1`).
    test "a request form carries the verified return_to's path, and nothing else", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth/magic-link"]
      token = ReturnTo.sign(MishkaCmsCore.TestEndpoint, "/buy/x")

      context = fn query ->
        socket(site, query).assigns
        |> module.magic_form()
        |> Map.fetch!(:source)
        |> Map.fetch!(:source)
        |> Map.fetch!(:context)
      end

      assert context.(%{"return_to" => token}).return_to == "/buy/x"
      assert context.(%{"return_to" => "/buy/x"}).return_to == nil
      assert context.(%{}).return_to == nil
    end

    test "the set-a-password form posts only once the two passwords match", %{
      site: site,
      pages: pages
    } do
      reset_token = site |> user!() |> emailed_link(:password_reset) |> link_token()
      module = pages["/:lang/auth/password-reset/:token"]
      typed = %{"reset_token" => reset_token, "password" => "Abcdefg1!"}

      {:noreply, refused} =
        module.handle_event(
          "set_password",
          %{"user" => Map.put(typed, "password_confirmation", "Abcdefg1?")},
          socket(site, %{"token" => reset_token})
        )

      refute refused.assigns.trigger_action

      assert "The passwords do not match." in Enum.map(
               refused.assigns.new_password_form[:password_confirmation].errors,
               &elem(&1, 0)
             )

      {:noreply, posted} =
        module.handle_event(
          "set_password",
          %{"user" => Map.put(typed, "password_confirmation", "Abcdefg1!")},
          socket(site, %{"token" => reset_token})
        )

      assert posted.assigns.trigger_action
    end

    test "two passwords that differ are refused in a sentence", %{site: site, pages: pages} do
      module = pages["/:lang/auth/register"]

      typed = %{
        "email" => "differ@example.com",
        "password" => "Abcdefg1!",
        "password_confirmation" => "Abcdefg1?"
      }

      {:noreply, socket} = module.handle_event("register", %{"user" => typed}, socket(site))

      messages =
        Enum.map(socket.assigns.register_form[:password_confirmation].errors, &elem(&1, 0))

      assert "The passwords do not match." in messages
      refute socket.redirected

      html = page_html(module, site, "en", %{}, %{register_form: socket.assigns.register_form})
      document = LazyHTML.from_fragment(html)

      assert length(
               Regex.scan(~r/The passwords do not match\.|Passwords don't match yet\./, html)
             ) ==
               1

      for id <- ~w(#auth-reg-pw #auth-reg-pw2) do
        input = LazyHTML.query(document, id)

        assert LazyHTML.attribute(input, "value") == [], id
        assert LazyHTML.attribute(input, "phx-patch-focused") == [""], id
      end
    end

    # A FIELD EMPTIED BY A REFUSAL HAS FAILED NOTHING: the rules wait, neutral, for a password.
    test "an emptied password shows the rules neutral, a typed one marks each", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth/register"]

      typed = %{
        "email" => "emptied@example.com",
        "password" => "Abcdefg1!",
        "password_confirmation" => "Abcdefg1?"
      }

      {:noreply, socket} = module.handle_event("register", %{"user" => typed}, socket(site))
      html = page_html(module, site, "en", %{}, %{register_form: socket.assigns.register_form})
      document = LazyHTML.from_fragment(html)

      assert document |> LazyHTML.query("#auth-reg-strength") |> Enum.count() == 0
      refute html =~ "Too short"
      assert rule_states(document) == ~w(neutral hint hint hint)

      {:noreply, socket} =
        module.handle_event(
          "validate_register",
          %{"user" => %{typed | "password" => "abc", "password_confirmation" => ""}},
          socket(site)
        )

      html = page_html(module, site, "en", %{}, %{register_form: socket.assigns.register_form})
      document = LazyHTML.from_fragment(html)

      assert document |> LazyHTML.query("#auth-reg-strength") |> LazyHTML.text() =~ "Too short"
      assert rule_states(document) == ~w(unmet hint hint hint)
    end

    # THE SERVER ASKS ONLY FOR EIGHT CHARACTERS: the rest are hints that make it stronger, never a
    # rule the password fails, and a short password is too short whatever else it holds.
    test "the length is the one rule, and the other marks are hints", %{site: site, pages: pages} do
      module = pages["/:lang/auth/register"]

      typing = fn password ->
        typed = %{"email" => "hint@example.com", "password" => password}

        {:noreply, socket} =
          module.handle_event("validate_register", %{"user" => typed}, socket(site))

        html = page_html(module, site, "en", %{}, %{register_form: socket.assigns.register_form})
        {module.password_score(socket.assigns.register_form), LazyHTML.from_fragment(html)}
      end

      {score, document} = typing.("abcdefgh")
      assert score == 1
      assert rule_states(document) == ~w(met hint hint hint)
      refute document |> LazyHTML.query("#auth-reg-strength") |> LazyHTML.text() =~ "Too short"
      assert document |> LazyHTML.query("#auth-reg-hints") |> LazyHTML.text() =~ "Stronger with"

      {score, document} = typing.("Ab1!")
      assert score == 0
      assert rule_states(document) == ~w(unmet met met met)
    end

    # NOTHING TO MATCH WITHOUT A PASSWORD: the confirmation alone is not called a mismatch, live or
    # on the submit, which says the password is required.
    test "a confirmation typed with no password asks for the password", %{
      site: site,
      pages: pages
    } do
      module = pages["/:lang/auth/register"]

      typed = %{
        "email" => "alone@example.com",
        "password" => "",
        "password_confirmation" => "Abc1!"
      }

      {:noreply, typing} =
        module.handle_event("validate_register", %{"user" => typed}, socket(site))

      refute module.confirm_state(typing.assigns.register_form).shown?

      {:noreply, socket} = module.handle_event("register", %{"user" => typed}, socket(site))
      html = page_html(module, site, "en", %{}, %{register_form: socket.assigns.register_form})

      assert html =~ "is required"
      refute html =~ "The passwords do not match."
      refute html =~ "Passwords don't match yet."
    end
  end

  # The module's one site is closed for this test alone: the cache outlives the test's rows.
  defp close_sign_in(site) do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    {:ok, _} = MishkaCmsCore.Settings.put("auth.sign_in.closed", true, site_id: site.id)
  end

  # THE MASTER SIGN-IN LASTS FOR ITS OWN PAGE: a visitor who opened it and then opens the site's
  # sign-in link page asks the site's accounts, and the link is mailed to the site's account.
  describe "the sign-in link page after the master sign-in" do
    setup %{site: site} do
      :ok =
        SiteState.save(%{
          id: site.id,
          name: site.name,
          host: site.host,
          priority: 0,
          active: true,
          master: true
        })

      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      SettingsState.put(nil, "security.magic_link_per_ip", %{"value" => 1_000_000})
      :ok
    end

    test "mails a site account its link", %{site: site, pages: pages} do
      buyer = user!(site)

      master_page = visit(site, "/auth?master_user=true", %{})
      assert Ash.PlugHelpers.get_tenant(master_page) == nil

      site_page = visit(site, "/auth/magic-link", Plug.Conn.get_session(master_page))
      tenant = page_tenant(site_page)
      assert tenant == site.id

      email = to_string(buyer.email)

      {:noreply, _socket} =
        pages["/:lang/auth/magic-link"].handle_event(
          "request_magic_link",
          %{"user" => %{"email" => email}},
          socket(site, %{}, tenant)
        )

      Swoosh.TestAssertions.assert_email_sent(to: email)
    end

    test "still mails a master its link when the page asks for the master accounts", %{
      site: site,
      pages: pages
    } do
      master = create_user!(email: "master#{System.unique_integer([:positive])}@example.com")

      master_page = visit(site, "/auth/magic-link?master_user=true", %{})
      tenant = page_tenant(master_page)
      assert tenant == nil

      email = to_string(master.email)

      {:noreply, _socket} =
        pages["/:lang/auth/magic-link"].handle_event(
          "request_magic_link",
          %{"user" => %{"email" => email}},
          socket(site, %{}, tenant)
        )

      Swoosh.TestAssertions.assert_email_sent(to: email)
    end
  end

  # A request for `path` on the site's host through `SiteLookupPlug`, with `session` from the last.
  defp visit(site, path, session) do
    :get
    |> Plug.Test.conn(path)
    |> Map.put(:req_headers, [{"host", site.host}])
    |> Plug.Test.init_test_session(session)
    |> Plug.Conn.fetch_query_params()
    |> MishkaCmsCore.Runtime.Plugs.SiteLookupPlug.call(%{})
  end

  # The tenant the page's socket is opened with, as the CMS's live session hands it.
  defp page_tenant(conn),
    do: AshAuthentication.Phoenix.LiveSession.generate_session(conn, :mishka_cms_core)["tenant"]

  # The users of every test share the module's site, and the factory's email sequence starts again
  # in each test's process, so each is named uniquely here.
  defp user!(site),
    do:
      create_user!(
        site_id: site.id,
        email: "pages#{System.unique_integer([:positive])}@example.com"
      )

  # The suite holds every limit out of reach (`config/test.exs`); one try is let through until the
  # test ends.
  defp one_try! do
    previous = Application.fetch_env(:mishka_cms_core, AuthRateLimit)
    Application.put_env(:mishka_cms_core, AuthRateLimit, limit: 1)

    on_exit(fn ->
      case previous do
        {:ok, env} -> Application.put_env(:mishka_cms_core, AuthRateLimit, env)
        :error -> Application.delete_env(:mishka_cms_core, AuthRateLimit)
      end
    end)
  end

  # The sign-in page waiting for the code of `user`, after the password and after a sign-in link, each
  # opened by a visitor of its own: the limit of an address is not shared with the other tests.
  defp code_steps(site, user) do
    {:ok, pending} = MishkaCmsCore.Accounts.SecondFactor.Pending.token(user)
    typed = %{"email" => to_string(user.email), "password" => "Password123!"}

    for {query, second_factor} <- [{%{}, typed}, {%{"second_step" => pending}, nil}] do
      visitor = "visitor-#{System.unique_integer([:positive])}"

      Phoenix.Component.assign(socket(site, query),
        second_factor: second_factor,
        client_request: %{remote_ip: visitor}
      )
    end
  end

  defp refused_code(pages, socket, typed) do
    {:noreply, refused} =
      pages["/:lang/auth"].handle_event("sign_in", %{"user" => typed}, socket)

    refused.assigns.message
  end

  defp with_authenticator!(user) do
    opts = [actor: user, tenant: user.site_id]

    %{__metadata__: %{totp_url: url, setup_token: token}} =
      user |> Ash.Changeset.for_update(:setup_with_totp, %{}, opts) |> Ash.update!()

    %{"secret" => secret} = url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    code = secret |> Base.decode32!(padding: false) |> NimbleTOTP.verification_code()

    user
    |> Ash.Changeset.for_update(:confirm_setup_with_totp, %{setup_token: token, code: code}, opts)
    |> Ash.update!()
  end

  defp rule_states(document),
    do: document |> LazyHTML.query("[data-rule]") |> LazyHTML.attribute("data-rule")

  defp stringified(tags), do: tags |> Jason.encode!() |> Jason.decode!()
end
