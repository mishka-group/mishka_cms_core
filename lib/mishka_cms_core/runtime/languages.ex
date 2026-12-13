# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Languages do
  @moduledoc """
  The languages a site publishes in, and what the runtime makes of a path segment that names one.

  ## The site's list

  `site.languages` is a setting a site may override — see `MishkaCmsCore.Settings` — holding codes:
  `["en", "ar", "pt-BR"]`. A site that sets none reads the global value, and a global that sets none
  reads `default/0`.

  ## A code is a language tag

  Every code is stored as Localize's canonical BCP 47 tag (`canonical/1`): `pt-BR`, `zh-Hant`,
  `sr-Latn`, `he` for the alias `iw`. What a person types is turned into that form when it is saved,
  and a code CLDR does not know (`xx`), a name (`English`) or a tag that carries more than a language
  (`en-u-nu-arab`) is refused. An address names a language by the lower-case form of its tag
  (`segment/1`, as `Localize.Routes.Prefix` writes it), so `pt-BR` pages live under `/pt-br/...`.

  ## What a master allows, and what a master requires

  Two master-only global settings bound every site's list — see `allowed/0` and `required/0`. A
  site may list only allowed languages (all of them, while none is set), and every required one is
  part of every site's list whether the site listed it or not. `site/1` answers with both applied, so
  every reader — routing, the language plug, `t/1`, the translations admin — sees the same list.

  ## A capture named `lang`

  A page stored at `/:lang/about` answers `/ar/about` only when `ar` is one of its site's languages.
  Without that check the capture takes anything — `/xyz/about`, `/favicon.ico/about` — and the page
  renders as though it had been written in a language nobody wrote it in. So
  `MishkaCmsCore.Runtime.States.WebRunTimeMetaDataState` asks `admitted/3` before it keeps a match,
  and a request whose `lang` is not the site's falls through to the next pattern, or to the 404.

  Wherever the capture sits: `/docs/:lang/:section` and `/shop/:category/:lang` are checked the same
  way, and so is a `*lang` rest capture. No other capture name is ever checked against languages.

  ## Failing safe

  A list that cannot be read — no such site, a value that is not a list, a cache that is not there —
  is `default/0`. So is one with nothing usable left in it, because a site that answers no language
  at all would 404 every page that has a `lang` in its path. Each code is read through `canonical/1`,
  and anything that is not a language is dropped rather than admitted. The settings page refuses to
  store such a list (`valid?/1`); this is for one that reached the store some other way.

  ## Public addresses

  `site.language_urls` decides how an address names its language — see `url_mode/1`. Every public
  address the CMS builds comes out of `url/3`, and a request whose first segment names no language
  is read through `implied/2`. A stored path is the same in both modes, so switching modes rewrites
  no page.

  ## The language a process reads in

  `speak/1` says it once, for Localize (`Localize.put_locale/1`) and for every Gettext backend from
  the same tag, so a date `MishkaCmsCore.Localized` writes, a word `gettext` reads and a word `t/1`
  reads all follow it; `spoken/0` reads it back. On an HTTP request `Localize.Plug.PutLocale` does
  the same; `speak/1` is for a LiveView mount, the admin hook and work that has no conn, and
  `speaking/2` for one call in another language, such as a mail written for its reader.

  ## Names

  `name/1` and `names/1` put a code into a sentence a person reads, in the locale of the calling
  process: `"ar"` is "Arabic", and `["ar", "fr"]` is "Arabic and French". The names, their
  alphabetical order and the "and" are Unicode CLDR's, through `MishkaCmsCore.Localized`; nothing
  is translated by hand.

  See `MishkaCmsCore.Runtime.PageEditions` for what a page does with its language.
  """

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  @setting "site.languages"
  @allowed "site.allowed_languages"
  @required "site.required_languages"
  @url_setting "site.language_urls"
  @prefix_others "prefix_others"
  @prefix_all "prefix_all"
  @capture "lang"
  @default ["en"]
  @session "site_language"
  @admin_session "admin_language"
  @topic "site_languages"
  @pubsub MishkaCmsCore.PubSub

  # Every language and script variant CLDR holds data for, with no regional duplicates: a part of an
  # id that is a territory (two capitals, or a UN M49 number) makes it regional.
  @known Localize.all_locale_ids()
         |> Enum.map(&Atom.to_string/1)
         |> Enum.reject(fn id ->
           id in ["und", "root"] or
             id |> String.split("-") |> Enum.any?(&Regex.match?(~r/\A(?:[A-Z]{2}|\d{3})\z/, &1))
         end)
         |> Enum.sort()

  @doc "What a site publishes in when nothing says otherwise."
  @spec default() :: [String.t()]
  def default, do: @default

  @doc "The name of the capture whose value must be one of the site's languages."
  @spec capture() :: String.t()
  def capture, do: @capture

  @doc "The session key a visitor's chosen language is remembered under."
  @spec session() :: String.t()
  def session, do: @session

  @doc "The session key the language an admin reads the dashboard in is kept under."
  @spec admin_session() :: String.t()
  def admin_session, do: @admin_session

  @doc """
  The language an admin reads the dashboard in: the one kept in `session`, else English.

      Languages.admin(%{"admin_language" => "ar"}) #=> "ar"
      Languages.admin(%{})                         #=> "en"
  """
  @spec admin(map()) :: String.t()
  def admin(%{@admin_session => language}) when is_binary(language), do: language
  def admin(_session), do: hd(@default)

  @doc """
  The languages an admin of `site_id` may read the dashboard in: the site's own, and English. A
  master (`master: true`) may also read it in every language the master allows sites
  (`allowed/0`), since they work on every site.

      Languages.admin_choices(site.id)               #=> ["ar", "de", "en"]
      Languages.admin_choices(site.id, master: true) #=> ["ar", "de", "en", "fr", "he"]
  """
  @spec admin_choices(String.t() | nil, keyword()) :: [String.t()]
  def admin_choices(site_id, opts \\ []) do
    master = if Keyword.get(opts, :master, false), do: allowed(), else: []
    Enum.uniq(site(site_id) ++ @default ++ master)
  end

  @doc """
  Tells this node's open pages that the languages of `site_id` changed (`nil`: the global lists,
  which every site reads), once the settings cache holds them: `{:site_languages_changed, site_id}`
  on `topic/0`. `MishkaCmsCore.Runtime.States.SettingsState` calls it for `site.languages`,
  `site.allowed_languages` and `site.required_languages`; `MishkaCmsCore.Layouts.Nav` listens, so an
  admin page's language menu and language follow the site.
  """
  @spec changed(String.t() | nil) :: :ok
  def changed(site_id),
    do: Phoenix.PubSub.local_broadcast(@pubsub, @topic, {:site_languages_changed, site_id})

  @doc "The topic `changed/1` announces on."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc """
  The languages a site publishes in, by its id — its own list, else the global one, else `default/0`.

      Languages.site(site.id)
      #=> ["en", "pt-BR"]
  """
  @spec site(String.t() | nil) :: [String.t()]
  def site(site_id) do
    @setting
    |> Settings.get(@default, site_id)
    |> normalize()
    |> bounded(allowed(), required())
  end

  @doc """
  The languages a master lets sites publish in — the global `site.allowed_languages`. Empty means
  any language.
  """
  @spec allowed() :: [String.t()]
  def allowed, do: master_list(@allowed)

  @doc """
  The languages a master has every site publish in — the global `site.required_languages`. Empty
  means none is required.
  """
  @spec required() :: [String.t()]
  def required, do: master_list(@required)

  # Read from the GLOBAL row only: these are a master's, and a row a site wrote under the same key is
  # not one this reads.
  defp master_list(key) do
    case Settings.get(key, [], nil) do
      languages when is_list(languages) ->
        languages |> Enum.flat_map(&canonical_or_none/1) |> Enum.uniq()

      _not_a_list ->
        []
    end
  end

  # THE SITE'S OWN ORDER, NARROWED AND THEN COMPLETED: its first language stays its default. A list
  # the narrowing empties falls to the required languages, else the first allowed, else `default/0`.
  defp bounded(languages, allowed, required) do
    kept = if allowed == [], do: languages, else: Enum.filter(languages, &(&1 in allowed))

    case kept ++ Enum.reject(required, &(&1 in kept)) do
      [] -> first_allowed(allowed)
      languages -> languages
    end
  end

  defp first_allowed([first | _rest]), do: [first]
  defp first_allowed([]), do: @default

  @doc """
  `site/1` for the site the routing table knows by `name` — which is how
  `MishkaCmsCore.Runtime.States.WebRunTimeMetaDataState` names one. A name it does not know reads
  `default/0`.
  """
  @spec site_named(String.t()) :: [String.t()]
  def site_named(name) do
    case SiteState.get_by_name(name) do
      {:ok, %{id: site_id}} -> site(site_id)
      _unknown -> @default
    end
  end

  @doc """
  The languages a public slug may be written in, for the site a changeset writes to: `site/1` of
  the record's `site_id`, else of the action's tenant. A site with no list of its own reads the
  global one, and then `default/0`, so its slugs keep Latin letters only.

  Give it to `MishkaSlug.Change` as its `locales:`, so a slug keeps the scripts of the site's
  languages and drops the rest. Read from the settings cache, no query:

      change {MishkaSlug.Change,
              from: :title,
              into: :slug,
              language: :language,
              locales: {MishkaCmsCore.Runtime.Languages, :slug_locales, []}}
  """
  @spec slug_locales(Ash.Changeset.t()) :: [String.t()]
  def slug_locales(%Ash.Changeset{} = changeset) do
    (Ash.Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant)
    |> site_id()
    |> site()
  end

  @doc """
  The `MishkaSlug.Change` options of a public slug: the `slugify` of what was typed in `slug`,
  written back into `slug`, keeping the scripts of the site's languages (`slug_locales/1`).

  `overrides` replace or add options. A resource with a language names the attribute holding it, so
  a letter folds to the form the record's language writes it in:

      change {MishkaSlug.Change, MishkaCmsCore.Runtime.Languages.public_slug(language: :language)}

  It stays a plain `MishkaSlug.Change`, so the admin form preview reads the same options off the
  action (`MishkaCmsCore.Runtime.Helpers.slugifiers/1`).
  """
  @spec public_slug(keyword()) :: keyword()
  def public_slug(overrides \\ []) do
    Keyword.merge(
      [
        from: :slug,
        into: :slug,
        locales: {__MODULE__, :slug_locales, []},
        script_resolver: {__MODULE__, :scripts, []}
      ],
      overrides
    )
  end

  @doc """
  The writing systems a language code is written in, for `MishkaSlug`'s `:script_resolver`: the
  script CLDR gives the code, so `tt` is Cyrillic, `pa-Arab` Arabic and `sr-Latn` Latin.

  A code CLDR does not know gives `:error`, which the slug reports as an unknown site language
  instead of crashing the form.

      Languages.scripts("ar") #=> {:ok, [:arabic]}
      Languages.scripts("xx") #=> :error
  """
  @spec scripts(String.t()) :: {:ok, [atom()]} | :error
  def scripts(code) when is_binary(code) do
    with {:ok, tag} <- Localize.LanguageTag.parse(code),
         {:ok, tag} <- Localize.LanguageTag.add_likely_subtags(tag) do
      MishkaSlug.Scripts.from_iso15924(tag.script)
    else
      _unknown -> :error
    end
  end

  def scripts(_code), do: :error

  defp site_id(site_id) when is_binary(site_id), do: site_id
  defp site_id(_no_site), do: nil

  @doc """
  The code a language is stored under: Localize's canonical BCP 47 tag of what was typed, in any
  case, with `-` or `_` (`Localize.validate_locale/1`), or `:error` for what is not a language CLDR
  knows. A tag that says more than its language, script, region and variants — a Unicode extension
  such as a numbering system — is refused: it is a way of writing, not a language a site publishes.

      Languages.canonical("PT-br")        #=> {:ok, "pt-BR"}
      Languages.canonical("zh-hant")      #=> {:ok, "zh-Hant"}
      Languages.canonical("iw")           #=> {:ok, "he"}
      Languages.canonical("xx")           #=> :error
      Languages.canonical("en-u-nu-arab") #=> :error
      Languages.canonical("English")      #=> :error
  """
  @spec canonical(term()) :: {:ok, String.t()} | :error
  def canonical(code) when is_binary(code) do
    with {:ok, %Localize.LanguageTag{matched_locale_id: id} = tag} when id not in [:und, nil] <-
           Localize.validate_locale(String.trim(code)),
         true <- plain?(tag) do
      {:ok, Localize.LanguageTag.to_string(tag)}
    else
      _not_a_language -> :error
    end
  end

  def canonical(_code), do: :error

  defp plain?(%Localize.LanguageTag{locale: locale, transform: transform} = tag),
    do: locale == %{} and transform == %{} and tag.extensions == %{} and tag.private_use == []

  defp canonical_or_none(code) do
    case canonical(code) do
      {:ok, canonical} -> [canonical]
      :error -> []
    end
  end

  @doc """
  The path segment that names `language` in an address: the lower-case form of its tag, as
  `Localize.LanguageTag.url_segment/1` writes it, or `nil` for what is not a language tag.

      Languages.segment("pt-BR")   #=> "pt-br"
      Languages.segment("zh-Hant") #=> "zh-hant"
  """
  @spec segment(String.t() | nil) :: String.t() | nil
  def segment(language) when is_binary(language) do
    case Localize.LanguageTag.url_segment(language) do
      {:ok, segment} -> segment
      {:error, _not_a_tag} -> nil
    end
  end

  def segment(_language), do: nil

  @doc """
  `languages` as a site's list is stored: each code `canonical/1`, once, in the order given — or
  `:error` when the list is empty, holds what is not a language, or names one the master does not
  allow (`allowed/0`).

  What `site.languages` is held to when it is written — see `MishkaCmsCore.Settings.cast/2` — so an
  admin who types `English, Arabic`, or empties the field, is told it was not saved rather than
  finding every `:lang` page answering English alone, and `pt-br` is stored as `pt-BR`.

      Languages.cast(["en", "AR", "pt-br"]) #=> {:ok, ["en", "ar", "pt-BR"]}
      Languages.cast(["en", "Arabic"])      #=> :error
      Languages.cast([])                    #=> :error
  """
  @spec cast(term()) :: {:ok, [String.t()]} | :error
  def cast([_ | _] = languages) do
    with {:ok, codes} <- cast_master(languages),
         true <- allowed?(codes) do
      {:ok, codes}
    else
      _refused -> :error
    end
  end

  def cast(_languages), do: :error

  @doc """
  `cast/1` for a master's own lists, which may be empty — "no limit", "nothing required" — and are
  not held to the allowed list, being what sets it.
  """
  @spec cast_master(term()) :: {:ok, [String.t()]} | :error
  def cast_master(languages) when is_list(languages) do
    languages
    |> Enum.reduce_while([], fn code, codes ->
      case canonical(code) do
        {:ok, canonical} -> {:cont, [canonical | codes]}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      :error -> :error
      codes -> {:ok, codes |> Enum.reverse() |> Enum.uniq()}
    end
  end

  def cast_master(_languages), do: :error

  @doc """
  Whether `languages` may be stored as a site's list — `cast/1` answers it.

      Languages.valid?(["en", "AR", "pt-br"]) #=> true
      Languages.valid?(["en", "Arabic"])      #=> false
  """
  @spec valid?(term()) :: boolean()
  def valid?(languages), do: match?({:ok, _codes}, cast(languages))

  defp allowed?(codes) do
    case allowed() do
      [] -> true
      allowed -> Enum.all?(codes, &(&1 in allowed))
    end
  end

  @doc """
  The value a capture holds once it is admitted, or `:error` when it may not stand in a pattern. A
  `lang` capture is a segment naming one of `languages` (`segment/1`) and holds that language's code;
  every other capture takes whatever the visitor asked for, as it was asked.

      Languages.admitted("lang", "pt-br", ["en", "pt-BR"]) #=> {:ok, "pt-BR"}
      Languages.admitted("lang", "xyz", ["en", "pt-BR"])   #=> :error
      Languages.admitted("slug", "xyz", ["en"])            #=> {:ok, "xyz"}
  """
  @spec admitted(String.t(), String.t(), [String.t()]) :: {:ok, String.t()} | :error
  def admitted(@capture, value, languages) do
    case leading([value], languages) do
      nil -> :error
      language -> {:ok, language}
    end
  end

  def admitted(_name, value, _languages), do: {:ok, value}

  @doc "Whether a stored path captures `lang` in any segment, as `:lang` or as `*lang`."
  @spec captures?(String.t() | nil) :: boolean()
  def captures?(path) when is_binary(path) do
    path
    |> String.split("/", trim: true)
    |> Enum.any?(&(&1 in [":" <> @capture, "*" <> @capture]))
  end

  def captures?(_path), do: false

  @doc """
  The direction a language is written in, as the value of `<html dir>`: CLDR's, from the script the
  code names or, when it names none, the script the language is most often written in. One
  language can be written in two scripts, so `pa` is `"ltr"` and `pa-Arab` is `"rtl"`, and `sd-Deva`
  is `"ltr"` where `sd` is `"rtl"`. A code CLDR does not know is `"ltr"`.

      Languages.direction("ar")      #=> "rtl"
      Languages.direction("pa-Arab") #=> "rtl"
      Languages.direction("en-GB")   #=> "ltr"

  It runs on every render and costs about 2 µs, so its answer is not kept.
  """
  @spec direction(String.t() | nil) :: String.t()
  def direction(language) when is_binary(language) do
    case Localize.Locale.direction(language) do
      {:ok, :rtl} -> "rtl"
      _ltr_or_unknown -> "ltr"
    end
  end

  def direction(_language), do: "ltr"

  @doc """
  Makes this process read in `language`: Localize's locale is its tag, and every Gettext backend's
  locale is the one of its catalogs the tag matches (`gettext_locale/2`) — Gettext's process-wide
  locale and the core's and the site's backend (`MishkaCmsCore.Gettext.site_backend/0`) each set,
  so a backend that sets none of its own follows too. `:error`, and nothing changed, for what is
  not a language.

      Languages.speak("ar")    #=> :ok
      Languages.speak("pt-BR") #=> :ok   (the site's pt_BR catalog, or its pt one)
      Languages.speak("xx")    #=> :error

  A task started through `MishkaGervaz.Messages.in_caller_locale/1` (and gervaz's `start_async/4`
  and `assign_async/4`) reads in its caller's language: Gettext's locales are carried by gervaz and
  Localize's by `MishkaCmsCore.Runtime.LiveViewHelpers.carry_into_tasks/0`.
  """
  @spec speak(String.t() | atom() | Localize.LanguageTag.t()) :: :ok | :error
  def speak(%Localize.LanguageTag{} = tag) do
    {:ok, _tag} = Localize.put_locale(tag)
    locale = gettext_locale(tag, MishkaCmsCore.Gettext.site_backend())

    Gettext.put_locale(locale)
    Enum.each(gettext_backends(), &Gettext.put_locale(&1, locale))
  end

  def speak(language) when is_binary(language) or is_atom(language) do
    case cldr_tag(language) do
      {:ok, tag} -> speak(tag)
      :error -> :error
    end
  end

  def speak(_language), do: :error

  @doc """
  Runs `fun` reading in `language`, as `speak/1` sets it, and gives the process back the language
  it read in before, whatever `fun` does. For one call in a language other than the process's: a
  mail written for its reader, a text rendered for another site's page. `fun` runs in the
  process's own language when `language` is not one.

      Languages.speaking("ar", fn -> Localized.date(order.paid_at) end)
  """
  @spec speaking(String.t() | atom() | Localize.LanguageTag.t(), (-> result)) :: result
        when result: term()
  def speaking(language, fun) when is_function(fun, 0) do
    case cldr_tag(language) do
      {:ok, tag} -> Localize.with_locale(tag, in_gettext(tag, fun))
      :error -> fun.()
    end
  end

  # `fun` wrapped so it runs with Gettext's process-wide locale and each backend's set for `tag`.
  defp in_gettext(tag, fun) do
    locale = gettext_locale(tag, MishkaCmsCore.Gettext.site_backend())
    process_wide = fn -> Gettext.with_locale(locale, fun) end

    Enum.reduce(gettext_backends(), process_wide, fn backend, inner ->
      fn -> Gettext.with_locale(backend, locale, inner) end
    end)
  end

  # A tag CLDR has a locale for: `tlh` is a well-formed tag with none, and would write CLDR's bare
  # root forms.
  defp cldr_tag(%Localize.LanguageTag{} = tag), do: {:ok, tag}

  defp cldr_tag(language) do
    case Localize.validate_locale(language) do
      {:ok, %Localize.LanguageTag{matched_locale_id: id} = tag} when id not in [:und, nil] ->
        {:ok, tag}

      _not_a_language ->
        :error
    end
  end

  @doc """
  The language this process reads in, as its canonical tag — what `speak/1` or
  `Localize.Plug.PutLocale` set, else Localize's default.

      Languages.speak("pt-BR")
      Languages.spoken() #=> "pt-BR"
  """
  @spec spoken() :: String.t()
  def spoken, do: Localize.LanguageTag.to_string(Localize.get_locale())

  @doc """
  The locale a Gettext `backend` is given for `language`: the one of its catalogs the tag matches
  (`Localize.Locale.gettext_locale_id/2`, which reads `pt_BR` as `pt-BR` and lets `pt-BR` match a
  `pt` catalog when there is no regional one), else the canonical tag, under which the backend
  answers each word untranslated.

      Languages.gettext_locale("pt-BR", MyAppWeb.Gettext) #=> "pt_BR"   (or "pt", or "pt-BR")

  The answer for a language and a backend is kept in `:persistent_term` once found: Localize caches
  a match but not a miss, which costs about 20 µs, and a site whose catalog has no file for one of
  its languages would pay it on every request. A backend's catalogs are compiled into it, so the
  answer does not change while the node runs.
  """
  @spec gettext_locale(String.t() | Localize.LanguageTag.t(), module()) :: String.t()
  def gettext_locale(%Localize.LanguageTag{canonical_locale_id: code} = tag, backend) do
    key = {__MODULE__, :gettext_locale, backend, code}

    case :persistent_term.get(key, nil) do
      nil ->
        locale = catalog_locale(tag, backend)
        :ok = :persistent_term.put(key, locale)
        locale

      locale ->
        locale
    end
  end

  def gettext_locale(language, backend) do
    case cldr_tag(language) do
      {:ok, tag} -> gettext_locale(tag, backend)
      :error -> to_string(language)
    end
  end

  defp catalog_locale(tag, backend) do
    case Localize.Locale.gettext_locale_id(tag, backend) do
      {:ok, locale} -> locale
      {:error, _no_catalog} -> Localize.LanguageTag.to_string(tag)
    end
  end

  defp gettext_backends,
    do: Enum.uniq([MishkaCmsCore.Gettext, MishkaCmsCore.Gettext.site_backend()])

  @doc """
  A language's name in the language of the calling process, for a sentence a person reads — CLDR's
  (`MishkaCmsCore.Localized.language/2`). A code CLDR does not name reads as the code itself,
  upper-cased.

      Languages.name("ar")    #=> "Arabic"
      Languages.name("pt-BR") #=> "Brazilian Portuguese"
      Languages.name("ar-AE") #=> "Arabic (United Arab Emirates)"
      Languages.name("xx")    #=> "XX"
      Languages.name(nil)     #=> nil
  """
  @spec name(String.t() | atom() | nil) :: String.t() | nil
  def name(nil), do: nil
  def name(language) when is_atom(language), do: language |> Atom.to_string() |> name()

  def name(language) when is_binary(language) do
    case String.trim(language) do
      "" -> nil
      code -> Localized.language(code) || String.upcase(code)
    end
  end

  @globe "\u{1F310}"

  @doc """
  The emoji flag a language is written beside in a switcher: the country its code names when it
  names one, else the country CLDR gives the language as its most likely (its likely subtags), else
  a globe, for a language of no one country (Esperanto's is the world, `001`) and for what is not a
  language.

      Languages.flag("pt-BR") #=> "🇧🇷"
      Languages.flag("en-GB") #=> "🇬🇧"
      Languages.flag("en")    #=> "🇺🇸"
      Languages.flag("ar")    #=> "🇦🇪"
      Languages.flag("eo")    #=> "🌐"
      Languages.flag(nil)     #=> "🌐"

  A flag is a country's and a language is not, so this is a convention and nothing more. A site that
  wants another writes its own switcher.
  """
  @spec flag(String.t() | atom() | nil) :: String.t()
  def flag(nil), do: @globe
  def flag(language) when is_atom(language), do: language |> Atom.to_string() |> flag()

  def flag(language) when is_binary(language) do
    with {:ok, tag} <- Localize.validate_locale(String.trim(language)),
         {:ok, likely} <- Localize.LanguageTag.add_likely_subtags(tag),
         <<_, _>> = country <- flag_country(tag, likely) do
      regional_indicators(country)
    else
      _no_country -> @globe
    end
  end

  # A language written without a country draws the flag of the country in `@language_flags` when
  # it has one, else the country CLDR gives it.
  @language_flags %{"ar" => "AE"}

  defp flag_country(tag, likely) do
    language = to_string(tag.language)

    if to_string(tag.canonical_locale_id) == language,
      do: Map.get(@language_flags, language, to_string(likely.territory)),
      else: to_string(likely.territory)
  end

  # Each letter of a country's two-letter code as the regional indicator symbol that spells its flag.
  defp regional_indicators(country),
    do: for(<<letter <- country>>, into: "", do: <<0x1F1E6 + letter - ?A::utf8>>)

  @doc """
  A page's language switcher: each of `editions` (`%{language: code, path: address}`, with any other
  keys it carries) with `:name`, the language's name in itself ("Français", "العربية"), `:lang` and
  `:dir` for the link, and `:current?`, whether it is `current`, the page's language, from
  `Localize.HTML.LanguageSwitcher.links/2`. An edition with a `:name` of its own keeps it. The order
  is the editions' (`in_site_order/3` puts them in the site's), and an edition whose code names no
  language is left out.

      Languages.switcher([%{language: "en", path: "/about"}, %{language: "ar", path: "/ar/about"}], "en")
      #=> [%{language: "en", path: "/about", name: "English", lang: "en", dir: "ltr", current?: true},
      #    %{language: "ar", path: "/ar/about", name: "العربية", lang: "ar", dir: "rtl", current?: false}]
  """
  @spec switcher([map()], String.t() | nil) :: [map()]
  def switcher(editions, current) do
    entries =
      for %{language: language, path: path} = edition <- editions,
          cldr_tag(language) != :error,
          do: %{locale: language, url: path, edition: edition}

    case Localize.HTML.LanguageSwitcher.links(entries, current: switcher_current(current)) do
      {:ok, links} -> Enum.map(links, &switcher_entry/1)
      {:error, _not_a_list} -> []
    end
  end

  defp switcher_current(current) do
    case cldr_tag(current) do
      {:ok, tag} -> tag
      :error -> Localize.get_locale()
    end
  end

  defp switcher_entry(%{data: %{edition: edition}} = link) do
    Map.merge(edition, %{
      name: Map.get(edition, :name) || link.name,
      lang: link.lang,
      dir: link.dir,
      current?: link.current?
    })
  end

  @doc """
  `items` in the order of the site's languages (`site/1`), the primary first, each placed by the
  code `language_of` reads from it (`& &1.language` by default). An item in a language the site does
  not list comes after them, in the order of the codes.

      Languages.in_site_order([%{language: "de"}, %{language: "en"}, %{language: "he"}], site_id)
      #=> [%{language: "he"}, %{language: "en"}, %{language: "de"}]   # a site in ["he", "en", "de"]
  """
  @spec in_site_order([item], String.t() | nil, (item -> String.t())) :: [item] when item: term()
  def in_site_order(items, site_id, language_of \\ & &1.language) do
    positions = site_id |> site() |> Enum.with_index() |> Map.new()
    last = map_size(positions)

    Enum.sort_by(items, fn item ->
      language = language_of.(item)
      {Map.get(positions, language, last), language}
    end)
  end

  @doc """
  The languages a list of choices offers, by their codes: every language and script variant CLDR
  holds data for (`Localize.all_locale_ids/0`), with no regional duplicates — `zh-Hant`, `sr-Latn`,
  `nb` and `yi` are here, `en-AU` is not — in the order of the codes. Read once, when the core
  compiles; sort it by name for a person (`MishkaCmsCore.Localized.sort_by/3`).

      Languages.known() #=> ["af", "agq", "ak", …, "zu"]
  """
  @spec known() :: [String.t()]
  def known, do: @known

  @doc """
  Several languages as one phrase: each named by `name/1`, once, in the alphabetical order of the
  reader's language, joined as that language joins a list (`join/1`).

      Languages.names(["ar", "fr"])       #=> "Arabic and French"
      Languages.names(["de", "ar", "fr"]) #=> "Arabic, French, and German"
      Languages.names([])                 #=> ""
  """
  @spec names([String.t() | atom() | nil]) :: String.t()
  def names(languages) when is_list(languages) do
    languages
    |> Enum.map(&name/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Localized.sort()
    |> join()
  end

  @doc """
  Phrases as one, in the order given, joined as the reader's language joins a list
  (`MishkaCmsCore.Localized.list/2`).

      Languages.join(["a", "b", "c"]) #=> "a, b, and c"
  """
  @spec join([String.t()]) :: String.t()
  def join(phrases) when is_list(phrases), do: Localized.list(phrases)

  @doc """
  The language a site answers in when a request names none — the FIRST of its list.

  There is no separate "default language" setting, and there should not be: `site.languages` is
  already ordered and already validated, so moving a code to the front of it is how an admin changes
  what the site leads with. A second setting could disagree with the list, and then one of them would
  be wrong.

      Languages.primary(site.id) #=> "en"
  """
  @spec primary(String.t() | nil) :: String.t()
  def primary(site_id), do: site_id |> site() |> List.first(hd(@default))

  @doc """
  `language` when the site still publishes in it, and `nil` otherwise.

  What a remembered language is put through before it is used. A visitor's session outlives the
  setting that justified it: a site that drops `ar` from its list would otherwise keep sending
  everyone who ever chose it to Arabic addresses that now 404.

      Languages.remembered("ar", site.id) #=> "ar"
      Languages.remembered("de", site.id) #=> nil
  """
  @spec remembered(term(), String.t() | nil) :: String.t() | nil
  def remembered(language, site_id) when is_binary(language) do
    if language in site(site_id), do: language, else: nil
  end

  def remembered(_language, _site_id), do: nil

  @doc """
  The language a path names in its first segment, or `nil`.

  Only the first segment, only against the site's own list, and only in the form an address writes
  it (`segment/1`) — `/pt-br/pricing` is `pt-BR`; `/PT-BR/pricing` and `/favicon.ico` name none.

      Languages.leading(["pt-br", "pricing"], ["en", "pt-BR"]) #=> "pt-BR"
      Languages.leading(["pricing"], ["en", "pt-BR"])          #=> nil
  """
  @spec leading([String.t()], [String.t()]) :: String.t() | nil
  def leading([first | _rest], languages) when is_binary(first),
    do: Enum.find(languages, &(segment(&1) == first))

  def leading(_segments, _languages), do: nil

  @doc """
  How the public addresses of `site_id` name their language — its `site.language_urls` setting:

    * `"prefix_others"` — the primary language (`primary/1`) has no prefix, every other has its
      own: `/blog`, `/ar/blog`;
    * `"prefix_all"` — every language has its own: `/en/blog`, `/ar/blog`.

  Any other value reads `"prefix_others"`.

      Languages.url_mode(site.id) #=> "prefix_others"
  """
  @spec url_mode(String.t() | nil) :: String.t()
  def url_mode(site_id) do
    case Settings.get(@url_setting, @prefix_others, site_id) do
      @prefix_all -> @prefix_all
      _prefix_others -> @prefix_others
    end
  end

  @doc "The values `url_mode/1` answers, the default first."
  @spec url_modes() :: [String.t()]
  def url_modes, do: [@prefix_others, @prefix_all]

  @doc """
  The public address a stored path makes on the site `site_id` with these captures, or `nil` when
  it makes none.

  `path` is what a page is stored under — a literal, or a pattern holding `:name` and `*name`
  segments. Three steps:

    1. each capture is filled from `captures`, by its name as a string — percent-encoded, a
       `*name` one segment at a time, a `lang` one as its `segment/1` — and a capture `captures`
       does not hold is `nil`;
    2. a `lang` capture whose value is not one of the site's languages is `nil` — the resolver would
       refuse that address;
    3. in `"prefix_others"` (`url_mode/1`), a FIRST segment that is the primary language is
       dropped: `/en` is `/`, `/en/blog/x` is `/blog/x`. Only the first segment is ever a language
       prefix; a `lang` anywhere else in the path stays as it is.

  Every public address the CMS builds comes out of this — a link in a template
  (`MishkaCmsCore.Runtime.LiveViewHelpers.site_path/2`), a page's editions, the sitemap,
  robots.txt, a redirect — so no two of them can name one page differently.

      # site.languages ["en", "pt-BR"], site.language_urls "prefix_others"
      Languages.url("/:lang/blog", %{"lang" => "en"}, site.id)     #=> "/blog"
      Languages.url("/:lang/blog", %{"lang" => "pt-BR"}, site.id)  #=> "/pt-br/blog"
      Languages.url("/:lang/blog", %{"lang" => "de"}, site.id)     #=> nil
      Languages.url("/en/pricing", %{}, site.id)                   #=> "/pricing"
      Languages.url("/:lang/blog/:slug", %{"lang" => "pt-BR"}, site.id) #=> nil
  """
  @spec url(String.t(), map(), String.t() | nil) :: String.t() | nil
  def url(path, captures, site_id), do: url(path, captures, site_id, url_mode(site_id))

  @doc """
  `url/3` in `mode` rather than the site's own — for a caller comparing addresses as they would be
  in either mode.
  """
  @spec url(String.t(), map(), String.t() | nil, String.t()) :: String.t() | nil
  def url(path, captures, site_id, mode) when is_binary(path) and is_map(captures) do
    languages = site(site_id)

    with true <- admitted?(path, captures, languages),
         filled when is_binary(filled) <- fill(path, captures) do
      if mode == @prefix_all, do: filled, else: unprefixed(filled, segment(hd(languages)))
    else
      _not_an_address -> nil
    end
  end

  def url(_path, _captures, _site_id, _mode), do: nil

  defp admitted?(path, captures, languages) do
    not captures?(path) or Map.get(captures, @capture) in languages
  end

  defp unprefixed(path, primary) do
    case String.split(path, "/", trim: true) do
      [^primary | rest] -> "/" <> Enum.join(rest, "/")
      _other -> path
    end
  end

  # A capture is percent-encoded, each segment of a `*name` one on its own; a literal segment is kept
  # as it is stored. `nil` when the path needs a capture `captures` does not hold.
  defp fill(path, captures) do
    path
    |> String.split("/", trim: true)
    |> Enum.reduce_while([], fn segment, filled ->
      case filled_segment(segment, captures) do
        nil -> {:halt, nil}
        value -> {:cont, [value | filled]}
      end
    end)
    |> case do
      nil -> nil
      filled -> "/" <> (filled |> Enum.reverse() |> Enum.join("/"))
    end
  end

  defp filled_segment(":" <> @capture, captures), do: captures |> Map.get(@capture) |> segment()
  defp filled_segment("*" <> @capture, captures), do: captures |> Map.get(@capture) |> segment()
  defp filled_segment(":" <> name, captures), do: captures |> Map.get(name) |> encode()

  defp filled_segment("*" <> name, captures) do
    case Map.get(captures, name) do
      rest when is_binary(rest) and rest != "" ->
        rest |> String.split("/") |> Enum.map_join("/", &encode/1)

      _missing ->
        nil
    end
  end

  defp filled_segment(literal, _captures), do: literal

  defp encode(value) when is_binary(value) and value != "",
    do: URI.encode(value, &URI.char_unreserved?/1)

  defp encode(_missing), do: nil

  @doc """
  The language a request whose first segment names none is answered in: the site's primary language
  while it is left unprefixed (`"prefix_others"`), else `nil` — as it is when the first segment is
  one of the site's languages.

  What `MishkaCmsCore.Runtime.States.WebRunTimeMetaDataState.resolve/2` reads `/blog` as, and what
  `MishkaCmsCore.Runtime.Plugs.LanguagePlug` serves it in.

      Languages.implied(["blog"], site.id)       #=> "en"
      Languages.implied(["ar", "blog"], site.id) #=> nil
  """
  @spec implied([String.t()], String.t() | nil) :: String.t() | nil
  def implied(segments, site_id) do
    languages = site(site_id)

    if url_mode(site_id) == @prefix_others and is_nil(leading(segments, languages)),
      do: hd(languages)
  end

  defp normalize(languages) when is_list(languages) do
    languages
    |> Enum.flat_map(&canonical_or_none/1)
    |> Enum.uniq()
    |> case do
      [] -> @default
      codes -> codes
    end
  end

  defp normalize(_not_a_list), do: @default
end
