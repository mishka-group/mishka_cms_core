# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.AuthController do
  @moduledoc """
  Authentication controller for MishkaCms user authentication workflows.

  Handles authentication success/failure scenarios and session management using
  the AshAuthentication framework. Provides a seamless user experience with
  intelligent redirects, contextual messaging, and secure session handling.

  ## Key Features

  - **Multi-Activity Support**: Handles various authentication activities (sign-in, password reset, email confirmation)
  - **Smart Redirects**: Returns users to their intended destination after authentication
  - **Contextual Messaging**: Activity-specific success and error messages
  - **Session Management**: Secure session storage and cleanup
  - **Error Handling**: Comprehensive error categorization with user-friendly messages
  - **Security-First**: Proper session invalidation and secure sign-out

  ## Authentication Activities

  The controller handles multiple authentication scenarios:
  - **Sign In**: Standard email/password authentication
  - **Email Confirmation**: New user email verification
  - **Password Reset**: Secure password reset workflow
  - **Sign Out**: Session termination and cleanup, back to the page signed out from

  An email confirmed by somebody who is signed in opens no session: the link confirms the account
  its token names, and the session stays the one they had, of that account or of another.

  ## Success Flow

  Authentication success triggers:
  1. **Return Path Resolution**: Verifies the signed `return_to` token, or defaults to home
  2. **Session Management**: Stores user authentication state
  3. **User Assignment**: Sets current user in connection assigns
  4. **Activity Messaging**: Displays appropriate success message
  5. **Redirect**: Returns user to intended destination

  ## Failure Flow

  Authentication failures provide:
  1. **Error Categorization**: Specific error type identification
  2. **User-Friendly Messages**: Clear, actionable error descriptions
  3. **Secure Redirects**: Returns to sign-in page for retry
  4. **Context Preservation**: Maintains user workflow state

  ## Session Security

  - **Secure Storage**: Uses AshAuthentication session management
  - **Session Cleanup**: Proper session termination on sign-out
  - **Live Sockets Named**: The session carries a `live_socket_id`, so every LiveView the browser
    goes on to open can be cut the moment this account's authentication or authorization changes —
    see `MishkaCmsCore.Accounts.LiveSockets`
  - **Return Path Never Stored**: The destination travels as a `MishkaCmsCoreWeb.ReturnTo` token, so
    the session holds nothing to clean up. A sign-out follows one the same way (the site header's
    Sign out signs the page it is on), and goes home without one
  - **Second Factor**: An account with an authenticator gets a session only after its code
    (`MishkaCmsCore.Accounts.SecondFactor`). The password sign-in asks for it itself; a provider's
    and a sign-in link's go on to the sign-in page's code step with a token that signs nobody in;
    any other way in ends on the sign-in page with its token revoked
  - **Accounts Kept**: On the master site, a sign-in that asked for the masters' accounts
    (`?master_user=true`) comes back to a sign-in page that still does, whatever it is told there;
    every other site signs in its own accounts only
  - **XSS Prevention**: Secure session handling prevents cross-site attacks

  ## Error Message Examples

  ### Email Confirmation Required
  ```
  "You have already signed in another way, but have not confirmed your account.
  You can confirm your account using the link we sent to you, or by resetting your password."
  ```

  ### Invalid Credentials
  ```
  "Incorrect email or password"
  ```

  ### An Emailed Link Spent Or Ended
  ```
  "This sign-in link was used already or has ended. Send yourself a new one."
  ```
  Sent to the page that sends a new one, with the `return_to` the link carried.

  ## Success Message Examples

  - **Email Confirmation**: "Your email address has now been confirmed"
  - **Password Reset**: "Your password has successfully been reset", or "Your password is set." for
    an account that had none, or from a link mailed with `setup: true`
    (`MishkaCmsCore.Accounts.Helper.auth_link/5`)
  - **Sign In**: "You are now signed in"
  - **Sign Out**: "You are now signed out"

  ## Security Considerations

  - **Session Security**: Proper session invalidation prevents session hijacking
  - **CSRF Protection**: Integration with Phoenix CSRF protection
  - **Secure Redirects**: Only a path this application signed is redirected to, so a `return_to`
    anyone writes into the URL cannot open-redirect
  - **Error Information**: Limited error details prevent user enumeration
  - **Rate Limiting**: Signing in and the reset and sign-in link requests are limited per address and
    per account; a refused one is answered `429` with a page saying how long to wait — see
    `MishkaCmsCore.Accounts.AuthRateLimit`

  ## Integration with AshAuthentication

  Leverages AshAuthentication.Phoenix.Controller for:
  - **Automatic Route Generation**: Standard authentication routes
  - **Session Management**: Secure session storage and retrieval
  - **Error Handling**: Comprehensive error categorization
  - **Activity Tracking**: Different authentication activity types

  ## User Experience Features

  - **Seamless Flow**: Users return to intended destination after authentication
  - **Clear Messaging**: Activity-specific success and error messages
  - **Progressive Enhancement**: Works with and without JavaScript
  - **Accessibility**: Screen reader friendly messaging

  ## Production Considerations

  - **Monitoring**: Track authentication success/failure rates
  - **Rate Limiting**: Implement authentication attempt rate limiting
  - **Audit Logging**: Log authentication events for security analysis
  - **Session Management**: Monitor session lifecycle and cleanup
  - **Error Tracking**: Monitor authentication errors for security threats
  - **Performance**: Optimize redirect performance for user experience

  ## Customization Points

  - **Return Path Logic**: Customize redirect destination logic
  - **Message Customization**: Modify success/error messages
  - **Session Storage**: Customize session key names and storage
  - **Error Handling**: Add additional error categorization
  - **Analytics Integration**: Add authentication event tracking

  ## Multi-tenant Considerations

  - **Site Context**: Authentication respects current site context
  - **User Scoping**: Users may have different permissions per site
  - **Session Isolation**: Sessions respect tenant boundaries
  - **Redirect Handling**: Return paths respect site routing
  """
  # Phoenix.Controller directly rather than the host's `:controller`: that one also imports Inertia,
  # which is the application's dependency, not this library's.
  use Phoenix.Controller, formats: [:html, :json]
  use AshAuthentication.Phoenix.Controller
  use Gettext, backend: MishkaCmsCore.Gettext

  import Plug.Conn

  # Extensions compile before the host's router exists, so `~p` is unavailable here.
  import MishkaCmsCore.Helpers, only: [path: 2]

  alias MishkaCmsCore.Accounts.{
    AuthGate,
    AuthRateLimit,
    CaptchaCheck,
    LiveSockets,
    SecondFactor,
    SocialSignIn,
    Token
  }

  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.Plugs.{AuthRateLimitPlug, SiteLookupPlug}
  alias MishkaCmsCore.Runtime.SiteAvailability
  alias MishkaCmsCoreWeb.ReturnTo
  alias MishkaInstaller.Event.Hook

  # The strategy every sign-in provider signs in with (`MishkaCmsCore.Accounts.ProviderStrategy`).
  @provider_strategies MishkaCmsCore.Accounts.User
                       |> AshAuthentication.Info.authentication_strategies()
                       |> Enum.filter(&is_struct(&1, MishkaCmsCore.Accounts.ProviderStrategy))
                       |> Enum.map(& &1.name)

  # Whose session the sign-out clears: AshAuthentication enumerates that app's authenticated resources
  # to revoke their tokens, and they are declared under the HOST's `:ash_domains`.
  @host_app Application.compile_env!(:mishka_cms_core, :host_app)

  # NOBODY SIGNED IN: a reset or a magic link was asked for over its route, which ends here with no
  # user whether or not an account holds the address. The answer says neither, as the `/auth` forms'
  # does. `AuthController.Success.Requested` may word it, or answer with a redirect of its own.
  def success(conn, activity, nil, _token) do
    %{
      conn: conn,
      activity: activity,
      message: gettext("If an account exists for that email, a link is on its way.")
    }
    |> then(&Hook.call("AuthController.Success.Requested", &1))
    |> then(fn
      %{conn: %Plug.Conn{halted: true} = conn} ->
        conn

      data ->
        data.conn
        |> put_flash(:info, data.message)
        |> redirect(to: sign_in_page(data.conn))
    end)
  end

  # A CONFIRMATION LINK OPENED WHILE SIGNED IN confirms the account its token names and leaves the
  # session as it was, so nobody is moved into another account by a link. Only the account's own
  # session is told that its address is confirmed.
  def success(
        %{assigns: %{current_user: %{id: signed_in}}} = conn,
        {:confirm_new_user, :confirm},
        user,
        token
      ) do
    if is_binary(token), do: Token.revoke_unissued(token)
    return_to = landing(conn)

    message =
      case user.id do
        ^signed_in ->
          gettext("Your email address has now been confirmed")

        _another ->
          gettext(
            "The account this link was sent for is now confirmed. You stay signed in to yours."
          )
      end

    %{message: said} =
      Hook.call("AuthController.Success.EmailConfirmed", %{
        conn: conn,
        user: user,
        message: message
      })

    :telemetry.execute(
      [:mishka_cms, :auth, :activity],
      %{count: 1},
      %{activity_type: :email_confirmation, user_id: user.id, return_path: return_to}
    )

    conn
    |> put_flash(:success, said)
    |> redirect(to: return_to)
  end

  def success(conn, activity, user, token) do
    cond do
      refused?(conn, user) -> refuse(conn, user)
      code_step?(activity, user) -> code_step(conn, user, token)
      second_factor_skipped?(activity, user) -> second_factor_owed(conn, token)
      sign_in_closed?(activity, user) -> sign_in_closed(conn, activity, token)
      true -> signed_in(conn, activity, user, token)
    end
  end

  # A PROVIDER'S SIGN-IN OF AN ACCOUNT WITH AN AUTHENTICATOR goes on to the sign-in page's code step
  # with a token that only waits for the code (`MishkaCmsCore.Accounts.SecondFactor.Pending`),
  # and no session.
  defp code_step?({strategy, :callback}, user) when strategy in @provider_strategies,
    do: SecondFactor.asked?(user)

  defp code_step?(_activity, _user), do: false

  defp code_step(conn, user, token) do
    if is_binary(token), do: Token.revoke_unissued(token)

    case SecondFactor.Pending.token(user) do
      {:ok, pending} ->
        query = conn |> return_query() |> Map.put("second_step", pending)
        redirect(conn, to: sign_in_page(conn, "", query))

      {:error, _error} ->
        second_factor_owed(conn, nil)
    end
  end

  # A WAY IN THAT ASKED NO AUTHENTICATOR CODE opens no session for an account that has one. A sign-in
  # link is refused before it gets here and goes on to the code step (`not_taken/3`); a password
  # reset of such an account ends on the sign-in page instead, and the token it was handed is revoked.
  defp second_factor_skipped?({:password, how}, _user)
       when how in [:sign_in, :sign_in_with_token],
       do: false

  defp second_factor_skipped?(_activity, user), do: SecondFactor.asked?(user)

  defp second_factor_owed(conn, token) do
    if is_binary(token), do: Token.revoke_unissued(token)

    conn
    |> put_flash(
      :info,
      gettext("Sign in with your password and the code from your authenticator app.")
    )
    |> redirect(to: sign_in_page(conn))
  end

  # A CONFIRMED EMAIL, A NEW PASSWORD OR A NEW ACCOUNT stays done while sign-in is closed, but opens
  # no session for whom the gate keeps out. The other ways in ask the gate at their own action
  # (`MishkaCmsCore.Accounts.AuthGate`).
  defp sign_in_closed?({strategy, how}, user)
       when {strategy, how} in [
              {:confirm_new_user, :confirm},
              {:password, :reset},
              {:password, :register}
            ],
       do: AuthGate.check([:sign_in], user.site_id, %{user: user}) != :ok

  defp sign_in_closed?(_activity, _user), do: false

  defp sign_in_closed(conn, activity, token) do
    if is_binary(token), do: Token.revoke_unissued(token)

    conn
    |> put_flash(:info, done_text(activity) <> " " <> AuthGate.describe(:sign_in).text)
    |> redirect(to: sign_in_page(conn))
  end

  defp done_text({:confirm_new_user, :confirm}),
    do: gettext("Your email address has now been confirmed.")

  defp done_text({:password, :reset}), do: gettext("Your password has been changed.")
  defp done_text({:password, :register}), do: gettext("Your account has been made.")

  # THE SIGN-IN PAGE IN THE LANGUAGE THE VISITOR READS PAGES IN — the one the last page they read
  # left in the session (`MishkaCmsCore.Runtime.Plugs.LanguagePlug`), so a sign-in started on
  # `/ar/auth` comes back to `/ar/auth`. `under` is a page under it (`"/magic-link"`).
  #
  # FOR THE ACCOUNTS THE SIGN-IN ASKED FOR: the master site forgets a master sign-in when a sign-in
  # page is opened without `?master_user=true` (`SiteLookupPlug`), which would then take the right
  # password of a master for a wrong one of the site's. Every other site ignores the flag, so it is
  # never sent there.
  defp sign_in_page(conn, under \\ "", query \\ %{}) do
    site_id =
      case conn.assigns[:current_site] do
        %{id: id} -> id
        _no_site -> nil
      end

    address =
      path(conn, SiteLookupPlug.auth_address(get_session(conn, Languages.session()), site_id))

    case Map.merge(query, accounts(conn)) do
      none when none == %{} -> address <> under
      query -> address <> under <> "?" <> URI.encode_query(query)
    end
  end

  defp accounts(%{assigns: %{current_site: %{master: true}}} = conn),
    do: if(get_session(conn, :master_mode) == true, do: %{"master_user" => "true"}, else: %{})

  defp accounts(_not_the_master_site), do: %{}

  # The `return_to` the request carried, when this application signed it.
  defp return_query(%{params: %{"return_to" => return_to}} = conn) do
    if ReturnTo.verify(conn, return_to), do: %{"return_to" => return_to}, else: %{}
  end

  defp return_query(_conn), do: %{}

  # AN OFFLINE SITE SIGNS IN ONLY THOSE WHO MAY SEE IT. Every way in ends here — password, magic
  # link, password reset, OAuth, `?master_user=true` — so this is the one place that has to ask. An
  # inactive site never gets this far: `SiteLookupPlug` answers its address before any route.
  defp refused?(%{assigns: %{current_site: %{id: site_id}}}, user),
    do: not SiteAvailability.allowed?(site_id, user)

  defp refused?(_no_site, _user), do: false

  # `AuthController.Success.Refused` may word the message, or answer with a redirect of its own.
  defp refuse(conn, user) do
    %{
      conn: conn,
      user: user,
      message: gettext("This site is offline. Only its administrators can sign in.")
    }
    |> then(&Hook.call("AuthController.Success.Refused", &1))
    |> then(fn
      %{conn: %Plug.Conn{halted: true} = conn} ->
        conn

      data ->
        data.conn
        |> put_flash(:error, data.message)
        |> redirect(to: sign_in_page(data.conn))
    end)
  end

  defp signed_in(conn, activity, user, _token) do
    :telemetry.span(
      [:mishka_cms, :auth, :success],
      %{activity: inspect(activity), user_id: user.id},
      fn ->
        conn =
          %{conn: conn, user: user, activity: activity}
          |> then(&Hook.call("AuthController.Success.BeforeAuth", &1))
          |> Map.get(:conn)

        return_to = landing(conn)

        {activity_type, message} =
          case activity do
            {:confirm_new_user, :confirm} ->
              %{
                conn: conn,
                user: user,
                message: gettext("Your email address has now been confirmed")
              }
              |> then(&Hook.call("AuthController.Success.EmailConfirmed", &1))
              |> then(&{:email_confirmation, &1.message})

            {:password, :reset} ->
              %{conn: conn, user: user, message: reset_message(conn, user)}
              |> then(&Hook.call("AuthController.Success.PasswordReset", &1))
              |> then(&{:password_reset, &1.message})

            _ ->
              %{conn: conn, user: user, message: gettext("You are now signed in")}
              |> then(&Hook.call("AuthController.Success.SignIn", &1))
              |> then(&{:sign_in, &1.message})
          end

        :telemetry.execute(
          [:mishka_cms, :auth, :activity],
          %{count: 1},
          %{activity_type: activity_type, user_id: user.id, return_path: return_to}
        )

        result =
          %{conn: conn, user: user, activity: activity_type}
          |> then(&Hook.call("AuthController.Success.AfterAuthentication", &1))
          |> then(&%{conn: &1.conn, user: user, return_to: return_to, message: message})
          |> then(&Hook.call("AuthController.Success.BeforeRedirect", &1))
          |> then(fn data ->
            data.conn
            |> store_in_session(user)
            |> put_session(:live_socket_id, LiveSockets.live_socket_id(user))
            |> assign(:current_user, user)
            |> put_flash(:success, data.message)
            |> redirect(to: data.return_to)
          end)

        {result, %{}}
      end
    )
  end

  # SOMEWHERE ON THIS SITE, OR NOWHERE. `return_to` is a token `MishkaCmsCoreWeb.ReturnTo` signed over
  # a path the router matched, so nothing anyone writes into the URL is followed: whatever does not
  # verify goes home.
  defp landing(conn), do: ReturnTo.verify(conn, conn.params["return_to"]) || path(conn, "/")

  # A FIRST PASSWORD, NOT A RESET: an account that had none (a buyer's who paid as a guest), or a
  # link its maker mailed with `setup: true` for an account it gave a random password
  # (`MishkaCmsCore.Accounts.Helper.auth_link/5`), whose signed `return_to` says so.
  defp reset_message(_conn, %{__metadata__: %{first_password?: true}}),
    do: gettext("Your password is set.")

  defp reset_message(conn, _user) do
    if ReturnTo.setup?(conn, conn.params["return_to"]),
      do: gettext("Your password is set."),
      else: gettext("Your password has successfully been reset")
  end

  # A sign-in or a request refused for its rate is answered with how long to wait, not as a wrong
  # password — see `MishkaCmsCore.Accounts.AuthRateLimit`.
  def failure(conn, activity, reason) do
    case AuthRateLimit.limited(reason) do
      nil -> not_taken(conn, activity, reason)
      limited -> rate_limited(conn, limited)
    end
  end

  # A SIGN-IN LINK ITS ACTION REFUSED IS NOT SPENT, and still names its account: one with an
  # authenticator goes on to the code step, where the link is spent, and one an offline site does not
  # let in is told so. The gate was asked before the authenticator, so a closed sign-in is said first.
  defp not_taken(conn, {:magic_link, :sign_in} = activity, reason) do
    link = link_token(conn.params)

    case SecondFactor.Pending.linked(link, Ash.PlugHelpers.get_tenant(conn)) do
      {:ok, user} ->
        cond do
          refused?(conn, user) -> refuse(conn, user)
          SecondFactor.refusal(reason) == :password -> link_code_step(conn, user, link)
          true -> failed(conn, activity, reason)
        end

      :error ->
        failed(conn, activity, reason)
    end
  end

  defp not_taken(conn, activity, reason), do: failed(conn, activity, reason)

  defp link_token(%{"user" => %{"token" => link}}), do: link
  defp link_token(params), do: params["token"]

  defp link_code_step(conn, user, link) do
    case Token.revoke(link) do
      :ok -> code_step(conn, user, nil)
      {:error, _not_spent} -> second_factor_owed(conn, nil)
    end
  end

  # `auth:request:rate_limited` hears it first, and a plugin that halts the conn answers instead.
  # sobelow_skip ["XSS.SendResp"]
  # `rate_limited_page/2` escapes its title and text; the rest is the sign-in route and the
  # server-minted CSP nonce.
  defp rate_limited(conn, limited) do
    conn =
      Hook.call("auth:request:rate_limited", conn,
        meta: Map.put(limited, :site, conn.assigns[:current_site])
      )

    if conn.halted,
      do: conn,
      else:
        conn
        |> AuthRateLimitPlug.put_refusal_headers(limited.retry_after)
        |> put_resp_content_type("text/html")
        |> send_resp(429, rate_limited_page(conn, limited))
        |> halt()
  end

  # THE NONCE COMES OFF THE CONN, as the maintenance page's does: this is a whole document written
  # here, and nothing else marks its `<style>` as ours.
  defp rate_limited_page(conn, limited) do
    %{title: title, text: text} = AuthRateLimit.describe(limited)
    title = Plug.HTML.html_escape(title)
    text = Plug.HTML.html_escape(text)
    nonce = conn.assigns[:csp_nonce]

    """
    <!DOCTYPE html>
    <html>
      <head>
        <title>#{title}</title>
        <style#{if is_binary(nonce), do: ~s( nonce="#{nonce}"), else: ""}>
          body {
            font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
            text-align: center;
            padding: 50px;
            background-color: #f5f5f5;
            color: #333;
          }
          .container {
            max-width: 600px;
            margin: 0 auto;
            background: white;
            padding: 40px;
            border-radius: 8px;
            box-shadow: 0 2px 4px rgba(0, 0, 0, 0.1);
          }
          h1 { color: #c0473d; margin-bottom: 20px; }
          p { color: #666; line-height: 1.6; }
          a { color: #2980b9; }
        </style>
      </head>
      <body>
        <div class="container" id="auth-rate-limited">
          <h1>#{title}</h1>
          <p>#{text}</p>
          <p><a href="#{sign_in_page(conn)}">#{gettext("Back to sign in")}</a></p>
        </div>
      </body>
    </html>
    """
  end

  defp failed(conn, activity, reason) do
    :telemetry.span(
      [:mishka_cms, :auth, :failure],
      %{activity: inspect(activity)},
      fn ->
        conn =
          %{conn: conn, activity: activity, reason: reason}
          |> then(&Hook.call("AuthController.Failure.BeforeFailure", &1))
          |> Map.get(:conn)

        {failure_type, message} = failure_message(conn, activity, reason)

        reason_module =
          case reason do
            %{__struct__: module} -> to_string(module)
            _ -> "unknown"
          end

        :telemetry.execute(
          [:mishka_cms, :auth, :failure_reason],
          %{count: 1},
          %{failure_type: failure_type, activity: inspect(activity), reason_module: reason_module}
        )

        result =
          %{
            conn: conn,
            message: message,
            redirect_to: failure_page(conn, failure_type),
            failure_type: failure_type
          }
          |> then(&Hook.call("AuthController.Failure.BeforeRedirect", &1))
          |> then(fn data ->
            data.conn
            |> put_flash(:error, data.message)
            |> redirect(to: data.redirect_to)
          end)

        {result, %{}}
      end
    )
  end

  # A WAY IN THE SITE HAS CLOSED, said as itself rather than as a wrong password — the refusal comes
  # only after the password or the token was right. See `MishkaCmsCore.Accounts.AuthGate`.
  #
  # AN AUTHENTICATOR CODE STILL OWED, likewise: a password posted without its code. See
  # `MishkaCmsCore.Accounts.SecondFactor`.
  #
  # A CAPTCHA NOT PASSED, likewise, and before either: the refusal comes before the password is
  # checked. See `MishkaCmsCore.Accounts.CaptchaCheck`.
  defp failure_message(conn, activity, reason) do
    case SocialSignIn.refusal(reason) do
      %{reason: refused} -> {:social_sign_in, social_text(refused)}
      nil -> refusal_message(conn, activity, reason)
    end
  end

  defp social_text(reason) do
    %{title: title, text: text} = SocialSignIn.describe(reason)
    "#{title}. #{text}"
  end

  defp refusal_message(conn, activity, reason) do
    with nil <- CaptchaCheck.refusal(reason),
         nil <- AuthGate.refusal(reason),
         nil <- SecondFactor.refusal(reason) do
      credentials_failure(conn, activity, reason)
    else
      %{reason: captcha} -> {:captcha, captcha_text(captcha)}
      %{action: action} -> closed_failure(conn, activity, reason, action)
      second_factor -> {:second_factor, second_factor_text(second_factor)}
    end
  end

  defp captcha_text(reason) do
    %{title: title, text: text} = CaptchaCheck.describe(reason)
    "#{title}. #{text}"
  end

  defp second_factor_text(reason) do
    %{title: title, text: text} = SecondFactor.describe(reason)
    "#{title}. #{text}"
  end

  defp closed_failure(conn, activity, reason, action) do
    %{title: title, text: text} = AuthGate.describe(action)

    %{conn: conn, activity: activity, reason: reason, message: "#{title}. #{text}"}
    |> then(&Hook.call("AuthController.Failure.Closed", &1))
    |> then(&{:auth_closed, &1.message})
  end

  defp credentials_failure(conn, activity, reason) do
    case {activity, reason} do
      {_,
       %AshAuthentication.Errors.AuthenticationFailed{
         caused_by: %Ash.Error.Forbidden{
           errors: [%AshAuthentication.Errors.CannotConfirmUnconfirmedUser{}]
         }
       }} ->
        msg =
          gettext(
            "You have already signed in another way, but have not confirmed your account. You can confirm your account using the link we sent to you, or by resetting your password."
          )

        %{conn: conn, activity: activity, reason: reason, message: msg}
        |> then(&Hook.call("AuthController.Failure.UnconfirmedUser", &1))
        |> then(&{:unconfirmed_user, &1.message})

      # AN EMAILED LINK SPENT OR ENDED — opened twice, or after its time — says so, and sends the
      # visitor where a new one is asked for (`failure_page/2`), not that a password was wrong.
      {{:magic_link, _phase}, _reason} ->
        spent_link(
          conn,
          activity,
          reason,
          :magic_link_spent,
          gettext("This sign-in link was used already or has ended. Send yourself a new one.")
        )

      {{:password, :reset}, _reason} ->
        spent_link(
          conn,
          activity,
          reason,
          :reset_link_spent,
          gettext(
            "This link to set your password was used already or has ended. Ask for a new one."
          )
        )

      {{:confirm_new_user, _phase}, _reason} ->
        spent_link(
          conn,
          activity,
          reason,
          :confirm_link_spent,
          confirm_spent_message(conn)
        )

      # A PROVIDER'S SIGN-IN THAT DID NOT FINISH — cancelled there, expired, or the site does not
      # offer it — says so, not that a password was wrong.
      {{strategy, _phase}, _reason} when strategy in @provider_strategies ->
        %{
          conn: conn,
          activity: activity,
          reason: reason,
          message: gettext("Signing in with that service did not finish. Try again.")
        }
        |> then(&Hook.call("AuthController.Failure.Provider", &1))
        |> then(&{:provider, &1.message})

      _ ->
        %{
          conn: conn,
          activity: activity,
          reason: reason,
          message: gettext("Incorrect email or password")
        }
        |> then(&Hook.call("AuthController.Failure.InvalidCredentials", &1))
        |> then(&{:invalid_credentials, &1.message})
    end
  end

  defp confirm_spent_message(%{assigns: %{current_user: %{id: _signed_in}}}),
    do: gettext("This confirmation link was used already or has ended. You are still signed in.")

  defp confirm_spent_message(_nobody_signed_in),
    do:
      gettext(
        "This confirmation link was used already or has ended. Sign in, or ask for a sign-in link."
      )

  # `AuthController.Failure.SpentLink` may word it.
  defp spent_link(conn, activity, reason, failure_type, message) do
    %{conn: conn, activity: activity, reason: reason, message: message}
    |> then(&Hook.call("AuthController.Failure.SpentLink", &1))
    |> then(&{failure_type, &1.message})
  end

  # A SPENT LINK IS ANSWERED WHERE A NEW ONE IS ASKED FOR, with the `return_to` it carried, so the
  # new link lands where the old one would have: the sign-in link page for a sign-in link, the
  # forgot-password page for a reset. Somebody signed in who opened a spent confirmation link lands
  # where a good one would have taken them, as the sign-in page is not for them. Anything else goes
  # back to sign in.
  defp failure_page(conn, :magic_link_spent), do: asking_again(conn, "/magic-link")
  defp failure_page(conn, :reset_link_spent), do: asking_again(conn, "/forgot-password")

  defp failure_page(%{assigns: %{current_user: %{id: _signed_in}}} = conn, :confirm_link_spent),
    do: landing(conn)

  defp failure_page(conn, _failure_type), do: sign_in_page(conn)

  defp asking_again(conn, page), do: sign_in_page(conn, page, return_query(conn))

  def sign_out(conn, _params) do
    user_id =
      case conn.assigns[:current_user] do
        %{id: id} -> id
        _ -> "anonymous"
      end

    :telemetry.span(
      [:mishka_cms, :auth, :sign_out],
      %{user_id: user_id},
      fn ->
        conn =
          %{conn: conn, user_id: user_id}
          |> then(&Hook.call("AuthController.SignOut.BeforeSignOut", &1))
          |> Map.get(:conn)

        # BACK TO THE PAGE SIGNED OUT FROM, or home: the same signed `return_to` a sign-in follows. A
        # page only a signed-in visitor may open then sends them to sign in, as it would anyone.
        return_to = landing(conn)

        :telemetry.execute(
          [:mishka_cms, :auth, :sign_out_event],
          %{count: 1},
          %{user_id: user_id, session_cleared: true}
        )

        result =
          %{
            conn: conn,
            user_id: user_id,
            return_to: return_to,
            message: gettext("You are now signed out")
          }
          |> then(&Hook.call("AuthController.SignOut.BeforeRedirect", &1))
          |> then(fn data ->
            data.conn
            |> clear_session(@host_app)
            |> delete_session(:live_socket_id)
            |> disconnect_live_sockets(data.user_id)
            |> put_flash(:success, data.message)
            |> redirect(to: data.return_to)
          end)

        {result, %{}}
      end
    )
  end

  # EVERY TAB, NOT THE ONE THAT ASKED. Clearing the session ends this request's authentication, and
  # the cookie is the browser's, so the other tabs lose it too — but a LiveView already connected
  # keeps running on the process it mounted, with the user it read then, until something ends it.
  # This is that something; see `MishkaCmsCore.Accounts.LiveSockets`.
  #
  # `sign_out/2` answers whoever asks for it, signed in or not, and the telemetry above says
  # "anonymous" for the second kind — nobody's sockets to cut.
  defp disconnect_live_sockets(conn, "anonymous"), do: conn

  defp disconnect_live_sockets(conn, user_id) do
    LiveSockets.disconnect(user_id)
    conn
  end
end
