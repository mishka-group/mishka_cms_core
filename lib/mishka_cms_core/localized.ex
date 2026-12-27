# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Localized do
  @moduledoc """
  Dates, times, "how long ago", numbers, lists and language names written the way the reader's
  language writes them — its month and weekday names, digits, separators, word order and plural
  forms — from Unicode CLDR, through `Localize`. Nothing here is translated by hand.

  The language is the calling process's Localize locale, which `Localize.Plug.PutLocale` sets on a
  request and `MishkaCmsCore.Runtime.Languages.speak/1` everywhere else: the admin's on a
  dashboard, the page's on a site. `:locale` names another, for a text written for someone else (a
  mail for its reader).

      Localized.date(~D[2025-07-03])                          #=> "Jul 3, 2025"
      Localized.date(~D[2025-07-03], :MMMd, locale: "de")     #=> "3. Juli"
      Localized.ago(DateTime.add(DateTime.utc_now(), -150))   #=> "3 minutes ago"
      Localized.number(1284, locale: "ar-SA")                 #=> "١٬٢٨٤"
      Localized.compact(8429)                                 #=> "8.4K"
      Localized.list(["French", "Arabic"])                    #=> "French and Arabic"

  A moment is told on the clock of the site the process works for, `:Hm` of `~U[2025-07-03 18:04:00Z]`
  is `20:04` on a page of a site in Berlin: `MishkaCmsCore.Runtime.TimeZones` says how a process knows its
  site, and what "today" is there. `:time_zone` names another clock. A `NaiveDateTime` is read as UTC,
  as the database keeps it; a `DateTime` already on a clock other than UTC keeps it, and so do a
  `Date` and a `Time`, which are no moments.

      Localized.time(~U[2025-07-03 18:04:00Z], :Hm, time_zone: "Asia/Tokyo") #=> "03:04"

  A format is a CLDR one: `:short`, `:medium`, `:long` or `:full`, or a skeleton such as `:yMMMd`
  (`Jul 3, 2025`), `:MMMd` (`Jul 3`), `:yMMMM` (`July 2025`), `:MMMEd` (`Thu, Jul 3`), `:MMMdHm`
  (`Jul 3, 18:04`) or `:Hm` (`18:04`), which each language writes in its own order.

  ## A language's data

  English ships with `Localize`. Another language is read from the cache directory the host
  configures (`config :localize, otp_app: ...`), downloaded there the first time it is asked for
  where the host allows it (`allow_runtime_locale_download`), and kept in `:persistent_term` from
  then on. A language whose data is not there writes in English, as Localize does, and a `:locale`
  that is not a language is the process's own.

  Nothing here raises: a value none of these functions can write reads as `""`.
  """

  alias MishkaCmsCore.Runtime.TimeZones

  @doc """
  A date — of a `Date`, `DateTime` or `NaiveDateTime` — in `format`, `:medium` by default.

      date(~D[2025-07-03])         #=> "Jul 3, 2025"
      date(~D[2025-07-03], :full)  #=> "Thursday, July 3, 2025"
  """
  @spec date(term(), atom() | String.t(), keyword()) :: String.t()
  def date(value, format \\ :medium, opts \\ [])

  def date(%struct{} = value, format, opts) when struct in [Date, DateTime, NaiveDateTime],
    do: write_moment(&Localize.Date.to_string/2, value, [{:format, format} | opts])

  def date(_no_date, _format, _opts), do: ""

  @doc """
  A time of day — of a `Time`, `DateTime` or `NaiveDateTime` — in `format`, `:short` by default:
  `6:04 PM` in English, `18:04` in German.
  """
  @spec time(term(), atom() | String.t(), keyword()) :: String.t()
  def time(value, format \\ :short, opts \\ [])

  def time(%struct{} = value, format, opts) when struct in [Time, DateTime, NaiveDateTime],
    do: write_moment(&Localize.Time.to_string/2, value, [{:format, format} | opts])

  def time(_no_time, _format, _opts), do: ""

  @doc """
  A date and time — of a `DateTime` or `NaiveDateTime` — in `format`, `:medium` by default.

      datetime(~U[2025-07-03 18:04:00Z], :MMMdHm) #=> "Jul 3, 18:04"
  """
  @spec datetime(term(), atom() | String.t(), keyword()) :: String.t()
  def datetime(value, format \\ :medium, opts \\ [])

  def datetime(%struct{} = value, format, opts) when struct in [DateTime, NaiveDateTime],
    do: write_moment(&Localize.DateTime.to_string/2, value, [{:format, format} | opts])

  def datetime(_no_datetime, _format, _opts), do: ""

  @doc """
  How long ago `value` was, or how long until it is — `now`, `5 seconds ago`, `3 hours ago`,
  `yesterday`, `last month`, `in 2 days` — in the largest unit that says it.

  Options: `:format` — `:standard` (default), `:short` (`3 hr. ago`) or `:narrow` (`3h ago`);
  `:relative_to` — the moment it is measured from, now by default; for a `Date` the site's today.
  """
  @spec ago(term(), keyword()) :: String.t()
  def ago(value, opts \\ [])

  def ago(%struct{} = value, opts) when struct in [DateTime, NaiveDateTime, Date] do
    relative =
      opts
      |> Keyword.put_new_lazy(:relative_to, fn -> now(value) end)
      |> Keyword.put_new(:format, :standard)

    write(&Localize.DateTime.Relative.to_string/2, value, relative)
  end

  def ago(_no_moment, _opts), do: ""

  defp now(%DateTime{}), do: DateTime.utc_now()
  defp now(%NaiveDateTime{}), do: NaiveDateTime.utc_now()
  defp now(%Date{}), do: TimeZones.today()

  @doc """
  A number with the language's digits and separators: `1,284` in English, `1.284` in German,
  `١٬٢٨٤` in Saudi Arabian Arabic. Other options are `Localize.Number.to_string/2`'s, such as
  `format: :percent` or `fractional_digits: 1`.
  """
  @spec number(term(), keyword()) :: String.t()
  def number(value, opts \\ [])

  def number(value, opts) when is_number(value) or is_struct(value, Decimal),
    do: write(&Localize.Number.to_string/2, value, opts)

  def number(_not_a_number, _opts), do: ""

  @doc """
  A number shortened as the language shortens it: `8.4K`, `1.2M` in English, `1,2 Mio.` in German.
  """
  @spec compact(term(), keyword()) :: String.t()
  def compact(value, opts \\ []), do: number(value, Keyword.put(opts, :format, :short))

  @doc """
  Phrases joined as the language joins a list: `a, b, and c` in English, `a, b und c` in German.
  `list_style: :or` joins with "or".
  """
  @spec list([String.t()], keyword()) :: String.t()
  def list(items, opts \\ [])

  def list(items, opts) when is_list(items), do: write(&Localize.List.to_string/2, items, opts)

  def list(_not_a_list, _opts), do: ""

  @doc """
  The message `msgid` of `domain` in `MishkaCmsCore.Gettext`, translated and formatted with
  `bindings` as `gettext/2` would, but with no bidi isolates (U+2066 to U+2069) around its
  placeholders: for text that is not shown in a page, such as a mail subject, a plain-text mail or
  an API error message, where the marks would be characters of the value.

  The message is written with `gettext_noop/1` (or `dgettext_noop/2`), so it is extracted:

      plain("default", gettext_noop("Test email from {$site}"), site: "Acme")
      #=> "Test email from Acme"

  A page keeps `gettext/2`: in a page the marks show a right-to-left value inside a left-to-right
  sentence, or the reverse, the right way round.

  It is `dgettext/3` of the message with the `__localize_bidi__: :none` binding, so it is
  formatted, a `.match` message's form picked and the tests' untranslated marker put in front,
  exactly as a page reads it, only with no isolates added. An isolate a binding's value carries
  itself is kept, as it is part of that value.
  """
  @spec plain(String.t(), String.t(), keyword() | map()) :: String.t()
  def plain(domain, msgid, bindings \\ []) do
    bindings
    |> Map.new()
    |> Map.put(:__localize_bidi__, :none)
    |> then(&Gettext.dgettext(MishkaCmsCore.Gettext, domain, msgid, &1))
  end

  @isolates ["\u2066", "\u2067", "\u2068", "\u2069"]

  @doc """
  `text` without bidi isolates (U+2066 to U+2069): for a text a message formatted for a page, such
  as a label `gettext/2` wrote, that goes somewhere the marks would be characters of the value — a
  mail subject, a log line, a field stored as data. A message of your own is written with `plain/3`
  instead, which formats it without them. Anything that is not a string reads as `""`.

      unmark("Continue with \\u2068GitHub\\u2069") #=> "Continue with GitHub"
  """
  @spec unmark(term()) :: String.t()
  def unmark(text) when is_binary(text), do: String.replace(text, @isolates, "")
  def unmark(_not_text), do: ""

  @doc """
  `strings` in the language's alphabetical order — accents, case and its own letters where it puts
  them (CLDR collation).
  """
  @spec sort([String.t()], keyword()) :: [String.t()]
  def sort(strings, opts \\ []) when is_list(strings),
    do: Localize.Collation.sort(strings, opts |> reader() |> Keyword.take([:locale]))

  @doc """
  `items` in the language's alphabetical order of the name `name_of` reads from each (CLDR
  collation): `élan` before `Zoe` in English, `å`, `ä` and `ö` after `z` in Swedish. Each name's sort
  key is computed once, so a long list costs one key per item.

      Localized.sort_by(sites, &to_string(&1.name))
      Localized.sort_by(Languages.known(), &Languages.name/1, locale: "sv")
  """
  @spec sort_by([item], (item -> String.t()), keyword()) :: [item] when item: term()
  def sort_by(items, name_of, opts \\ []) when is_list(items) do
    collation =
      opts |> reader() |> Keyword.get_lazy(:locale, &Localize.get_locale/0) |> collation()

    items
    |> Enum.map(&{sort_key(name_of.(&1), collation), &1})
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp collation(locale) do
    case Localize.Collation.Options.from_locale(locale) do
      %Localize.Collation.Options{} = options -> options
      {:error, _no_tailoring} -> Localize.Collation.Options.from_locale(:en)
    end
  end

  defp sort_key(name, collation) when is_binary(name) do
    case Localize.Collation.sort_key(name, collation) do
      key when is_binary(key) -> key
      {:error, _not_utf8} -> name
    end
  end

  defp sort_key(_no_name, _collation), do: ""

  @doc """
  The name of the language `code` names, in the reader's language: `language("de")` is `German`
  in English and `Deutsch` in German. A region is the language's own name where CLDR has one —
  `pt-BR` is `Brazilian Portuguese` — and in brackets where it has none, `ar-AE` is
  `Arabic (United Arab Emirates)`. `nil` for a code CLDR does not know.
  """
  @spec language(String.t(), keyword()) :: String.t() | nil
  def language(code, opts \\ [])

  def language(code, opts) when is_binary(code) do
    case Localize.Locale.LocaleDisplay.display_name(
           code,
           opts |> reader() |> Keyword.take([:locale]) |> Keyword.put(:language_display, :dialect)
         ) do
      {:ok, name} -> name
      {:error, _unknown} -> nil
    end
  end

  def language(_no_code, _opts), do: nil

  # strftime directive -> {the CLDR skeleton field it stands for, its letters}. A directive that
  # writes a name (a month, a weekday, AM/PM) is what makes a format one the reader's language writes
  # differently; a format of numbers alone is written as it is.
  @named_directives ~w(a A b B h p P)
  @fields %{
    "Y" => {:year, "y"},
    "y" => {:year, "y"},
    "m" => {:month, "MM"},
    "b" => {:month, "MMM"},
    "h" => {:month, "MMM"},
    "B" => {:month, "MMMM"},
    "a" => {:weekday, "E"},
    "A" => {:weekday, "EEEE"},
    "d" => {:day, "d"},
    "e" => {:day, "d"},
    "H" => {:hour, "H"},
    "k" => {:hour, "H"},
    "I" => {:hour, "h"},
    "l" => {:hour, "h"},
    "M" => {:minute, "m"},
    "S" => {:second, "s"}
  }
  @order [:year, :month, :weekday, :day, :hour, :minute, :second]
  @skeletons for year <- ["", "y"],
                 month <- ["", "MM", "MMM", "MMMM"],
                 weekday <- ["", "E", "EEEE"],
                 day <- ["", "d"],
                 hour <- ["", "H", "h"],
                 minute <- ["", "m"],
                 second <- ["", "s"],
                 skeleton = year <> month <> weekday <> day <> hour <> minute <> second,
                 skeleton != "",
                 into: %{},
                 do: {skeleton, String.to_atom(skeleton)}

  @doc """
  A date, a time or both, for a `Calendar.strftime/2` format, in the reader's language — the
  function `MishkaGervaz` calls through its `:date_formatter` hook (`config :mishka_gervaz,
  :date_formatter, {MishkaCmsCore.Localized, :gervaz_date}`, which the core sets when it starts),
  so a gervaz table column or media card writes `13. Aug. 2026` to a German reader where its format
  says `"%b %d, %Y"`.

  A format that writes a name — `%a`, `%A`, `%b`, `%B`, `%h`, `%p` — is read as the CLDR skeleton of
  the fields it holds (`"%b %d, %Y"` is `:yMMMd`, `"%a %H:%M"` is `:EHm`), which each language
  writes in its own order, and as `:medium` when its fields make none. A format of numbers alone
  (`"%Y-%m-%d"`) stays as written: it is the same in every language.

  A moment is told on the site's clock, as everywhere here. A page's own fixed format goes through this
  too, in place of `Calendar.strftime/2`, which writes UTC.

      gervaz_date(~D[2026-08-13], "%b %d, %Y")  #=> "Aug 13, 2026"
      gervaz_date(~D[2026-08-13], "%Y-%m-%d")   #=> "2026-08-13"
  """
  @spec gervaz_date(term(), String.t()) :: String.t()
  def gervaz_date(%struct{} = value, format)
      when struct in [Date, Time, DateTime, NaiveDateTime] and is_binary(format) do
    directives =
      for [_whole, letter] <- Regex.scan(~r/%[-_0^#]?\d*([a-zA-Z])/, format), do: letter

    case Enum.any?(directives, &(&1 in @named_directives)) do
      true -> named(value, skeleton(directives))
      false -> value |> on_clock(nil) |> Calendar.strftime(format)
    end
  end

  def gervaz_date(_no_moment, _format), do: ""

  defp skeleton(directives) do
    fields =
      for letter <- directives,
          {field, letters} <- [@fields[letter]],
          into: %{},
          do: {field, letters}

    Map.get(@skeletons, Enum.map_join(@order, &Map.get(fields, &1, "")), :medium)
  end

  defp named(%Date{} = value, format), do: date(value, format)
  defp named(%Time{} = value, format), do: time(value, format)
  defp named(value, format), do: datetime(value, format)

  defp write_moment(fun, value, opts) do
    {zone, opts} = Keyword.pop(opts, :time_zone)
    write(fun, on_clock(value, zone), opts)
  end

  # `nil` is the process's clock, which only a moment in UTC is put on: one that carries another was
  # put on it by its caller.
  defp on_clock(%NaiveDateTime{} = value, zone),
    do: value |> DateTime.from_naive!("Etc/UTC") |> on_clock(zone)

  defp on_clock(%DateTime{time_zone: "Etc/UTC"} = value, nil),
    do: TimeZones.shift(value, TimeZones.current())

  defp on_clock(%DateTime{} = value, zone) when is_binary(zone), do: TimeZones.shift(value, zone)
  defp on_clock(value, _zone), do: value

  defp write(fun, value, opts) do
    case fun.(value, reader(opts)) do
      {:ok, text} -> text
      {:error, _cannot} -> ""
    end
  end

  # A `:locale` is validated once and handed on as its tag; one CLDR has no locale for (`xx`, `tlh`)
  # is dropped, and the process's own is read, so nothing is written in CLDR's bare root forms.
  defp reader(opts) do
    case Keyword.fetch(opts, :locale) do
      {:ok, locale} -> with_tag(opts, Localize.validate_locale(locale))
      :error -> opts
    end
  end

  defp with_tag(opts, {:ok, %{matched_locale_id: id} = tag}) when id not in [:und, nil],
    do: Keyword.put(opts, :locale, tag)

  defp with_tag(opts, _no_cldr_locale), do: Keyword.delete(opts, :locale)
end
