# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.TimeZones do
  @moduledoc """
  The time zone of a site: the clock its schedules, its "today" and the times on its pages follow.

  Each site sets its own, `site.time_zone` in its General settings; a site that set none follows the
  Global value, and that is `Etc/UTC` until a master changes it. A moment is always kept in UTC, and
  this only says which clock it is told on:

      TimeZones.site(site.id)          #=> "Europe/Berlin"
      TimeZones.today(site.id)         #=> ~D[2026-12-27]
      TimeZones.now(site.id)           #=> #DateTime<2026-12-27 00:30:00+01:00 CET Europe/Berlin>
      TimeZones.starts_at(~D[2026-12-27], site.id) #=> ~U[2026-12-26 23:00:00Z]

  ## A time on a page

  Nothing is asked for a time a page shows. `MishkaCmsCore.Localized` writes every moment on the clock
  of the process (`current/0`), as it writes it in the language of the process, and so do the
  cells of a mishka_gervaz table. The process knows its site:

    * an admin page: the site its admin works in, set by `MishkaCmsCore.Layouts.Nav` and
      `MishkaCmsCore.Accounts.AdminSite`. A master on All sites reads the Global clock;
    * a public page: the site it is drawn for (`MishkaCmsCore.Runtime.Translations.put_site/1`);
    * a task started through `MishkaGervaz.Messages`: its caller's.

  A job, or a process of your own, has no site. It runs inside `using/2`, or asks for the zone by the
  site's id:

      TimeZones.using(site.id, fn -> Localized.datetime(order.paid_at) end)
      Localized.datetime(order.paid_at, :medium, time_zone: TimeZones.site(site.id))

  The site is kept, not its zone, so a page that is open follows a change of the setting the next time
  it draws.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Translations
  alias MishkaCmsCore.Settings

  @setting "site.time_zone"
  @default "Etc/UTC"
  @site_key {__MODULE__, :site}

  @canonical for {_short, %{aliases: [zone | others]}} <- Localize.DateTime.Timezone.timezones(),
                 name <- [zone | others],
                 into: %{},
                 do: {name, zone}

  @doc "The key of the setting a site keeps its time zone in."
  @spec setting() :: String.t()
  def setting, do: @setting

  @doc "The time zone of a site that set none, while Global has none either."
  @spec default() :: String.t()
  def default, do: @default

  @doc """
  The time zone of the site `site_id`, its own or the Global one; for `nil`, the Global one. From the
  settings cache, with no query.
  """
  @spec site(String.t() | nil) :: String.t()
  def site(site_id), do: Settings.get(@setting, @default, site_id) || @default

  @doc "The time it is now on the clock of the site `site_id`; for `nil`, on the Global one."
  @spec now(String.t() | nil) :: DateTime.t()
  def now(site_id), do: shift(DateTime.utc_now(), site(site_id))

  @doc "The day it is now on the clock of the site `site_id`; for `nil`, on the Global one."
  @spec today(String.t() | nil) :: Date.t()
  def today(site_id), do: site_id |> now() |> DateTime.to_date()

  @doc "The time it is now on the clock of this process (`current/0`)."
  @spec now() :: DateTime.t()
  def now, do: shift(DateTime.utc_now(), current())

  @doc "The day it is now on the clock of this process (`current/0`)."
  @spec today() :: Date.t()
  def today, do: DateTime.to_date(now())

  @doc """
  The day `at` falls on, on the clock of this process (`current/0`): what a list grouped by day, or a
  count of today, compares.
  """
  @spec day(DateTime.t()) :: Date.t()
  def day(%DateTime{} = at), do: at |> shift(current()) |> DateTime.to_date()

  @doc """
  Totals for each day on the clock of this process, from totals for each quarter of an hour in UTC:

      SELECT floor(extract(epoch FROM inserted_at) / 900)::bigint, COUNT(*) ... GROUP BY 1

  A quarter lies within one day on every clock. The database is not asked to know the zone, as its
  own list of names may lack one of `known/0`.
  """
  @spec day_totals([{integer(), non_neg_integer()}]) :: %{Date.t() => non_neg_integer()}
  def day_totals(quarters) do
    Enum.reduce(quarters, %{}, fn {quarter, total}, days ->
      day = quarter |> Kernel.*(900) |> DateTime.from_unix!() |> day()
      Map.update(days, day, total, &(&1 + total))
    end)
  end

  @doc """
  The moment, in UTC, the day `date` begins on the clock of the site `site_id`: what a read of "that
  day" compares a stored moment with. Where a change to summer time leaves midnight out, it is the
  first moment after; where midnight comes twice, the first of the two.
  """
  @spec starts_at(Date.t(), String.t() | nil) :: DateTime.t()
  def starts_at(%Date{} = date, site_id), do: midnight(date, site(site_id))

  @doc "`starts_at/2` on the clock of this process (`current/0`)."
  @spec starts_at(Date.t()) :: DateTime.t()
  def starts_at(%Date{} = date), do: midnight(date, current())

  defp midnight(date, zone) do
    date
    |> DateTime.new(~T[00:00:00.000000], zone)
    |> case do
      {:ok, at} -> at
      {:ambiguous, first, _second} -> first
      {:gap, _before, just_after} -> just_after
      {:error, _no_such_zone} -> DateTime.new!(date, ~T[00:00:00.000000])
    end
    |> DateTime.shift_zone!(@default)
  end

  @doc """
  `at` on the clock of `zone`. A moment stays as it is for a zone nobody knows, so a time is told in
  UTC rather than not at all.
  """
  @spec shift(DateTime.t(), String.t()) :: DateTime.t()
  def shift(%DateTime{time_zone: zone} = at, zone), do: at

  def shift(%DateTime{} = at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, shifted} -> shifted
      {:error, _no_such_zone} -> at
    end
  end

  @doc """
  The time zone this process tells time in: the one of the site it renders for
  (`MishkaCmsCore.Runtime.Translations.site/0`), else of the site `put_site/1` named, else the Global
  one.
  """
  @spec current() :: String.t()
  def current do
    case Process.get(@site_key) do
      {:only, site_id} -> site(site_id)
      site_id -> site(Translations.site() || site_id)
    end
  end

  @doc """
  Names the site whose clock this process tells time on; `nil` for the Global one. An admin page
  has this done for it. A page of an extension that works in a site of its own choosing calls it with
  that site.
  """
  @spec put_site(String.t() | nil) :: :ok
  def put_site(site_id) do
    Process.put(@site_key, site_id)
    :ok
  end

  @doc """
  The process dictionary key `put_site/1` writes, which
  `MishkaCmsCore.Runtime.LiveViewHelpers.carry_into_tasks/0` registers so a task tells time as its
  caller does.
  """
  @spec site_key() :: term()
  def site_key, do: @site_key

  @doc """
  Runs `fun` on the clock of the site `site_id`, and gives the process back the site it had, whatever
  `fun` does: for a job, or one text about another site.
  """
  @spec using(String.t() | nil, (-> result)) :: result when result: term()
  def using(site_id, fun) when is_function(fun, 0) do
    previous = Process.put(@site_key, {:only, site_id})

    try do
      fun.()
    after
      Process.put(@site_key, previous)
    end
  end

  @doc """
  Whether `value` names a time zone, as the setting stores it: the IANA name, an older or newer name
  of the same zone under the one `known/0` lists (`Asia/Kolkata` is `Asia/Calcutta`).
  """
  @spec cast(term()) :: {:ok, String.t()} | {:error, String.t()}
  def cast(value) when is_binary(value) do
    zone = Map.get(@canonical, value, value)

    case DateTime.now(zone) do
      {:ok, _now} -> {:ok, zone}
      {:error, _no_such_zone} -> refused()
    end
  end

  def cast(_not_a_name), do: refused()

  defp refused, do: {:error, dgettext_noop("errors", "Choose a time zone from the list.")}

  @doc "The IANA name of every time zone a site can be in, `Etc/UTC` first."
  @spec known() :: [String.t()]
  def known, do: [@default | Localize.known_timezones() -- [@default, "Etc/Unknown"]]

  @doc """
  What people call `zone`, in the language of the process: the name of its time, then its city
  (`Eastern Time, New York`). A zone with no city is the name of its time alone (`Etc/UTC` is
  `Coordinated Universal Time`), and one CLDR has no name for is written as it is.
  """
  @spec name(String.t()) :: String.t()
  def name(zone) when is_binary(zone) do
    with {:ok, now} <- DateTime.now(zone),
         {:ok, time} <- Localize.DateTime.to_string(now, format: "vvvv") do
      time |> String.replace(~r/\s*\(.*\)\z/, "") |> with_city(now, zone)
    else
      {:error, _unknown} -> zone
    end
  end

  defp with_city(time, _now, "Etc/" <> _no_city), do: time

  defp with_city(time, now, _zone) do
    case Localize.DateTime.to_string(now, format: "VVV") do
      {:ok, city} -> time <> ", " <> city
      {:error, _no_city} -> time
    end
  end

  @doc """
  Every time zone as a choice of a list with a search
  (`MishkaCmsCoreWeb.Live.Admin.Components.SearchPicker`), by name in the reader's language: `:label` is
  `name/1`, `:sub` the difference to UTC today with the IANA name, so "berlin", "central european" and
  "+02:00" all find it. The names are worked out once for each language and kept.
  """
  @spec options() :: [%{id: String.t(), label: String.t(), sub: String.t()}]
  def options do
    now = DateTime.utc_now()

    for {name, zone} <- names(),
        do: %{id: zone, label: name, sub: offset(now, zone) <> " · " <> zone}
  end

  @doc """
  `options/0` as the choices of a form's field, `{label, zone}`: a mishka_gervaz `:select` in `:search`
  mode finds one by its name, its city, its difference to UTC or its IANA name.

      field :time_zone, :select do
        mode :search
        options &MishkaCmsCore.Runtime.TimeZones.choices/0
      end
  """
  @spec choices() :: [{String.t(), String.t()}]
  def choices,
    do: for(%{id: zone, label: name, sub: sub} <- options(), do: {name <> " · " <> sub, zone})

  defp names do
    key = {__MODULE__, :names, to_string(Localize.get_locale())}

    case :persistent_term.get(key, nil) do
      nil -> tap(sorted_names(), &:persistent_term.put(key, &1))
      names -> names
    end
  end

  defp sorted_names, do: known() |> Enum.map(&{name(&1), &1}) |> Localized.sort_by(&elem(&1, 0))

  defp offset(now, zone) do
    %{utc_offset: utc, std_offset: summer} = shift(now, zone)
    minutes = div(utc + summer, 60)
    sign = if minutes < 0, do: "-", else: "+"
    "UTC#{sign}#{two(div(abs(minutes), 60))}:#{two(rem(abs(minutes), 60))}"
  end

  defp two(number), do: number |> Integer.to_string() |> String.pad_leading(2, "0")
end
