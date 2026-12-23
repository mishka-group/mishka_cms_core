# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.AuthControllerTest do
  @moduledoc """
  Where every browser sign-in ends: `MishkaCmsCoreWeb.AuthController` behind the `/api/auth` routes,
  the `return_to` it follows (`MishkaCmsCoreWeb.ReturnTo`), the DELETE that signs out, who an
  offline site lets in, and the emails that would lead to a sign-in.

  A sign-in is driven the way the sign-in pages drive it: `sign_in_with_password` mints a sign-in
  token, and the `sign_in_with_token` GET it is handed to is what writes the session. The pages
  themselves are each site's runtime pages, tested with the CMS's router.

  `async: false` — the install flag, `SiteState`, the settings cache and the plugin registry are
  process-global.
  """
  use MishkaCmsCore.ConnCase, async: false

  # Controller tests: the conn a request leaves behind is what they check.
  @moduletag :plug_test

  require Ash.Query

  import MishkaCmsCore.Test.Factory
  import Swoosh.TestAssertions

  alias MishkaCmsCore.Accounts.{AuthGate, AuthRateLimit, Helper, SecondFactor, User}
  alias MishkaCmsCore.Accounts.User.Senders.{SendMagicLinkEmail, SendPasswordResetEmail}
  alias MishkaCmsCore.Runtime.Plugs.SiteLookupPlug
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.EventCannotRun
  alias MishkaCmsCoreWeb.ReturnTo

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

    {:ok, conn: with_host(conn), site: site}
  end

  # `SiteLookupPlug` resolves the site from the raw Host header, and 503s when it cannot. Recycling
  # a conn for a second request does NOT carry that header over, so anything following a response
  # has to re-apply it.
  defp with_host(conn, host \\ "localhost") do
    conn
    |> Map.put(:host, host)
    |> Map.update!(:req_headers, &[{"host", host} | List.keydelete(&1, "host", 0)])
  end

  defp register_user(email, site_id) do
    User
    |> Ash.Changeset.for_create(
      :register_with_password,
      %{email: email, password: @password, password_confirmation: @password},
      authorize?: false
    )
    |> Ash.Changeset.set_tenant(site_id)
    |> Ash.create!()
  end

  defp user_with(permissions, site_id) do
    permissions
    |> create_user_with_permissions!(
      site_id: site_id,
      password: @password,
      password_confirmation: @password
    )
    |> Ash.load!([:permissions], authorize?: false, tenant: site_id)
  end

  # The `sign_in_with_token` address a sign-in page hands a visitor to once their password is
  # right, with `params` beside the token — a `return_to`, as a page asked for with one carries it.
  defp handoff(user, params \\ %{}) do
    strategy = AshAuthentication.Info.strategy!(User, :password)

    {:ok, signed_in} =
      User
      |> Ash.Query.for_read(
        :sign_in_with_password,
        %{email: to_string(user.email), password: @password},
        tenant: user.site_id,
        context: %{
          strategy: strategy,
          private: %{ash_authentication?: true},
          token_type: :sign_in
        }
      )
      |> Ash.read_one()

    "/api/auth/user/password/sign_in_with_token?" <>
      URI.encode_query(Map.put(params, "token", signed_in.__metadata__.token))
  end

  defp signed(path), do: ReturnTo.sign(@endpoint, path)

  describe "a sign-in asked for with a return_to" do
    @asked "/en/members?tab=2"

    # EVERY WAY OF NOT BEING A TOKEN THIS APPLICATION SIGNED FOR A PAGE OF ITS OWN: one whose
    # signature was edited, one signed too long ago, one signed under another salt, one signed with
    # another application's secret, one this very application signed over somewhere else — which
    # `sign/2` would refuse to mint but a leaked or older one could be — and then the plain
    # addresses that used to be taken at their word, `@asked` itself included: it is a real page
    # here, and being local is no longer what earns a redirect. `/%2F/evil.example` and
    # `/%5Cevil.example` are here rather than among the paths `sign/2` refuses, because they are
    # pages of this site and it signs them — a browser reads neither escape as another origin.
    defp forgeries do
      # An edit inside the SIGNATURE, not at the front of the token: the token opens with the fixed
      # `SFMyNTY` header, and an edit there is turned away for naming an algorithm nothing offers,
      # before any signature is compared. Base64 with no padding leaves the signature's LAST
      # character carrying bits nothing reads — around one edit in fifteen there decodes to the same
      # bytes and still verifies — while its first carries all six of its own, so that is the one an
      # edit always changes.
      [header, payload, signature] = String.split(signed(@asked), ".")
      {first, rest} = String.split_at(signature, 1)

      [
        Enum.join([header, payload, if(first == "A", do: "B", else: "A") <> rest], "."),
        Phoenix.Token.sign(@endpoint, "return_to", @asked,
          signed_at: System.system_time(:second) - 3600
        ),
        Phoenix.Token.sign(@endpoint, "not_the_return_to_salt", @asked),
        Phoenix.Token.sign(
          String.duplicate("another application's secret", 3),
          "return_to",
          @asked
        ),
        Phoenix.Token.sign(@endpoint, "return_to", "//evil.example"),
        @asked,
        "/en/members",
        "https://evil.example/en/members",
        "//evil.example",
        "///evil.example",
        "/\\evil.example",
        "/%2F/evil.example",
        "/%5Cevil.example",
        "/%09/evil.example",
        "javascript:alert(1)",
        "en/members",
        ""
      ]
    end

    test "comes back to that page once signed in", %{conn: conn, site: site} do
      user = register_user("returning@example.com", site.id)
      handoff = handoff(user, %{"return_to" => signed(@asked)})

      assert redirected_to(get(conn, handoff)) == @asked
    end

    # The handoff is a GET anyone can retype, so the forgeries are put on it directly.
    test "goes home rather than anywhere a signature does not vouch for", %{
      conn: conn,
      site: site
    } do
      user = register_user("phished@example.com", site.id)

      for forgery <- forgeries() do
        handoff = handoff(user, %{"return_to" => forgery})

        assert redirected_to(get(conn, handoff)) == "/", "signing in went on to #{forgery}"
      end
    end

    # THE OTHER WAYS IN END IN THE SAME CONTROLLER. Nothing this application emails carries a
    # `return_to`, but the routes those mails lead to are GETs and POSTs anyone can add one to, so
    # each is asked here directly with a signature and with a forgery.
    defp magic_sign_in(conn, user, return_to) do
      strategy = AshAuthentication.Info.strategy!(User, :magic_link)
      {:ok, token} = AshAuthentication.Strategy.MagicLink.request_token_for(strategy, user)

      conn
      |> post(
        "/api/auth/user/magic_link?" <> URI.encode_query(%{"return_to" => return_to}),
        %{"user" => %{"token" => token}}
      )
      |> redirected_to()
    end

    defp password_reset(conn, user, return_to) do
      strategy = AshAuthentication.Info.strategy!(User, :password)
      {:ok, token} = AshAuthentication.Strategy.Password.reset_token_for(strategy, user)

      conn
      |> post(
        "/api/auth/user/password/reset?" <> URI.encode_query(%{"return_to" => return_to}),
        %{
          "user" => %{
            "reset_token" => token,
            "password" => @password,
            "password_confirmation" => @password
          }
        }
      )
      |> redirected_to()
    end

    test "is followed on a magic-link sign-in only when it was signed", %{conn: conn, site: site} do
      vouched = register_user("magic-vouched@example.com", site.id)
      forged = register_user("magic-forged@example.com", site.id)

      assert magic_sign_in(conn, vouched, signed(@asked)) == @asked
      assert magic_sign_in(conn, forged, "//evil.example") == "/"
    end

    test "is followed on a password reset only when it was signed", %{conn: conn, site: site} do
      vouched = register_user("reset-vouched@example.com", site.id)
      forged = register_user("reset-forged@example.com", site.id)

      assert password_reset(conn, vouched, signed(@asked)) == @asked
      assert password_reset(conn, forged, "https://evil.example/en/members") == "/"
    end

    test "a password reset leaves the browser that made it signed in, and no other session", %{
      conn: conn,
      site: site
    } do
      user = register_user("reset-signed-in@example.com", site.id)

      {:ok, earlier} =
        User
        |> Ash.Query.for_read(
          :sign_in_with_password,
          %{email: to_string(user.email), password: @password},
          tenant: site.id
        )
        |> Ash.read_one()

      strategy = AshAuthentication.Info.strategy!(User, :password)
      {:ok, reset_token} = AshAuthentication.Strategy.Password.reset_token_for(strategy, user)

      reset =
        post(conn, "/api/auth/user/password/reset", %{
          "user" => %{
            "reset_token" => reset_token,
            "password" => "NewPassword456!",
            "password_confirmation" => "NewPassword456!"
          }
        })

      assert token = Plug.Conn.get_session(reset, "user_token")

      refute AshAuthentication.TokenResource.Actions.token_revoked?(
               MishkaCmsCore.Accounts.Token,
               token
             )

      assert AshAuthentication.TokenResource.Actions.token_revoked?(
               MishkaCmsCore.Accounts.Token,
               earlier.__metadata__.token
             )
    end

    # THE LINK A STORE MAILS A BUYER WHO PAID AS A GUEST: the account has no password, the link
    # sets its first one, and the reset page posts the link's `return_to` on with the form.
    defp set_up_link(user, opts) do
      strategy = AshAuthentication.Info.strategy!(User, :password)
      {:ok, token} = AshAuthentication.Strategy.Password.reset_token_for(strategy, user)

      link =
        MishkaCmsCore.Accounts.Helper.auth_link(
          "localhost",
          "password-reset",
          token,
          user.site_id,
          opts
        )

      {token, link |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()}
    end

    defp set_password(conn, reset_token, query) do
      post(conn, "/api/auth/user/password/reset?" <> URI.encode_query(query), %{
        "user" => %{
          "reset_token" => reset_token,
          "password" => @password,
          "password_confirmation" => @password
        }
      })
    end

    defp guest(email, site_id) do
      User
      |> Ash.Changeset.for_create(:create, %{email: email}, tenant: site_id, authorize?: false)
      |> Ash.create!()
    end

    test "a first password set from a mailed link says it is set, and lands on the link's page",
         %{
           conn: conn,
           site: site
         } do
      buyer = guest("guest-buyer@example.com", site.id)
      {reset_token, query} = set_up_link(buyer, return_to: "/library")

      assert %{"master_user" => "false", "return_to" => _signed} = query

      conn = set_password(conn, reset_token, Map.take(query, ["return_to"]))

      assert redirected_to(conn) == "/library"
      assert Phoenix.Flash.get(conn.assigns.flash, :success) == "Your password is set."
      assert get_session(conn, "user_token")
    end

    test "a reset of an account that had a password still says it was reset", %{
      conn: conn,
      site: site
    } do
      user = register_user("had-one@example.com", site.id)
      {reset_token, query} = set_up_link(user, [])

      refute Map.has_key?(query, "return_to")

      conn = set_password(conn, reset_token, %{})

      assert redirected_to(conn) == "/"

      assert Phoenix.Flash.get(conn.assigns.flash, :success) ==
               "Your password has successfully been reset"
    end

    # A STORE'S ACCOUNT WITH A RANDOM PASSWORD: the link it mails with `setup: true` sets the
    # buyer's first password, though the account had one.
    test "a setup link says the password is set, for an account its maker gave a password", %{
      conn: conn,
      site: site
    } do
      buyer = register_user("store-made@example.com", site.id)

      {reset_token, query} = set_up_link(buyer, return_to: "/library", setup: true)
      conn = set_password(conn, reset_token, Map.take(query, ["return_to"]))

      assert redirected_to(conn) == "/library"
      assert Phoenix.Flash.get(conn.assigns.flash, :success) == "Your password is set."

      other = register_user("store-made-home@example.com", site.id)
      {reset_token, query} = set_up_link(other, setup: true)

      assert ReturnTo.setup?(@endpoint, query["return_to"])

      home =
        set_password(build_conn() |> with_host(), reset_token, Map.take(query, ["return_to"]))

      assert redirected_to(home) == "/"
      assert Phoenix.Flash.get(home.assigns.flash, :success) == "Your password is set."
    end

    test "only a signed setup mark is believed", %{site: site} do
      {_token, plain} =
        set_up_link(register_user("plain-link@example.com", site.id), return_to: "/library")

      refute ReturnTo.setup?(@endpoint, plain["return_to"])
      refute ReturnTo.setup?(@endpoint, ReturnTo.sign(@endpoint, "/library"))
      refute ReturnTo.setup?(@endpoint, "/library")
      refute ReturnTo.setup?(@endpoint, nil)
      assert ReturnTo.sign(@endpoint, "/library", setup: true) == nil

      assert ReturnTo.verify(
               @endpoint,
               ReturnTo.sign(@endpoint, "/library", max_age: 60, setup: true)
             ) == "/library"
    end

    test "a mailed link carries no return_to for anywhere off this site", %{site: site} do
      buyer = guest("guest-phished@example.com", site.id)

      for elsewhere <- ["//evil.example", "https://evil.example/library", "/\\evil.example", nil] do
        {_token, query} = set_up_link(buyer, return_to: elsewhere)
        refute Map.has_key?(query, "return_to"), "#{inspect(elsewhere)} was carried"
      end
    end

    # A MAILED LINK IS OPENED HOURS LATER: its `return_to` lasts the `max_age` it was signed with,
    # under a salt a page's fifteen-minute token cannot be passed off under.
    test "a mailed link's return_to outlives a page's, and not its own max_age" do
      an_hour_ago = System.system_time(:second) - 3600

      lasting =
        Phoenix.Token.sign(@endpoint, "return_to:link", "/library",
          max_age: 86_400,
          signed_at: an_hour_ago
        )

      lapsed =
        Phoenix.Token.sign(@endpoint, "return_to:link", "/library",
          max_age: 60,
          signed_at: an_hour_ago
        )

      assert ReturnTo.verify(@endpoint, lasting) == "/library"
      assert ReturnTo.verify(@endpoint, lapsed) == nil
      assert ReturnTo.sign(@endpoint, "//evil.example", max_age: 86_400) == nil

      assert ReturnTo.verify(@endpoint, ReturnTo.sign(@endpoint, "/library", max_age: 60)) ==
               "/library"
    end

    # THE HEADER'S SIGN IN LINK (`ReturnTo.returning/2`): the page it sits on, signed, is where the
    # sign-in lands.
    test "comes back to the page a Sign in link was on", %{conn: conn, site: site} do
      user = register_user("header-sign-in@example.com", site.id)

      %URI{path: "/auth", query: query} = URI.parse(ReturnTo.returning("/auth", "/buy/x"))
      %{"return_to" => token} = URI.decode_query(query)

      assert redirected_to(get(conn, handoff(user, %{"return_to" => token}))) == "/buy/x"
    end

    test "a Sign in link carries nothing from home, the sign-in pages or off this site" do
      for path <- ["/", "/auth", "/auth/sign-out", "//evil.example", "https://evil.example", nil] do
        assert ReturnTo.returning("/auth", path) == "/auth", "#{inspect(path)} was carried"
      end

      assert ReturnTo.returning("/ar/auth", "/ar/auth/magic-link") == "/ar/auth"
      assert ReturnTo.returning(nil, "/buy/x") == nil
    end

    test "is not signed for anywhere but this site in the first place" do
      for elsewhere <- [
            "https://evil.example/en/members",
            "//evil.example",
            "///evil.example",
            "/\\evil.example",
            "/%09/evil.example",
            "javascript:alert(1)",
            "en/members",
            ""
          ] do
        assert signed(elsewhere) == nil, "#{elsewhere} was signed"
      end

      assert @asked |> signed() |> then(&ReturnTo.verify(@endpoint, &1)) == @asked
    end

    defp signs?(address), do: signed(address) != nil

    # Whether `Phoenix.Controller.redirect/2` hands the address out or raises on it. A conn of its
    # own each time, because a redirect is a response already sent.
    defp redirects?(address) do
      Phoenix.Controller.redirect(build_conn(), to: address)
      true
    rescue
      _refused -> false
    end

    # THE CHARACTERS `ReturnTo` REFUSES ARE A COPY OF PHOENIX'S OWN, and this is what holds the two
    # together rather than trust: an address `sign/2` mints a token for has to be one
    # `Phoenix.Controller.redirect/2` will hand out, and one it refuses has to be one redirect
    # refuses too. A Phoenix that grows that list fails here, instead of where a visitor would meet
    # it — as a 500 on the redirect that was meant to take them back to the page they asked for.
    test "signs an address exactly when a redirect would hand it out" do
      addresses =
        for byte <- 0..255,
            character = <<byte>>,
            piece <- [character, "%" <> Base.encode16(character)],
            around <- ["/", "/a", "/a/", "/a/b?q="],
            do: around <> piece <> "/z"

      for address <- addresses ++ ["", "/", "//x", "///x", "a", "/a?b=c"] do
        assert signs?(address) == redirects?(address), "disagreed over #{inspect(address)}"
      end
    end
  end

  # THE LINK AN EMAIL CARRIES COMES BACK TO THE PAGE THE EMAIL WAS ASKED FROM: the sign-in page puts
  # the verified path in the request's context (`:return_to`), the sender signs it onto the link,
  # and the page the link opens posts it on with the token.
  describe "an emailed link asked for with a return_to" do
    defp mailed_link(to) do
      assert_email_sent(fn email ->
        assert email.to == [{"", to}]
        send(self(), {:link, Regex.run(~r{https?://\S+}, email.text_body) |> hd()})
      end)

      assert_received {:link, link}
      %URI{path: path, query: query} = URI.parse(link)
      {path |> String.trim_trailing("/") |> Path.basename(), URI.decode_query(query)}
    end

    defp asked(action, args, site, return_to) do
      User
      |> Ash.ActionInput.for_action(action, args,
        tenant: site.id,
        context: %{return_to: return_to, private: %{ash_authentication?: true}}
      )
      |> Ash.run_action()
    end

    test "a sign-in link lands on the page, and a second use asks for a new one with it", %{
      site: site
    } do
      user = register_user("magic-return@example.com", site.id)
      :ok = asked(:request_magic_link, %{email: to_string(user.email)}, site, "/buy/x")

      {token, query} = mailed_link(to_string(user.email))
      assert ReturnTo.verify(@endpoint, query["return_to"]) == "/buy/x"

      posted = fn ->
        build_conn()
        |> with_host()
        |> post(
          "/api/auth/user/magic_link?" <> URI.encode_query(Map.take(query, ["return_to"])),
          %{"user" => %{"token" => token}}
        )
      end

      assert redirected_to(posted.()) == "/buy/x"

      spent = posted.()

      assert redirected_to(spent) ==
               "/auth/magic-link?" <> URI.encode_query(Map.take(query, ["return_to"]))

      assert Phoenix.Flash.get(spent.assigns.flash, :error) ==
               "This sign-in link was used already or has ended. Send yourself a new one."
    end

    test "a reset link carries it to the page that sets the password", %{site: site} do
      user = register_user("reset-return@example.com", site.id)

      :ok =
        asked(:request_password_reset_token, %{email: to_string(user.email)}, site, "/buy/x")

      {_token, query} = mailed_link(to_string(user.email))
      assert ReturnTo.verify(@endpoint, query["return_to"]) == "/buy/x"
    end

    test "a spent reset link asks for a new one, with the page it carried", %{site: site} do
      user = register_user("reset-spent@example.com", site.id)
      strategy = AshAuthentication.Info.strategy!(User, :password)
      {:ok, reset_token} = AshAuthentication.Strategy.Password.reset_token_for(strategy, user)
      return_to = ReturnTo.sign(@endpoint, "/buy/x", max_age: 86_400)

      reset = fn ->
        build_conn()
        |> with_host()
        |> post(
          "/api/auth/user/password/reset?" <> URI.encode_query(%{"return_to" => return_to}),
          %{
            "user" => %{
              "reset_token" => reset_token,
              "password" => @password,
              "password_confirmation" => @password
            }
          }
        )
      end

      assert redirected_to(reset.()) == "/buy/x"

      spent = reset.()

      assert redirected_to(spent) ==
               "/auth/forgot-password?" <> URI.encode_query(%{"return_to" => return_to})

      assert Phoenix.Flash.get(spent.assigns.flash, :error) ==
               "This link to set your password was used already or has ended. Ask for a new one."
    end

    test "a confirmation link lands on the page the account was registered from", %{site: site} do
      email = "confirm-return@example.com"

      {:ok, _user} =
        User
        |> Ash.Changeset.for_create(
          :register_with_password,
          %{email: email, password: @password, password_confirmation: @password},
          tenant: site.id,
          authorize?: false,
          context: %{return_to: "/buy/x"}
        )
        |> Ash.create()

      {token, query} = mailed_link(email)
      assert ReturnTo.verify(@endpoint, query["return_to"]) == "/buy/x"

      confirmed =
        build_conn()
        |> with_host()
        |> post(
          "/api/auth/user/confirm_new_user?" <>
            URI.encode_query(Map.take(query, ["return_to"])),
          %{"user" => %{"confirm" => token}}
        )

      assert redirected_to(confirmed) == "/buy/x"
    end

    test "nothing off this site rides on a link" do
      for elsewhere <- ["//evil.example", "https://evil.example/buy/x", nil] do
        assert MishkaCmsCore.Accounts.Helper.requested_return_to(
                 source_context: %{return_to: elsewhere}
               ) ==
                 elsewhere

        link =
          MishkaCmsCore.Accounts.Helper.auth_link("localhost", "magic-link", "t", nil,
            return_to: elsewhere
          )

        refute link =~ "return_to", "#{inspect(elsewhere)} rode on the link"
      end
    end
  end

  describe "a confirmed email, a new password and a new account while sign-in is closed" do
    # A link in the inbox before the site closed: a closed site sends no new one.
    defp link(:confirm, email, site) do
      User
      |> Ash.Changeset.for_create(
        :register_with_password,
        %{email: email, password: @password, password_confirmation: @password},
        tenant: site.id,
        authorize?: false
      )
      |> Ash.create!()

      assert_email_sent(fn sent ->
        send(self(), {:link, Regex.run(~r{https?://\S+}, sent.text_body) |> hd()})
      end)

      assert_received {:link, link}
      token = URI.parse(link).path |> String.trim_trailing("/") |> Path.basename()
      {"confirm_new_user", %{"confirm" => token}}
    end

    defp link(:reset, email, site) do
      user = register_user(email, site.id)
      strategy = AshAuthentication.Info.strategy!(User, :password)
      {:ok, token} = AshAuthentication.Strategy.Password.reset_token_for(strategy, user)

      {"password/reset",
       %{
         "reset_token" => token,
         "password" => @password,
         "password_confirmation" => @password
       }}
    end

    defp link(:register, email, _site) do
      {"password/register",
       %{"email" => email, "password" => @password, "password_confirmation" => @password}}
    end

    defp followed({path, params}) do
      build_conn() |> with_host() |> post("/api/auth/user/" <> path, %{"user" => params})
    end

    defp close_sign_in(site),
      do: {:ok, _} = MishkaCmsCore.Settings.put("auth.sign_in.closed", true, site_id: site.id)

    for {way, done} <- [confirm: "confirmed", reset: "password", register: "account"] do
      test "#{way} is done, and opens no session", %{site: site} do
        email = "closed-#{unquote(way)}@example.com"
        link = link(unquote(way), email, site)
        close_sign_in(site)
        conn = followed(link)

        assert redirected_to(conn) == "/auth"
        refute conn.assigns[:current_user]
        refute Enum.any?(Map.keys(get_session(conn)), &(&1 =~ "user"))

        said = Phoenix.Flash.get(conn.assigns.flash, :info)
        assert said =~ unquote(done)
        assert said =~ "switched off"

        assert {:ok, user} =
                 User
                 |> Ash.Query.filter(email == ^email)
                 |> Ash.read_one(tenant: site.id, authorize?: false)

        assert is_nil(user.confirmed_at) == unquote(way == :register)
      end

      test "#{way} signs in whom the site still allows", %{site: site} do
        email = "listed-#{unquote(way)}@example.com"
        link = link(unquote(way), email, site)
        close_sign_in(site)

        {:ok, _} =
          MishkaCmsCore.Settings.put("auth.allowed_emails", [email], site_id: site.id)

        assert followed(link).assigns.current_user
      end

      test "#{way} signs in on an open site", %{site: site} do
        link = link(unquote(way), "open-#{unquote(way)}@example.com", site)
        assert followed(link).assigns.current_user
      end
    end
  end

  describe "a confirmation link opened by somebody signed in" do
    # The link pressed in a browser `user` is signed in to, and whether the session is still theirs.
    defp opened_by(user, {path, params}, before \\ fn -> :ok end) do
      signed_in = build_conn() |> with_host() |> get(handoff(user))
      before.()

      answered =
        signed_in
        |> Phoenix.ConnTest.recycle()
        |> with_host()
        |> post("/api/auth/user/" <> path, %{"user" => params})

      token = get_session(signed_in, "user_token")
      assert get_session(answered, "user_token") == token
      assert {:ok, false} = MishkaCmsCore.Accounts.Token.revoked(token)
      assert redirected_to(answered) == "/"
      answered
    end

    defp account(email, site) do
      User
      |> Ash.Query.filter(email == ^email)
      |> Ash.read_one!(tenant: site.id, authorize?: false)
    end

    defp said(conn, kind), do: Phoenix.Flash.get(conn.assigns.flash, kind)

    test "confirms the account and keeps the session", %{site: site} do
      link = link(:confirm, "own-link@example.com", site)
      conn = "own-link@example.com" |> account(site) |> opened_by(link)

      assert said(conn, :success) == "Your email address has now been confirmed"
      assert account("own-link@example.com", site).confirmed_at
    end

    test "of another account confirms that one, names no address, and moves nobody", %{site: site} do
      link = link(:confirm, "someone-else@example.com", site)
      conn = "reader@example.com" |> register_user(site.id) |> opened_by(link)

      assert said(conn, :success) =~ "The account this link was sent for is now confirmed"
      refute said(conn, :success) =~ "@"

      assert account("someone-else@example.com", site).confirmed_at
      refute account("reader@example.com", site).confirmed_at
    end

    test "used already or made up says so, still signed in", %{site: site} do
      {path, _params} = link = link(:confirm, "twice@example.com", site)
      user = account("twice@example.com", site)
      opened_by(user, link)

      for spent <- [link, {path, %{"confirm" => "not-a-token"}}] do
        assert user |> opened_by(spent) |> said(:error) ==
                 "This confirmation link was used already or has ended. You are still signed in."
      end
    end

    test "confirms on a site that closed sign-in too, and signs nobody out", %{site: site} do
      link = link(:confirm, "closed-while-in@example.com", site)
      user = account("closed-while-in@example.com", site)
      conn = opened_by(user, link, fn -> close_sign_in(site) end)

      assert said(conn, :success) == "Your email address has now been confirmed"
      assert account("closed-while-in@example.com", site).confirmed_at
    end
  end

  describe "a sign-in token handed over while the site closes sign-in" do
    test "is refused as a closed sign-in, not as a wrong password", %{conn: conn, site: site} do
      handoff = "handed-over@example.com" |> register_user(site.id) |> handoff()
      close_sign_in(site)
      conn = get(conn, handoff)

      assert redirected_to(conn) == "/auth"
      refute get_session(conn, "user_token")

      said = Phoenix.Flash.get(conn.assigns.flash, :error)
      assert said =~ "Sign-in is closed"
      refute said =~ "password"
    end

    test "says nothing of it for a token that does not verify, or a wrong password", %{
      conn: conn,
      site: site
    } do
      email = "still-wrong@example.com"
      register_user(email, site.id)
      close_sign_in(site)

      junk = get(conn, "/api/auth/user/password/sign_in_with_token?token=not-a-token")

      wrong =
        for address <- [email, "nobody-here@example.com"] do
          build_conn()
          |> with_host()
          |> post("/api/auth/user/password/sign_in", %{
            "user" => %{"email" => address, "password" => "not-the-password"}
          })
        end

      for answered <- [junk | wrong] do
        assert Phoenix.Flash.get(answered.assigns.flash, :error) == "Incorrect email or password"
      end
    end
  end

  describe "signing out" do
    # The token is revoked through the token resource's own policies, which AshAuthentication
    # 5.0.0-rc.16 asks for the lookup it makes first.
    test "the DELETE the sign-out page posts to ends a real session", %{conn: conn, site: site} do
      user = register_user("leaving@example.com", site.id)

      signed_in = get(conn, handoff(user))
      assert token = Plug.Conn.get_session(signed_in, "user_token")
      assert {:ok, false} = MishkaCmsCore.Accounts.Token.revoked(token)

      signed_out =
        signed_in |> Phoenix.ConnTest.recycle() |> with_host() |> delete("/auth/sign-out")

      assert redirected_to(signed_out) == "/"
      refute Plug.Conn.get_session(signed_out, "user_token")
      assert {:ok, true} = MishkaCmsCore.Accounts.Token.revoked(token)
    end

    # EVERY OTHER TAB SIGNS OUT TOO: the sign-in names the browser's live sockets after the account,
    # and signing out tells all of them to disconnect, so each reconnects with the session it has
    # now, which holds nobody.
    test "a sign-in names the live sockets, and signing out disconnects every one of them", %{
      conn: conn,
      site: site
    } do
      user = register_user("other-tabs@example.com", site.id)
      topic = MishkaCmsCore.Accounts.LiveSockets.live_socket_id(user)
      MishkaCmsCore.TestEndpoint.subscribe(topic)

      signed_in = get(conn, handoff(user))
      assert Plug.Conn.get_session(signed_in, "live_socket_id") == topic

      signed_out =
        signed_in |> Phoenix.ConnTest.recycle() |> with_host() |> delete("/auth/sign-out")

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
      refute Plug.Conn.get_session(signed_out, "live_socket_id")
    end

    # THE PAGE SIGNED OUT FROM, signed by the header's Sign out, is where the visitor stays; a
    # forgery goes home, as it does after signing in.
    test "stays on the page it was asked from, and goes home for a forgery", %{
      conn: conn,
      site: site
    } do
      user = register_user("leaving-a-page@example.com", site.id)

      for {return_to, landed} <- [
            {signed("/buy/x"), "/buy/x"},
            {"/buy/x", "/"},
            {"//evil.example", "/"},
            {Phoenix.Token.sign(@endpoint, "return_to", "//evil.example"), "/"}
          ] do
        signed_out =
          conn
          |> get(handoff(user))
          |> Phoenix.ConnTest.recycle()
          |> with_host()
          |> delete("/auth/sign-out?" <> URI.encode_query(%{"return_to" => return_to}))

        assert redirected_to(signed_out) == landed, "signing out went on to #{return_to}"
        refute Plug.Conn.get_session(signed_out, "user_token")
      end
    end
  end

  # A MASTER SIGNS IN ON THE MASTER SITE'S OWN ADDRESS, once its sign-in page was asked for the
  # master accounts: the flag that leaves the sign-in unscoped travels in the session.
  describe "master sign-in" do
    test "a master signs in on the master site's own address", %{conn: conn} do
      master = user_with(["admin:dashboard:*"], nil)

      signed_in =
        conn
        |> Plug.Test.init_test_session(%{master_mode: true})
        |> get(handoff(master))

      assert redirected_to(signed_in) == "/"
      assert get_session(signed_in, "user_token")

      next = signed_in |> Phoenix.ConnTest.recycle() |> with_host() |> get("/admin/dashboard")
      assert next.assigns.current_user.id == master.id
    end
  end

  # AN OFFLINE SITE SIGNS IN ONLY WHO MAY SEE IT: its own admins, and masters. Everyone else is
  # turned back at the one place every sign-in ends, before a session is written, and is told why.
  # The emails that would lead to a sign-in are not sent to them either.
  describe "signing in while the site is offline" do
    setup %{site: site} do
      {:ok, _} = MishkaCmsCore.Settings.put("cms.offline", true, site_id: site.id)

      on_exit(fn ->
        MishkaCmsCore.Runtime.States.SettingsState.delete(site.id, "cms.offline")
      end)

      :ok
    end

    test "the site's admin is signed in", %{conn: conn, site: site} do
      conn = get(conn, handoff(user_with(["*"], site.id)))

      assert redirected_to(conn) == "/"
      assert get_session(conn, :live_socket_id)
    end

    test "the site's admin of one dashboard area is signed in", %{conn: conn, site: site} do
      conn = get(conn, handoff(user_with(["admin:dashboard:runtime:media"], site.id)))

      assert redirected_to(conn) == "/"
      assert get_session(conn, :live_socket_id)
    end

    test "the site's API-only admin is turned back: the screens are not its surface", %{
      conn: conn,
      site: site
    } do
      conn = get(conn, handoff(user_with(["admin:api:*"], site.id)))

      assert redirected_to(conn) == "/auth"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "offline"
      refute get_session(conn, :live_socket_id)
    end

    test "anyone else is turned back to sign-in, told why, with no session", %{
      conn: conn,
      site: site
    } do
      conn = get(conn, handoff(user_with(["probe:role"], site.id)))

      assert redirected_to(conn) == "/auth"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "offline"
      refute get_session(conn, :live_socket_id)
    end

    test "a sign-in email goes to the site's admin, and to nobody else", %{site: site} do
      admin = user_with(["*"], site.id)
      member = user_with(["probe:role"], site.id)

      SendMagicLinkEmail.send(admin, "token", tenant: site.id)
      assert_email_sent(to: to_string(admin.email))

      SendMagicLinkEmail.send(member, "token", tenant: site.id)
      SendPasswordResetEmail.send(member, "token", tenant: site.id)

      SendMagicLinkEmail.send("new-#{System.unique_integer([:positive])}@example.com", "token",
        tenant: site.id
      )

      refute_email_sent()
    end

    test "a plugin on AuthController.Success.Refused may word what the visitor is told", %{
      conn: conn,
      site: site
    } do
      register_plugin(
        MishkaCmsCore.Test.Plugins.AuthSuccessRefused,
        "AuthController.Success.Refused"
      )

      conn = get(conn, handoff(user_with(["probe:role"], site.id)))

      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "A plugin says: come back later"
      refute get_session(conn, :live_socket_id)
    end

    test "an email held back is announced on auth:email:held", %{site: site} do
      Process.register(self(), :__plugin_hook_probe__)
      register_plugin(MishkaCmsCore.Test.Plugins.AuthEmailHeld, "auth:email:held")
      site_id = site.id

      SendMagicLinkEmail.send(user_with(["probe:role"], site.id), "token", tenant: site.id)

      assert_receive {:email_held, ^site_id}
    end
  end

  # A WAY IN THAT ASKED NO AUTHENTICATOR CODE opens no session for an account that has one. The token
  # AshAuthentication signed for the reset was never handed out, and is revoked so none is left valid.
  describe "a password reset of an account with an authenticator" do
    defp enable_authenticator!(user) do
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

    defp reset(conn, user) do
      strategy = AshAuthentication.Info.strategy!(User, :password)
      {:ok, token} = AshAuthentication.Strategy.Password.reset_token_for(strategy, user)

      post(conn, "/api/auth/user/password/reset", %{
        "user" => %{
          "reset_token" => token,
          "password" => @password,
          "password_confirmation" => @password
        }
      })
    end

    defp token_purposes(user) do
      subject = "user?id=#{user.id}"

      MishkaCmsCore.Accounts.Token
      |> Ash.Query.for_read(:read, %{}, authorize?: false)
      |> Ash.Query.filter(subject == ^subject)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.purpose)
      |> Enum.frequencies()
    end

    test "sends the visitor to sign in with the code, and leaves no new token valid", %{
      conn: conn,
      site: site
    } do
      user = "reset-totp@example.com" |> register_user(site.id) |> enable_authenticator!()
      before = token_purposes(user)
      assert Map.get(before, "user", 0) > 0, "the account holds a valid token to begin with"

      conn = reset(conn, user)

      assert redirected_to(conn) == "/auth"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Sign in with your password and the code from your authenticator app."

      refute get_session(conn, "user_token"), "a session was opened without the code"

      after_reset = token_purposes(user)

      assert Map.keys(after_reset) == ["revocation"],
             "the reset left a token that is not revoked: #{inspect(after_reset)}"

      assert after_reset["revocation"] > Map.get(before, "revocation", 0)
    end

    test "an account without one is signed in by the same reset", %{conn: conn, site: site} do
      user = register_user("reset-plain@example.com", site.id)

      conn = reset(conn, user)

      assert redirected_to(conn) == "/"
      assert get_session(conn, "user_token")
    end
  end

  # A PROVIDER'S SIGN-IN OF AN ACCOUNT WITH AN AUTHENTICATOR goes on to the sign-in page's code
  # step. A master's keeps the master sign-in: a sign-in page opened without `?master_user=true`
  # forgets it, and the step would then check the master's waiting token as one of the site's.
  describe "the code step after a provider" do
    defp callback_success(conn, user, session) do
      conn
      |> Plug.Test.init_test_session(session)
      |> bypass_through(MishkaCmsCore.TestRouter, [:browser])
      |> get("/api/auth/user/provider/callback")
      |> MishkaCmsCoreWeb.AuthController.success({:provider, :callback}, user, nil)
    end

    defp code_step_page(conn) do
      location = redirected_to(conn)

      page =
        :get
        |> build_conn(location)
        |> with_host()
        |> Plug.Test.init_test_session(get_session(conn))
        |> Plug.Conn.fetch_query_params()
        |> SiteLookupPlug.call(SiteLookupPlug.init([]))

      {URI.decode_query(URI.parse(location).query), page}
    end

    defp current_code!(user) do
      stored =
        user
        |> Ash.Changeset.for_update(:record_totp_use, %{},
          tenant: user.site_id,
          authorize?: false
        )
        |> Ash.Changeset.force_change_attribute(
          :last_totp_at,
          DateTime.add(DateTime.utc_now(), -60)
        )
        |> Ash.update!()

      NimbleTOTP.verification_code(stored.totp_secret)
    end

    defp second_step(query, user, page) do
      User
      |> Ash.Query.for_read(
        :sign_in_with_second_factor,
        %{token: query["second_step"], totp_code: current_code!(user)},
        tenant: Ash.PlugHelpers.get_tenant(page),
        context: %{private: %{ash_authentication?: true}}
      )
      |> Ash.read_one()
    end

    test "a master's goes on as a master sign-in, and their code signs them in", %{conn: conn} do
      master = ["admin:dashboard:*"] |> user_with(nil) |> enable_authenticator!()

      {query, page} = conn |> callback_success(master, %{master_mode: true}) |> code_step_page()

      assert query["master_user"] == "true"
      assert Ash.PlugHelpers.get_tenant(page) == nil
      refute get_session(page, "user_token")
      assert {:ok, %User{id: id}} = second_step(query, master, page)
      assert id == master.id
    end

    test "a site account's stays on its site, and their code signs them in", %{
      conn: conn,
      site: site
    } do
      user = "provider-totp@example.com" |> register_user(site.id) |> enable_authenticator!()

      {query, page} = conn |> callback_success(user, %{}) |> code_step_page()

      refute Map.has_key?(query, "master_user")
      assert Ash.PlugHelpers.get_tenant(page) == site.id
      assert {:ok, %User{id: id}} = second_step(query, user, page)
      assert id == user.id
    end
  end

  # THE LINK OF THE EMAIL, OPENED AND PRESSED AS A VISITOR DOES: its page is asked for first, which is
  # where the master site reads `?master_user=true`, and the page's form posts the token on.
  describe "a sign-in link" do
    defp emailed_link(user) do
      strategy = AshAuthentication.Info.strategy!(User, :magic_link)
      {:ok, token} = AshAuthentication.Strategy.MagicLink.request_token_for(strategy, user)
      "localhost" |> Helper.auth_link("magic-link", token, user.site_id) |> URI.parse()
    end

    defp link_token(%URI{path: path}) do
      ["auth", "magic-link", token] = String.split(path, "/", trim: true)
      token
    end

    defp open_page(path, host, session) do
      :get
      |> build_conn(path)
      |> with_host(host)
      |> Plug.Test.init_test_session(session)
      |> Plug.Conn.fetch_query_params()
      |> SiteLookupPlug.call(SiteLookupPlug.init([]))
    end

    defp press(%URI{path: path, query: query} = link, host \\ "localhost", carried \\ "") do
      page = open_page("#{path}?#{query}", host, %{})

      build_conn()
      |> with_host(host)
      |> Plug.Test.init_test_session(get_session(page))
      |> post("/api/auth/user/magic_link" <> carried, %{"user" => %{"token" => link_token(link)}})
    end

    defp enter_code(pressed, code) do
      {query, page} = code_step_page(pressed)

      User
      |> Ash.Query.for_read(
        :sign_in_with_second_factor,
        Map.put(code, :token, query["second_step"]),
        tenant: Ash.PlugHelpers.get_tenant(page),
        context: %{private: %{ash_authentication?: true}}
      )
      |> Ash.read_one()
      |> case do
        {:ok, %User{} = user} ->
          build_conn()
          |> with_host()
          |> Plug.Test.init_test_session(get_session(page))
          |> get(
            "/api/auth/user/password/sign_in_with_token?" <>
              URI.encode_query(%{"token" => user.__metadata__.token})
          )

        {:error, error} ->
          SecondFactor.refusal(error) || :spent
      end
    end

    defp signed_in_as(conn) do
      next = conn |> Phoenix.ConnTest.recycle() |> with_host() |> get("/admin/dashboard")
      next.assigns.current_user && next.assigns.current_user.id
    end

    defp person(:master), do: user_with(["admin:dashboard:*"], nil)
    defp person(%{id: site_id}), do: user_with(["*"], site_id)

    defp for_accounts(:master, page), do: page <> "?master_user=true"
    defp for_accounts(_site, page), do: page

    test "signs in a master and a site account without an authenticator, once", %{site: site} do
      for whose <- [:master, site] do
        user = person(whose)
        link = emailed_link(user)

        assert link |> press() |> signed_in_as() == user.id

        again = press(link)
        assert redirected_to(again) == for_accounts(whose, "/auth/magic-link")
        assert Phoenix.Flash.get(again.assigns.flash, :error) =~ "used already or has ended"
        refute get_session(again, "user_token")
      end
    end

    test "asks an account with an authenticator for its code, and then signs it in", %{site: site} do
      for whose <- [:master, site] do
        user = whose |> person() |> enable_authenticator!()
        link = emailed_link(user)
        before = Map.get(token_purposes(user), "user", 0)
        pressed = press(link)

        assert redirected_to(pressed) =~ "second_step="
        refute get_session(pressed, "user_token"), "a session was opened without the code"
        assert Map.get(token_purposes(user), "user", 0) == before

        assert enter_code(pressed, %{totp_code: "000000"}) == :invalid
        assert enter_code(pressed, %{}) == :required

        assert pressed |> enter_code(%{totp_code: current_code!(user)}) |> signed_in_as() ==
                 user.id

        assert enter_code(pressed, %{totp_code: current_code!(user)}) == :spent

        again = press(link)
        assert redirected_to(again) == for_accounts(whose, "/auth/magic-link")
        refute get_session(again, "user_token")
      end
    end

    test "takes a recovery code in place of the authenticator's, as the password does", %{
      site: site
    } do
      user = site |> person() |> enable_authenticator!()

      made =
        user
        |> Ash.Changeset.for_update(:generate_recovery_codes, %{code: current_code!(user)},
          actor: user,
          tenant: site.id
        )
        |> Ash.update!()

      [code | _rest] = made.__metadata__.recovery_codes
      pressed = user |> emailed_link() |> press()

      assert pressed |> enter_code(%{recovery_code: code}) |> signed_in_as() == user.id
    end

    # EVERY TOKEN OF THE ACCOUNT ENDS with a sign-out everywhere, the one waiting for its code among
    # them.
    test "waits for its code no longer once the account is signed out everywhere", %{site: site} do
      user = site |> person() |> enable_authenticator!()
      pressed = user |> emailed_link() |> press()

      :ok = AuthGate.sign_out(user, site.id)

      assert enter_code(pressed, %{totp_code: current_code!(user)}) == :spent
    end

    test "carries the page to come back to through the code step", %{site: site} do
      user = site |> person() |> enable_authenticator!()

      for {return_to, carried} <- [{signed("/buy/x"), "/buy/x"}, {"//evil.example", nil}] do
        pressed =
          user
          |> emailed_link()
          |> press("localhost", "?" <> URI.encode_query(%{"return_to" => return_to}))

        {query, _page} = code_step_page(pressed)
        assert ReturnTo.verify(@endpoint, query["return_to"] || "") == carried
      end
    end

    test "of a master signs nobody in on another site, and is not spent there" do
      other = create_site!(name: "other.test", host: "other.test", active: true)

      SiteState.save(%{
        id: other.id,
        name: other.name,
        host: other.host,
        priority: 0,
        active: true,
        master: false
      })

      for master <- [person(:master), :master |> person() |> enable_authenticator!()] do
        link = emailed_link(master)
        pressed = press(link, "other.test")

        assert redirected_to(pressed) == "/auth/magic-link"
        refute get_session(pressed, "user_token")
        refute get_session(pressed, :master_mode)

        assert link |> press() |> redirected_to() =~ ~r"^/$|second_step="
      end
    end

    # NOT THE VISITOR'S FAULT, so the link is not spent: it signs in once the site takes sign-ins
    # again.
    test "a closed or an offline site turned away still signs in afterwards", %{site: site} do
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      {:ok, _} = Settings.put("auth.allowed_permissions", [], site_id: site.id)

      for {key, said} <- [{"auth.sign_in.closed", "closed"}, {"cms.offline", "offline"}],
          prepared <- [& &1, &enable_authenticator!/1] do
        user = ["probe:role"] |> user_with(site.id) |> prepared.()
        link = emailed_link(user)

        {:ok, _} = Settings.put(key, true, site_id: site.id)
        turned_away = press(link)

        assert redirected_to(turned_away) == "/auth"
        assert Phoenix.Flash.get(turned_away.assigns.flash, :error) =~ said
        refute get_session(turned_away, "user_token")

        {:ok, _} = Settings.put(key, false, site_id: site.id)
        assert link |> press() |> redirected_to() =~ ~r"^/$|second_step="
      end
    end
  end

  # THE MASTERS' SIGN-IN COMES BACK TO THE MASTERS' SIGN-IN PAGE: one opened without
  # `?master_user=true` signs in the site's accounts, and calls a master's right password wrong.
  describe "a sign-in page the masters' sign-in is sent back to" do
    defp as_master(method, path, params) do
      build_conn()
      |> with_host()
      |> Plug.Test.init_test_session(%{master_mode: true})
      |> dispatch(@endpoint, method, path, params)
    end

    test "still asks for the masters' accounts, whatever went wrong" do
      master = :master |> person() |> enable_authenticator!()
      strategy = AshAuthentication.Info.strategy!(User, :password)
      {:ok, reset} = AshAuthentication.Strategy.Password.reset_token_for(strategy, master)

      new_password = %{
        "user" => %{
          "reset_token" => reset,
          "password" => @password,
          "password_confirmation" => @password
        }
      }

      asked = %{"user" => %{"email" => "nobody@example.com"}}

      for {method, route, params, page} <- [
            {:get, "password/sign_in_with_token?token=no", %{}, "/auth"},
            {:post, "magic_link/request", asked, "/auth"},
            {:post, "magic_link", %{"user" => %{"token" => "no"}}, "/auth/magic-link"},
            {:post, "password/reset", new_password, "/auth"},
            {:post, "password/reset", new_password, "/auth/forgot-password"}
          ] do
        conn = as_master(method, "/api/auth/user/" <> route, params)
        address = redirected_to(conn)

        assert address == page <> "?master_user=true"
        landed = open_page(address, "localhost", get_session(conn))
        assert Ash.PlugHelpers.get_tenant(landed) == nil
      end
    end

    test "asks for the site's own accounts when the sign-in did", %{conn: conn} do
      failed = get(conn, "/api/auth/user/password/sign_in_with_token?token=no")
      assert redirected_to(failed) == "/auth"
    end
  end

  # A RESET OR A MAGIC LINK ASKED FOR OVER ITS ROUTE ends with no user signed in, whether or not an
  # account holds the address, and goes back to `/auth` saying neither.
  describe "a reset or a magic link asked for over its route" do
    defp request_over_route(route, email) do
      build_conn()
      |> with_host()
      |> post("/api/auth/user/#{route}", %{"user" => %{"email" => email}})
    end

    test "goes back to sign-in with a message that says nothing about the account" do
      for route <- ["password/reset_request", "magic_link/request"] do
        conn =
          request_over_route(route, "nobody-#{System.unique_integer([:positive])}@example.com")

        assert redirected_to(conn) == "/auth", route

        assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
                 "If an account exists for that email, a link is on its way."
      end
    end

    test "a plugin on AuthController.Success.Requested may word what the visitor is told, or answer instead" do
      register_plugin(
        MishkaCmsCore.Test.Plugins.AuthSuccessRequested,
        "AuthController.Success.Requested"
      )

      email = "someone-#{System.unique_integer([:positive])}@example.com"

      reset = request_over_route("password/reset_request", email)

      assert redirected_to(reset) == "/auth"
      assert Phoenix.Flash.get(reset.assigns.flash, :info) == "A plugin says: check your inbox"

      assert "magic_link/request" |> request_over_route(email) |> redirected_to() == "/help"
    end
  end

  # A SIGN-IN THAT ENDS BACK ON THE SIGN-IN PAGE ENDS ON IT IN THE LANGUAGE THE VISITOR WAS READING,
  # which the last page they read left in the session — whatever URL mode the site is in.
  describe "the sign-in page a visitor is sent back to" do
    setup %{site: site} do
      MishkaCmsCore.DataCase.forget_settings(~w(site.languages site.language_urls), [site.id])

      {:ok, _} =
        MishkaCmsCore.Settings.put("site.languages", ["en", "ar"], site_id: site.id)

      :ok
    end

    defp sent_back(session) do
      build_conn()
      |> with_host()
      |> Plug.Test.init_test_session(session)
      |> post("/api/auth/user/password/reset_request", %{
        "user" => %{"email" => "nobody-#{System.unique_integer([:positive])}@example.com"}
      })
      |> redirected_to()
    end

    test "is in the language the visitor reads, the first one unprefixed", %{site: site} do
      language = MishkaCmsCore.Runtime.Languages.session()

      assert sent_back(%{language => "ar"}) == "/ar/auth"
      assert sent_back(%{language => "en"}) == "/auth"
      assert sent_back(%{}) == "/auth"

      {:ok, _} =
        MishkaCmsCore.Settings.put("site.language_urls", "prefix_all", site_id: site.id)

      assert sent_back(%{language => "ar"}) == "/ar/auth"
      assert sent_back(%{}) == "/en/auth"
    end

    test "is the site's first language for one the site no longer publishes" do
      assert sent_back(%{MishkaCmsCore.Runtime.Languages.session() => "de"}) == "/auth"
    end
  end

  # AN EVENT ONE OF WHOSE PLUGINS IS NOT LOADED answers with the state it was handed, so every way
  # in and out ends as it does with no plugin listening.
  describe "while its plugin events cannot run" do
    test "a password sign-in still writes the session", %{conn: conn, site: site} do
      EventCannotRun.stub!([
        "AuthController.Success.BeforeAuth",
        "AuthController.Success.SignIn",
        "AuthController.Success.AfterAuthentication",
        "AuthController.Success.BeforeRedirect"
      ])

      conn = get(conn, handoff(register_user("unloaded-in@example.com", site.id)))

      assert redirected_to(conn) == "/"
      assert get_session(conn, "user_token")
      assert get_session(conn, :live_socket_id)
      assert Phoenix.Flash.get(conn.assigns.flash, :success) == "You are now signed in"
    end

    test "signing out still ends the session", %{conn: conn, site: site} do
      signed_in = get(conn, handoff(register_user("unloaded-out@example.com", site.id)))
      assert get_session(signed_in, "user_token")

      EventCannotRun.stub!([
        "AuthController.SignOut.BeforeSignOut",
        "AuthController.SignOut.BeforeRedirect"
      ])

      signed_out =
        signed_in |> Phoenix.ConnTest.recycle() |> with_host() |> delete("/auth/sign-out")

      assert redirected_to(signed_out) == "/"
      refute get_session(signed_out, "user_token")
      assert Phoenix.Flash.get(signed_out.assigns.flash, :success) == "You are now signed out"
    end

    test "a sign-in token that does not verify still goes back to sign-in", %{conn: conn} do
      EventCannotRun.stub!([
        "AuthController.Failure.BeforeFailure",
        "AuthController.Failure.InvalidCredentials",
        "AuthController.Failure.BeforeRedirect"
      ])

      conn = get(conn, "/api/auth/user/password/sign_in_with_token?token=not-a-token")

      assert redirected_to(conn) == "/auth"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Incorrect email or password"
      refute get_session(conn, "user_token")
    end

    test "a reset asked for over its route still goes back to sign-in" do
      EventCannotRun.stub!("AuthController.Success.Requested")

      conn =
        build_conn()
        |> with_host()
        |> post("/api/auth/user/password/reset_request", %{
          "user" => %{"email" => "unloaded-#{System.unique_integer([:positive])}@example.com"}
        })

      assert redirected_to(conn) == "/auth"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "If an account exists for that email, a link is on its way."
    end

    test "an offline site still turns back who may not see it", %{conn: conn, site: site} do
      {:ok, _} = MishkaCmsCore.Settings.put("cms.offline", true, site_id: site.id)

      on_exit(fn ->
        MishkaCmsCore.Runtime.States.SettingsState.delete(site.id, "cms.offline")
      end)

      EventCannotRun.stub!("AuthController.Success.Refused")

      conn = get(conn, handoff(user_with(["probe:role"], site.id)))

      assert redirected_to(conn) == "/auth"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "offline"
      refute get_session(conn, :live_socket_id)
    end

    test "a request refused for its rate is still answered with a 429" do
      previous = Application.fetch_env(:mishka_cms_core, AuthRateLimit)
      Application.put_env(:mishka_cms_core, AuthRateLimit, limit: 1)

      on_exit(fn ->
        case previous do
          {:ok, env} -> Application.put_env(:mishka_cms_core, AuthRateLimit, env)
          :error -> Application.delete_env(:mishka_cms_core, AuthRateLimit)
        end
      end)

      EventCannotRun.stub!("auth:request:rate_limited")
      email = "limited-#{System.unique_integer([:positive])}@example.com"

      [_first, second] =
        for _try <- 1..2 do
          build_conn()
          |> with_host()
          |> post("/api/auth/user/password/reset_request", %{"user" => %{"email" => email}})
        end

      assert second.status == 429
      assert [_seconds] = get_resp_header(second, "retry-after")
      assert second.resp_body =~ ~s(id="auth-rate-limited")
    end
  end

  defp register_plugin(module, event) do
    {:ok, _} =
      MishkaInstaller.Event.Event.write(%{
        name: module,
        event: event,
        extension: :mishka_installer,
        status: :started
      })

    :ok = MishkaInstaller.Event.EventHandler.do_compile(event, :start, false)
    on_exit(fn -> MishkaInstaller.Event.Event.unregister(:name, module, false) end)
  end
end
