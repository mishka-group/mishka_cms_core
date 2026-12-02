# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Gettext do
  @moduledoc """
  A module providing Internationalization with a gettext-based API for extensions.

  By using [Gettext](https://hexdocs.pm/gettext), your module compiles translations
  that you can use in your application. To use this Gettext backend module,
  call `use Gettext` and pass it as an option:

      use Gettext, backend: MishkaCmsCore.Gettext

      # Simple translation
      gettext("Here is the string to translate")

      # Plural translation
      ngettext("Here is the string to translate",
               "Here are the strings to translate",
               3)

      # Domain-based translation
      dgettext("errors", "Here is the error message to translate")

  See the [Gettext Docs](https://hexdocs.pm/gettext) for detailed usage.

  The messages are read from `priv/gettext`, which holds the English catalogue only: the `.pot`
  templates and `en/LC_MESSAGES/*.po`.

  ## The site's own catalog

  A site translates in its own Gettext backend, never in a package. Name it once:

      config :mishka_cms_core, :gettext_backend, MyAppWeb.Gettext

  A message this catalog has no translation for in the reader's locale is then looked up in that
  backend, so every word the core, MishkaGervaz and the extensions mark with this backend is
  translated from the site's `priv/gettext`. `mix mishka_cms_core.gettext.collect`, run in the site,
  writes those words into the site's `.pot` files and its `.po` files, for the packages the site
  installed only. With no `:gettext_backend`, or with this module, a missing message reads as its
  own text, interpolated.

  ## Marking the untranslated

  With `config :mishka_cms_core, :gettext_marks_untranslated, true` at compile time, which only the
  test configurations set, a message the locale has no translation for reads as its interpolated text
  behind the marker `"[<locale>] "`, so a test sees that a word went through Gettext in the locale of
  the reader without a `.po` for that locale:

      Gettext.put_locale(MishkaCmsCore.Gettext, "fa")
      dgettext("mishka_gervaz", "Guest") #=> "[fa] Guest"

  The marker applies to every locale except `"en"`, to plural messages, and to text with a missing
  binding, which is still reported as the default does. A message with the context `"alphabet"` is a
  sort key rather than a phrase, so it reads without the marker and with its letters in reverse
  order: a list sorted by it comes out in the reverse of the English order, which tells an order that
  follows the reader's alphabet from one that follows the code or the English text.

  Without the flag, a missing message reads as the site's backend answers it.
  """
  use Gettext.Backend,
    otp_app: :mishka_cms_core,
    priv: "priv/gettext"

  @site_backend Application.compile_env(:mishka_cms_core, :gettext_backend, __MODULE__)
  @marks_untranslated Application.compile_env(
                        :mishka_cms_core,
                        :gettext_marks_untranslated,
                        false
                      )

  @doc """
  The backend a site translates in: `:gettext_backend`, or this module when none is set.
  """
  @spec site_backend() :: module()
  def site_backend, do: @site_backend

  @doc """
  Points the runtime `:gettext_backend` of `app`, a library that translates its words through a
  backend it reads from its own application env (MishkaSlug, Mishka Pay), at this backend, so its
  words read from the site's catalog. A backend the site named for `app` itself is kept. The
  package that uses the library calls it when its application starts:

      MishkaCmsCore.Gettext.route(:mishka_pay)
  """
  @spec route(atom()) :: :ok
  def route(app) when is_atom(app) do
    case Application.fetch_env(app, :gettext_backend) do
      {:ok, _named} -> :ok
      :error -> Application.put_env(app, :gettext_backend, __MODULE__)
    end
  end

  # The site's backend is compiled after the core, as part of the site.
  @compile {:no_warn_undefined, @site_backend}

  if @site_backend != __MODULE__ or @marks_untranslated do
    @impl Gettext.Backend
    def handle_missing_translation(locale, domain, msgctxt, msgid, bindings) do
      answer =
        case @site_backend do
          __MODULE__ -> super(locale, domain, msgctxt, msgid, bindings)
          site -> site.lgettext(locale, domain, msgctxt, msgid, bindings)
        end

      mark(locale, msgctxt, answer)
    end

    @impl Gettext.Backend
    def handle_missing_plural_translation(
          locale,
          domain,
          msgctxt,
          msgid,
          msgid_plural,
          n,
          bindings
        ) do
      answer =
        case @site_backend do
          __MODULE__ ->
            super(locale, domain, msgctxt, msgid, msgid_plural, n, bindings)

          site ->
            site.lngettext(locale, domain, msgctxt, msgid, msgid_plural, n, bindings)
        end

      mark(locale, msgctxt, answer)
    end

    if @marks_untranslated do
      defp mark("en", _msgctxt, answer), do: answer

      defp mark(_locale, "alphabet", {:default, text}), do: {:default, String.reverse(text)}

      defp mark(locale, _msgctxt, {:default, text}), do: {:default, marked(locale, text)}

      defp mark(locale, _msgctxt, {:missing_bindings, incomplete, missing}),
        do: {:missing_bindings, marked(locale, incomplete), missing}

      defp mark(_locale, _msgctxt, answer), do: answer

      defp marked(locale, text), do: "[#{locale}] " <> text
    else
      defp mark(_locale, _msgctxt, answer), do: answer
    end
  end
end
