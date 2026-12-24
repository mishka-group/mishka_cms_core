# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Mail do
  @moduledoc """
  Sending email, for every site through its own provider.

  A consumer — a sign-in sender, a notification channel, an extension — builds a `Swoosh.Email`
  (`email/2` fills the site's sender) and calls `deliver/2` with the site it is for. It never names a
  provider: each site picks one on the settings page's Email tab
  (`mailer.provider`), and providers are `mishka_installer` plugins (`MishkaCmsCore.Mail.Provider`),
  the core's own `Resend` included.

  ## No borrowing

  Each site sends with what it set itself: one with no provider, or one missing its key, sends
  nothing, and never through the master site's or any other's.

  ## The masters' email

  `nil` as the site is a master's own email: their sign-in link, their password reset. Masters sign
  in on the master site only, so it goes out with the master site's provider, key and sender
  (`site/1`), and there are no email settings in Global. A master alone changes the master site's
  email settings (`MishkaCmsCore.Settings.master_writes?/2`) and sends its test email. The rows of
  these emails keep `nil` as their site, so masters alone see them, the test email on the master
  site included.

  ## The path of one email

    1. `"mail:deliver:before"` — a plugin may change the email (`{:reply, %{data | email: email}}`)
       or stop it (`{:reply, :halt, Map.put(data, :suppress, true)}`). A test email passes here too.
    2. A `MishkaCmsCore.Mail.Delivery` row is written: `:queued`, or `:not_configured` with the
       reason, and `"mail:not_configured"` fires.
    3. A `MishkaCmsCore.Mail.Workers.DeliverWorker` job on the `mail` queue sends it — inline under
       `env_test?`. The job carries the email sealed (it may hold a sign-in link) and no key; inside
       the caller's transaction, a rolled-back registration takes its job with it.
    4. The provider answers: the row goes `:sent` and `"mail:delivered"` fires, or the attempt is
       retried while the provider says it may succeed, then the row goes `:failed` and
       `"mail:failed"` fires. Resend's idempotency key keeps a retry from sending twice.

  The three notices are fired with `return: false`. Every job shows on the Activity page under its
  site, and every row on the Email tab.

  ## The sender

  `email/2` fills each site's own `mailer.from`, `mailer.from_name` and `mailer.reply_to`
  (`resolve: :own`). A site that set no address sends from `noreply@` its own domain, never from
  another site's; one that set no name sends under its title.

      Mail.email(site_id, to: "ada@example.com", subject: "Reset your password", html: "<p>…</p>", text: "…")
      |> Mail.deliver(site_id: site_id, purpose: "password_reset")

  ## The record it is about

  `about: {resource, id}` names the record an email is about: the user a sign-in email goes to, an
  extension's order or subscription. The row keeps it (`about_resource`, `about_id`), and the email
  joins that record's story on the Activity page (kind Emails), where an extension's record page can
  show it (`MishkaCmsCore.Activity.RecordEntry`).

  ## Who sent it

  `actor: user` names the user whose action sends the email: an admin who refunds an order, a
  master who sends a test. The row keeps their id (`user_id`), and the email's line on the Activity
  page names them, as every other line of theirs does. An email the system sends on its own (a
  reminder, a sign-in link a visitor asked for) names no actor and reads as System.

  ## History

  A site's emails older than `mailer.history_days` are deleted when it next sends one — work done
  when something changed, never on a timer. An email about a record is part of that record's story,
  so it is kept for `mailer.linked_history_days` instead.
  """

  use Ash.Domain, otp_app: :mishka_cms_core, validate_config_inclusion?: false
  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Mail.{Delivery, Provider}
  alias MishkaCmsCore.Mail.Workers.DeliverWorker
  alias MishkaCmsCore.Runtime.Idna
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings
  alias MishkaInstaller.Event.Hook

  resources do
    resource MishkaCmsCore.Mail.Delivery
  end

  @provider_key "mailer.provider"
  @payload_salt "mishka mail payload"
  @payload_max_age 7 * 86_400
  @error_length 300

  @doc """
  Hands `email` over for `opts[:site_id]` (`nil` for a master's, see "The masters' email").
  `:purpose` (required) says what the email is for — `"password_reset"`, `"magic_link"`, `"confirmation"`, or anything an
  extension sends; `:idempotency_key` names this one email so a retry is never sent twice;
  `:about` (`{resource_module, id}`) names the record the email is about (see "The record it is
  about"); `:actor` is the user whose action sends it (an admin refunding an order), whom the
  Activity page names on the email's line, and none for an email the system sends on its own.

  Returns `{:ok, delivery}` once it is queued (or sent, under `env_test?`), `{:ok, :suppressed}`
  when a plugin stopped it, `{:error, :not_configured}` when the site has no ready provider, or
  `{:error, reason}`. It does not raise: an email is never worth failing the action that sent it.
  """
  @spec deliver(Swoosh.Email.t(), keyword()) ::
          {:ok, Delivery.t() | :suppressed} | {:error, term()}
  def deliver(%Swoosh.Email{} = email, opts) do
    site_id = Keyword.get(opts, :site_id)
    purpose = opts |> Keyword.fetch!(:purpose) |> to_string()

    case before_deliver(email, site_id, purpose) do
      :suppress -> {:ok, :suppressed}
      %Swoosh.Email{} = email -> hand_over(email, site_id, purpose, opts)
    end
  end

  @doc """
  A new email from `site_id` (`nil` for a master's), with `fields` `:to`, `:subject`, `:html`
  and `:text`, and the site's own sender. A missing `:text` is left out, and the provider writes
  one from the HTML.

  The subject and the sender's name are header values, so each line break in them, `\r` or `\n`,
  becomes a space: a name or a title an admin or a buyer typed can never add a header of its own.
  """
  @spec email(String.t() | nil, keyword()) :: Swoosh.Email.t()
  def email(site_id, fields) do
    Swoosh.Email.new()
    |> Swoosh.Email.to(Keyword.fetch!(fields, :to))
    |> Swoosh.Email.from({one_line(from_name(site_id)), from_address(site_id)})
    |> Swoosh.Email.subject(fields |> Keyword.fetch!(:subject) |> one_line())
    |> Swoosh.Email.html_body(Keyword.get(fields, :html))
    |> put_if(&Swoosh.Email.text_body/2, Keyword.get(fields, :text))
    |> put_if(&Swoosh.Email.reply_to/2, reply_to(site_id))
  end

  defp one_line(text) when is_binary(text), do: String.replace(text, ~r/[\r\n]+/, " ")
  defp one_line(other), do: other

  @doc """
  The site whose email settings `site_id`'s email goes out with: the site itself, or for `nil`, a
  master's email, the master site; `nil` while there is none.
  """
  @spec site(String.t() | nil) :: String.t() | nil
  def site(site_id), do: SiteState.or_master(site_id)

  # What the site itself set; `default` while there is no site to read it from.
  defp own(key, default, site_id) do
    case site(site_id) do
      nil -> default
      id -> Settings.get_own(key, default, id)
    end
  end

  @doc """
  The address `site_id` sends from: its own, or `noreply@` the host of its domain — the master
  site's for a master's email. The host is taken alone, with no scheme or port, in ACE form, so a
  `frontend_domain` of `https://app.example.com:8443` sends from `noreply@app.example.com`; an IP
  address or a host with no dot gives a `.test` name (`noreply@localhost.test`).
  """
  @spec from_address(String.t() | nil) :: String.t()
  def from_address(site_id) do
    case own("mailer.from", nil, site_id) do
      address when is_binary(address) and address != "" -> address
      _unset -> "noreply@" <> host(site_id)
    end
  end

  @doc "The name `site_id` sends under."
  @spec from_name(String.t() | nil) :: String.t()
  def from_name(site_id) do
    case own("mailer.from_name", "", site_id) do
      name when is_binary(name) and name != "" -> name
      _unset -> site_name(site_id)
    end
  end

  @doc "Where replies to `site_id`'s email go, or `nil` for the from address."
  @spec reply_to(String.t() | nil) :: String.t() | nil
  def reply_to(site_id) do
    case own("mailer.reply_to", "", site_id) do
      address when is_binary(address) and address != "" -> address
      _unset -> nil
    end
  end

  defp host(site_id) do
    case SiteState.get!(site(site_id)) do
      %{frontend_domain: domain} when is_binary(domain) and domain != "" -> mailbox_domain(domain)
      %{host: host} when is_binary(host) -> mailbox_domain(host)
      _gone -> mailbox_domain("localhost")
    end
  end

  # The host alone of what a site's address writes (`app.example.com:3000`,
  # `https://app.example.com:8443`), in ACE form. An IP address or a host with no dot has no mailbox
  # a provider sends from, so it is a `.test` name, as the installer offers for one.
  defp mailbox_domain(value) do
    value
    |> address_host()
    |> Idna.host()
    |> case do
      {:ok, host} -> named(host, :inet.parse_strict_address(String.to_charlist(host)))
      {:error, _not_a_name} -> "localhost.test"
    end
  end

  defp address_host(value) do
    case String.contains?(value, "://") do
      true -> URI.parse(value).host || ""
      false -> URI.parse("//" <> value).host || ""
    end
  end

  defp named(_host, {:ok, _ip_address}), do: "localhost.test"

  defp named(host, {:error, _not_an_ip}) do
    case String.contains?(host, ".") do
      true -> host
      false -> host <> ".test"
    end
  end

  defp put_if(email, _put, nil), do: email
  defp put_if(email, put, value), do: put.(email, value)

  @doc """
  Sends a test email to `to` for `site_id` now, through its provider, and waits for the answer:
  `{:ok, message_id}` or `{:error, why}` in words for the settings page. Recorded like any other,
  with `opts[:actor]`, the admin who sent it (see "Who sent it"), and on the master site as a
  master's email (see "The masters' email").
  """
  @spec send_test(String.t() | nil, String.t(), keyword()) ::
          {:ok, String.t() | nil} | {:error, String.t()}
  def send_test(site_id, to, opts \\ []) when is_binary(to) do
    with {:ok, to} <- to |> address() |> invalid_address(),
         {:ok, provider} <- provider(site_id),
         %Swoosh.Email{} = email <- before_deliver(test_email(site_id, to), site_id, "test"),
         {:ok, delivery} <-
           record(
             email,
             recorded_on(site_id),
             "test",
             provider.id(),
             :queued,
             nil,
             actor(opts[:actor])
           ) do
      case run(delivery, email, provider, nil) do
        {:ok, message_id} -> {:ok, message_id}
        {:error, reason, _final?} -> {:error, describe(reason)}
      end
    else
      :suppress -> {:error, describe(:suppressed)}
      {:error, reason} -> {:error, describe(reason)}
    end
  end

  # The master site's test goes to a master, whose address its admins are not shown.
  defp recorded_on(site_id) do
    if SiteState.master_site?(site_id), do: nil, else: site_id
  end

  @doc """
  Provider `site_id` sends with, ready to send: `{:ok, module}`, or `{:error, reason}` —
  `:not_configured` (none chosen), `:unknown_provider` (chosen, but its plugin is gone),
  `:cannot_run` (chosen, while the providers' plugins cannot run) or
  `:not_ready` (chosen, but missing what it needs, such as its key).
  """
  @spec provider(String.t() | nil) :: {:ok, module()} | {:error, atom()}
  def provider(site_id) do
    case own(@provider_key, default_provider(), site_id) do
      blank when blank in [nil, "", "none"] ->
        {:error, :not_configured}

      id ->
        with {:ok, provider} <- Provider.fetch(id), do: ready_provider(provider, site(site_id))
    end
  end

  defp ready_provider(provider, site_id) do
    if provider.ready?(site_id), do: {:ok, provider}, else: {:error, :not_ready}
  end

  @doc "Whether `site_id` can send email now."
  @spec configured?(String.t() | nil) :: boolean()
  def configured?(site_id), do: match?({:ok, _}, provider(site_id))

  @doc """
  Why `site_id` can send no email now, in a sentence for the settings page; `nil` while it can.
  """
  @spec not_sending(String.t() | nil) :: String.t() | nil
  def not_sending(site_id) do
    case provider(site_id) do
      {:ok, _provider} -> nil
      {:error, :not_configured} -> gettext("No email provider is chosen.")
      {:error, reason} -> describe(reason)
    end
  end

  @doc """
  The provider a site uses until it picks one: `"none"` — no email — unless the deployment says
  otherwise (`config :mishka_cms_core, :mail_default_provider`, the development mailbox in dev).
  """
  @spec default_provider() :: String.t()
  def default_provider, do: Application.get_env(:mishka_cms_core, :mail_default_provider, "none")

  @doc """
  The settings the Email tab shows on a site: which provider it uses, then every offered provider's
  own, each drawn only while its provider is the one chosen (`MishkaCmsCore.Settings.shown_when/3`).
  Whatever a provider declares, each is a site's own, and a master's alone on the master site.
  Part of `MishkaCmsCore.Settings`' core definitions.
  """
  @spec settings() :: [Settings.definition()]
  def settings do
    providers = Provider.offered()

    [
      Settings.define(@provider_key, :select,
        default: default_provider(),
        category: "email",
        group: gettext_noop("Delivery"),
        scope: :site,
        resolve: :own,
        written_by: :master_on_master_site,
        label: gettext_noop("Email provider"),
        description:
          gettext_noop(
            "What this site sends its email through. A site sends with its own provider and key only, never with another site's."
          ),
        options:
          [{gettext_noop("None — no email is sent"), "none"}] ++ provider_options(providers),
        attention_on_default: default_provider() == "none"
      )
    ] ++
      Enum.flat_map(providers, fn provider ->
        Enum.map(provider.settings(), &provider_setting(&1, provider.id()))
      end)
  end

  defp provider_setting(definition, provider_id) do
    definition
    |> Map.merge(%{scope: :site, resolve: :own, written_by: :master_on_master_site})
    |> Settings.shown_when(@provider_key, provider_id)
  end

  defp provider_options(providers), do: Enum.map(providers, &{&1.label(), &1.id()})

  @doc false
  # Runs one queued delivery: the worker's whole job, and `send_test/2`'s.
  @spec run(Delivery.t(), Swoosh.Email.t(), module(), String.t() | nil, boolean()) ::
          {:ok, String.t() | nil} | {:error, term(), boolean()}
  def run(delivery, email, provider, idempotency_key, last_attempt? \\ true) do
    opts = [idempotency_key: idempotency_key, purpose: delivery.purpose]
    attempts = delivery.attempts + 1

    case provider.deliver(email, site(delivery.site_id), opts) do
      {:ok, message_id} ->
        mark(delivery, %{status: :sent, message_id: message_id, error: nil, attempts: attempts})
        notice("mail:delivered", delivery, %{provider: provider.id(), message_id: message_id})
        {:ok, message_id}

      {:error, reason} ->
        final? = last_attempt? or not provider.retry?(reason)
        status = if final?, do: :failed, else: :queued
        mark(delivery, %{status: status, error: describe(reason), attempts: attempts})
        if final?, do: notice("mail:failed", delivery, %{provider: provider.id(), reason: reason})
        {:error, reason, final?}
    end
  end

  @doc false
  # The worker's way back to the row and the email it carries.
  @spec open(map()) :: {:ok, Delivery.t(), Swoosh.Email.t()} | {:error, term()}
  def open(%{"delivery_id" => id, "email" => sealed} = args) do
    with {:ok, delivery} <- Ash.get(Delivery, id, authorize?: false, tenant: args["site_id"]),
         {:ok, %Swoosh.Email{} = email} <-
           Phoenix.Token.decrypt(endpoint(), @payload_salt, sealed, max_age: @payload_max_age) do
      {:ok, delivery, email}
    else
      {:error, reason} -> {:error, reason}
      _other -> {:error, :unreadable}
    end
  end

  @doc """
  Deletes `site_id`'s emails older than `mailer.history_days`, and those about a record older than
  `mailer.linked_history_days` — every site's for `nil`, when a master's email goes out. Run when a
  site sends, by the job that sent it.
  """
  @spec prune(String.t() | nil) :: :ok
  def prune(site_id) do
    now = DateTime.utc_now()
    days = Settings.get("mailer.history_days", 30)
    linked_days = Settings.get("mailer.linked_history_days", 365)

    Delivery
    |> Ash.Query.for_read(
      :prunable,
      %{
        before: DateTime.add(now, -days * 86_400),
        linked_before: DateTime.add(now, -linked_days * 86_400)
      },
      authorize?: false,
      tenant: site_id
    )
    |> Ash.bulk_destroy(:prune, %{}, authorize?: false, tenant: site_id, return_errors?: true)

    :ok
  end

  @doc false
  @spec not_configured(Delivery.t(), term()) :: :ok
  def not_configured(delivery, reason) do
    mark(delivery, %{status: :not_configured, error: describe(reason)})
    notice("mail:not_configured", delivery, %{reason: reason})
  end

  @doc "A purpose in words, for the history table."
  @spec purpose_label(String.t()) :: String.t()
  def purpose_label("password_reset"), do: gettext("Password reset")
  def purpose_label("magic_link"), do: gettext("Sign-in link")
  def purpose_label("confirmation"), do: gettext("Account confirmation")
  def purpose_label("test"), do: gettext("Test email")

  def purpose_label(purpose),
    do: purpose |> String.replace(["_", ":"], " ") |> String.capitalize()

  @doc "A delivery status in words."
  @spec status_label(atom()) :: String.t()
  def status_label(:sent), do: gettext("Sent")
  def status_label(:queued), do: gettext("Sending")
  def status_label(:not_configured), do: gettext("No provider")
  def status_label(_failed), do: gettext("Failed")

  @doc """
  Why a send failed, in words an admin can act on: the provider's own message where it gave one,
  cut short. Never a key: providers' error bodies do not carry one, and nothing else is shown.
  """
  @spec describe(term()) :: String.t()
  def describe(:not_configured),
    do: gettext("No email provider is set for this site.")

  def describe(:unknown_provider),
    do: gettext("The chosen email provider is not installed or was stopped.")

  def describe(:not_ready),
    do: gettext("The email provider is missing its key or settings.")

  def describe(:cannot_run),
    do: gettext("The email providers' plugins are not loaded, so nothing can be sent.")

  def describe(:invalid_address), do: gettext("That is not an email address.")
  def describe(:suppressed), do: gettext("A plugin stopped this email.")
  def describe(:from_not_set), do: gettext("No \"from\" address is set.")

  def describe({status, %{"message" => message}}) when is_integer(status),
    do: short("#{status}: #{message}")

  def describe({status, body}) when is_integer(status) and is_binary(body),
    do: short("#{status}: #{body}")

  def describe(%{__exception__: true} = error), do: short(Exception.message(error))
  def describe(reason), do: short(inspect(reason))

  defp short(text), do: String.slice(text, 0, @error_length)

  defp hand_over(email, site_id, purpose, opts) do
    origin = Map.merge(about(opts[:about]), actor(opts[:actor]))

    case provider(site_id) do
      {:ok, provider} ->
        with {:ok, delivery} <-
               record(email, site_id, purpose, provider.id(), :queued, nil, origin) do
          dispatch(delivery, email, provider, opts[:idempotency_key])
        end

      {:error, reason} ->
        with {:ok, delivery} <-
               record(email, site_id, purpose, nil, :not_configured, describe(reason), origin),
             do: notice("mail:not_configured", delivery, %{reason: reason})

        Logger.warning(
          "Email not sent: #{reason} (site #{sent_for(site_id)}, purpose #{purpose})"
        )

        {:error, :not_configured}
    end
  end

  defp sent_for(nil), do: "#{inspect(site(nil))}, a master's email"
  defp sent_for(site_id), do: inspect(site_id)

  defp dispatch(delivery, email, provider, idempotency_key) do
    case Application.get_env(:mishka_cms_core, :env_test?, false) do
      true ->
        _answer = run(delivery, email, provider, idempotency_key)
        {:ok, delivery}

      false ->
        %{
          "delivery_id" => delivery.id,
          "site_id" => delivery.site_id,
          "purpose" => delivery.purpose,
          "idempotency_key" => idempotency_key,
          "email" => Phoenix.Token.encrypt(endpoint(), @payload_salt, email)
        }
        |> DeliverWorker.new()
        |> Oban.insert()
        |> case do
          {:ok, _job} -> {:ok, delivery}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  defp before_deliver(email, site_id, purpose) do
    case Hook.call("mail:deliver:before", %{email: email, site_id: site_id, purpose: purpose}) do
      %{suppress: true} -> :suppress
      %{email: %Swoosh.Email{} = changed} -> changed
      _unchanged -> email
    end
  end

  defp record(email, site_id, purpose, provider, status, error, origin) do
    Delivery
    |> Ash.Changeset.for_create(
      :record,
      Map.merge(
        %{
          site_id: site_id,
          purpose: purpose,
          recipient: recipients(email),
          subject: email.subject,
          provider: provider,
          status: status,
          error: error
        },
        origin
      ),
      authorize?: false,
      tenant: site_id
    )
    |> Ash.create(authorize?: false)
  end

  # The record an email is about, as the row keeps it; anything but `{module, id}` names none.
  defp about({resource, id}) when is_atom(resource) and not is_nil(resource) and is_binary(id),
    do: %{about_resource: to_string(resource), about_id: id}

  defp about(_nothing), do: %{}

  # Who sent the email, as the row keeps it; anything but a user with an id is the system.
  defp actor(%{id: id}) when is_binary(id), do: %{user_id: id}
  defp actor(_system), do: %{}

  defp mark(delivery, changes) do
    delivery
    |> Ash.Changeset.for_update(:mark, changes, authorize?: false, tenant: delivery.site_id)
    |> Ash.update(authorize?: false)
  end

  defp notice(event, delivery, extra) do
    Hook.call(
      event,
      Map.merge(
        %{delivery_id: delivery.id, site_id: delivery.site_id, purpose: delivery.purpose},
        extra
      ),
      return: false
    )

    :ok
  end

  defp recipients(%Swoosh.Email{to: to}) do
    to
    |> List.wrap()
    |> Enum.map_join(", ", fn
      {_name, address} -> address
      address -> to_string(address)
    end)
  end

  @doc """
  `value` as an address the mailer can send to or from: `{:ok, address}` with its domain in ACE form
  (`MishkaCmsCore.Runtime.Idna.email/1`), or `{:error, sentence}` saying why for one with no dot in
  its domain, a domain that is not a valid international name, or a part before the `@` that is not
  ASCII. The sentence is untranslated (the `errors` domain, `MishkaCmsCore.Runtime.Idna.message/1`),
  and names no field. The check `mailer.from` and `mailer.reply_to` are saved through, so the
  settings page shows the sentence under the field, and the test email's.

      address("info@Bücher.de")   #=> {:ok, "info@xn--bcher-kva.de"}
      address("info@xn--zz.com")  #=> {:error, "The part after xn-- is not valid Punycode."}
      address("info@example")     #=> {:error, "Write an address such as name@example.com."}
  """
  @spec address(term()) :: {:ok, String.t()} | {:error, String.t()}
  def address(value) when is_binary(value) do
    case Idna.email(value) do
      {:ok, ace} -> mailbox(ace, Regex.match?(~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, ace))
      {:error, reason} -> {:error, Idna.message(reason)}
    end
  end

  def address(_value), do: {:error, Idna.message(:invalid_input)}

  defp mailbox(ace, true), do: {:ok, ace}

  defp mailbox(_ace, false),
    do: {:error, dgettext_noop("errors", "Write an address such as name@example.com.")}

  defp invalid_address({:ok, _address} = ok), do: ok
  defp invalid_address({:error, _sentence}), do: {:error, :invalid_address}

  defp test_email(site_id, to) do
    name = site_name(site_id)

    body =
      gettext_noop(
        "This is a test email from {$site}. If you can read it, email is set up and working."
      )

    # THE SUBJECT AND THE PLAIN TEXT ARE NOT A PAGE: no bidi isolates in them (`Localized.plain/3`).
    email(site_id,
      to: to,
      subject: Localized.plain("default", gettext_noop("Test email from {$site}"), site: name),
      html: "<p>" <> Gettext.gettext(MishkaCmsCore.Gettext, body, site: name) <> "</p>",
      text: Localized.plain("default", body, site: name)
    )
  end

  @doc false
  @spec site_name(String.t() | nil) :: String.t()
  def site_name(site_id) do
    case SiteState.get!(site(site_id)) do
      %{id: id, name: name} -> Settings.get("site.title", name, id)
      _gone -> Settings.get("site.title", "Mishka CMS")
    end
  end

  @doc """
  Whom a master's email was sent for, for the email history and the Activity page: the master
  site's name, marked as the masters' so it is not read as one of that site's own.
  """
  @spec masters_label() :: String.t()
  def masters_label do
    case SiteState.get_by_master!() do
      %{name: name} -> gettext("{$site} (masters)", site: name)
      nil -> gettext("Masters")
    end
  end

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)
end
