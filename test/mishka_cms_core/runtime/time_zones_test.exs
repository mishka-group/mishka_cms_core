# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.TimeZonesTest do
  @moduledoc """
  The time zone of a site (`MishkaCmsCore.Runtime.TimeZones`): two sites with two clocks, one of them
  through both changes of its summer time, and what a process that works for one of them writes.

  `async: false`: the settings cache is process-global.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory
  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias MishkaCmsCore.Activity.{ActivityEntry, Query}
  alias MishkaCmsCore.Install.Bootstrap
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.{Languages, LiveViewHelpers, Site, TimeZones, Translations}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCoreWeb.Templates.ActivityTimeline
  alias MishkaGervaz.Form.Types.Field.DateTime, as: DateTimeField
  alias MishkaGervaz.Messages
  alias MishkaGervaz.Table.Types.Filter.DateRange
  alias MishkaGervaz.Table.Web.State

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)

    :ok = Languages.speak("en")

    berlin = create_site!()
    tokyo = create_site!()
    {:ok, _} = Settings.put("site.time_zone", "Europe/Berlin", site_id: berlin.id)
    {:ok, _} = Settings.put("site.time_zone", "Asia/Tokyo", site_id: tokyo.id)

    {:ok, berlin: berlin, tokyo: tokyo}
  end

  describe "the zone of a site" do
    test "is its own, else the Global one, else UTC", %{berlin: berlin} do
      other = create_site!()

      assert TimeZones.site(berlin.id) == "Europe/Berlin"
      assert TimeZones.site(other.id) == "Etc/UTC"
      assert TimeZones.site(nil) == "Etc/UTC"

      {:ok, _} = Settings.put("site.time_zone", "America/New_York")
      assert TimeZones.site(other.id) == "America/New_York"
      assert TimeZones.site(berlin.id) == "Europe/Berlin"
    end

    test "that nobody knows leaves the times in UTC", %{berlin: berlin} do
      assert {:error, "Choose a time zone from the list."} = TimeZones.cast("Mars/Olympus")

      {:ok, _} = Settings.put("site.time_zone", "Mars/Olympus", site_id: berlin.id)
      :ok = TimeZones.put_site(berlin.id)
      assert Localized.time(~U[2026-07-03 18:00:00Z], :Hm) == "18:00"
      assert_moment(TimeZones.starts_at(~D[2026-07-03]), ~U[2026-07-03 00:00:00Z])
    end

    test "is kept under one name, whichever the browser used" do
      assert {:ok, zone} = TimeZones.cast("Asia/Kolkata")
      assert {:ok, ^zone} = TimeZones.cast("Asia/Calcutta")
      assert zone in TimeZones.known()
    end
  end

  test "a zone nobody knows does not stop an install: the first site follows the Global one" do
    {:ok, _} = Settings.put("site.time_zone", "America/New_York")
    answers = %{site_name: "First", host: "first.example.com", time_zone: "Mars/Olympus"}

    assert {:ok, %{site: site}} = Bootstrap.run_part("site", answers, %{}, fn _said -> :ok end)
    assert Settings.get_own("site.time_zone", nil, site.id) == nil
    assert TimeZones.site(site.id) == "America/New_York"
  end

  describe "a gervaz form and table" do
    setup do
      :ok = MishkaCmsCore.Application.put_gervaz_time_zone()
    end

    test "are given the clock of the site of the process, and its words", %{berlin: berlin} do
      assert Application.get_env(:mishka_gervaz, :time_zone) == {TimeZones, :current}
      assert Application.get_env(:mishka_gervaz, :time_zone_name) == {TimeZones, :name}

      :ok = TimeZones.put_site(berlin.id)
      assert apply(TimeZones, :current, []) == "Europe/Berlin"
      assert apply(TimeZones, :name, ["Europe/Berlin"]) == "Central European Time, Berlin"
    end

    test "keep the clock a host set" do
      Application.put_env(:mishka_gervaz, :time_zone, {__MODULE__, :host_clock})
      Application.delete_env(:mishka_gervaz, :time_zone_name)

      on_exit(fn ->
        Application.delete_env(:mishka_gervaz, :time_zone)
        MishkaCmsCore.Application.put_gervaz_time_zone()
      end)

      :ok = MishkaCmsCore.Application.put_gervaz_time_zone()
      assert Application.get_env(:mishka_gervaz, :time_zone) == {__MODULE__, :host_clock}
      assert Application.get_env(:mishka_gervaz, :time_zone_name) == nil
    end

    @tag skip: if(Code.ensure_loaded?(MishkaGervaz.Clock), do: false, else: "needs gervaz 0.0.17")
    test "take a typed time, and count a day, on it", %{berlin: berlin, tokyo: tokyo} do
      written =
        for at <- [~U[2026-07-01 21:59:00.000000Z], ~U[2026-07-01 22:00:00.000000Z]],
            do: Ash.Seed.update!(create_site!(), %{inserted_at: at})

      for {site, typed, found} <- [
            {berlin, "2026-07-02T07:00:00", [List.last(written).id]},
            {tokyo, "2026-07-02T00:00:00", Enum.map(written, & &1.id)}
          ] do
        :ok = TimeZones.put_site(site.id)

        assert DateTimeField.clamp(%{type: :datetime}, ~D[2026-07-02], {9, 0}) == typed

        rows =
          Site
          |> Ash.Query.new()
          |> DateRange.build_query(:inserted_at, %{from: ~D[2026-07-02], to: ~D[2026-07-02]})
          |> Ash.read!(authorize?: false)

        assert rows |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort(found)
      end
    end
  end

  describe "a day" do
    test "begins at the site's midnight, on each side of summer time", %{
      berlin: berlin,
      tokyo: tokyo
    } do
      # Berlin: summer time from 29 March to 25 October 2026.
      assert_moment(TimeZones.starts_at(~D[2026-03-29], berlin.id), ~U[2026-03-28 23:00:00Z])
      assert_moment(TimeZones.starts_at(~D[2026-03-30], berlin.id), ~U[2026-03-29 22:00:00Z])
      assert_moment(TimeZones.starts_at(~D[2026-10-26], berlin.id), ~U[2026-10-25 23:00:00Z])
      assert_moment(TimeZones.starts_at(~D[2026-03-29], tokyo.id), ~U[2026-03-28 15:00:00Z])
    end

    test "begins at its first moment where the clock leaves midnight out, or tells it twice", %{
      berlin: site
    } do
      {:ok, _} = Settings.put("site.time_zone", "Africa/Cairo", site_id: site.id)
      assert_moment(TimeZones.starts_at(~D[2024-04-26], site.id), ~U[2024-04-25 22:00:00Z])

      {:ok, _} = Settings.put("site.time_zone", "America/Havana", site_id: site.id)
      assert_moment(TimeZones.starts_at(~D[2024-11-03], site.id), ~U[2024-11-03 04:00:00Z])
    end

    test "is the one of the site the process works for", %{berlin: berlin, tokyo: tokyo} do
      at = ~U[2026-07-01 16:30:00Z]

      assert TimeZones.using(berlin.id, fn -> TimeZones.day(at) end) == ~D[2026-07-01]
      assert TimeZones.using(tokyo.id, fn -> TimeZones.day(at) end) == ~D[2026-07-02]
      assert TimeZones.today(tokyo.id) == TimeZones.using(tokyo.id, fn -> TimeZones.today() end)
    end
  end

  describe "a time on a page" do
    test "is told on the clock of the process's site, winter and summer", %{
      berlin: berlin,
      tokyo: tokyo
    } do
      :ok = TimeZones.put_site(berlin.id)
      assert Localized.time(~U[2026-03-29 00:59:00Z], :Hm) == "01:59"
      assert Localized.time(~U[2026-03-29 01:00:00Z], :Hm) == "03:00"
      assert Localized.datetime(~U[2026-12-31 23:30:00Z], :yMMMdHm) == "Jan 1, 2027, 00:30"

      :ok = TimeZones.put_site(tokyo.id)
      assert Localized.time(~U[2026-03-29 01:00:00Z], :Hm) == "10:00"
      assert Localized.date(~U[2026-03-29 15:00:00Z], :MMMd) == "Mar 30"

      :ok = TimeZones.put_site(nil)
      assert Localized.time(~U[2026-03-29 01:00:00Z], :Hm) == "01:00"
    end

    test "is the same in a cell of a table and a page's own fixed format", %{tokyo: tokyo} do
      TimeZones.using(tokyo.id, fn ->
        assert Localized.gervaz_date(~U[2026-03-29 15:00:00Z], "%Y-%m-%d %H:%M") ==
                 "2026-03-30 00:00"
      end)
    end

    test "reads a naive moment as UTC, and leaves a day and a shifted moment alone", %{
      tokyo: tokyo
    } do
      TimeZones.using(tokyo.id, fn ->
        assert Localized.time(~N[2026-03-29 15:00:00], :Hm) == "00:00"
        assert Localized.date(~D[2026-03-29], :MMMd) == "Mar 29"
        assert Localized.time(~T[15:00:00], :Hm) == "15:00"

        paris = DateTime.shift_zone!(~U[2026-03-29 15:00:00Z], "Europe/Paris")
        assert Localized.time(paris, :Hm) == "17:00"
      end)
    end

    test "takes another clock by name", %{tokyo: tokyo} do
      TimeZones.using(tokyo.id, fn ->
        assert Localized.time(~U[2026-07-03 18:04:00Z], :Hm, time_zone: "Europe/Berlin") ==
                 "20:04"
      end)
    end

    test "on a public page is the clock of the site it is drawn for", %{
      berlin: berlin,
      tokyo: tokyo
    } do
      :ok = TimeZones.put_site(berlin.id)
      Translations.put_site(tokyo.id)
      assert TimeZones.current() == "Asia/Tokyo"
    end

    test "follows a change of the setting", %{berlin: berlin} do
      :ok = TimeZones.put_site(berlin.id)
      {:ok, _} = Settings.put("site.time_zone", "Asia/Dubai", site_id: berlin.id)
      assert Localized.time(~U[2026-07-03 18:00:00Z], :Hm) == "22:00"
    end

    test "in a task is the clock of the page that started it", %{tokyo: tokyo} do
      :ok = LiveViewHelpers.carry_into_tasks()
      :ok = TimeZones.put_site(tokyo.id)

      told = Messages.in_caller_locale(fn -> Localized.time(~U[2026-03-29 15:00:00Z], :Hm) end)
      assert told |> Task.async() |> Task.await() == "00:00"
    end
  end

  test "using/2 gives the process its site back, even when the work raises", %{
    berlin: berlin,
    tokyo: tokyo
  } do
    :ok = TimeZones.put_site(berlin.id)

    assert_raise RuntimeError, fn -> TimeZones.using(tokyo.id, fn -> raise "stopped" end) end
    assert TimeZones.current() == "Europe/Berlin"
  end

  describe "the activity log" do
    setup %{berlin: berlin, tokyo: tokyo} do
      %{id: id} = Oban.insert!(Oban.Job.new(%{}, worker: "Probe.Worker"))

      # 16:30 in UTC: the same day in Berlin, the next one in Tokyo.
      at = DateTime.new!(Date.add(Date.utc_today(), -30), ~T[16:30:00.000000])

      from(j in Oban.Job, where: j.id == ^id)
      |> MishkaCmsCore.Repo.update_all(set: [inserted_at: at, state: "completed"])

      {:ok, at: at, day: DateTime.to_date(at), sites: [berlin, tokyo]}
    end

    test "counts a day's entries by the clock its headings are read on", %{
      day: day,
      sites: [berlin, tokyo]
    } do
      in_berlin = TimeZones.using(berlin.id, fn -> Query.day_counts(%{}) end)
      in_tokyo = TimeZones.using(tokyo.id, fn -> Query.day_counts(%{}) end)

      assert in_berlin[day] == 1
      refute Map.has_key?(in_tokyo, day)
      assert in_tokyo[Date.add(day, 1)] == 1
    end
  end

  test "Today above a list is the day of the site", %{tokyo: tokyo} do
    TimeZones.using(tokyo.id, fn ->
      begins = TimeZones.starts_at(TimeZones.today())

      assert day_heading(begins) =~ "Today"
      refute day_heading(DateTime.add(begins, -1)) =~ "Today"
    end)
  end

  describe "a new site" do
    test "keeps the zone it was made with, and no zone when none was given" do
      site = new_site!(%{time_zone: "Asia/Dubai"})
      assert Settings.get_own("site.time_zone", nil, site.id) == "Asia/Dubai"

      quiet = new_site!(%{})
      assert Settings.get_own("site.time_zone", nil, quiet.id) == nil
      assert TimeZones.site(quiet.id) == "Etc/UTC"
    end

    test "is not made with a zone nobody knows" do
      assert {:error, %Ash.Error.Invalid{errors: errors}} = new_site(%{time_zone: "Mars/Olympus"})
      assert Enum.any?(errors, &(&1.field == :time_zone))
    end
  end

  describe "the choices" do
    test "are found by a name people use, by the city and by the difference to UTC" do
      options = Map.new(TimeZones.options(), &{&1.id, &1})

      assert options["America/New_York"].label =~ "Eastern Time"
      assert options["America/New_York"].label =~ "New York"
      assert options["Asia/Tokyo"].sub =~ "UTC+09:00"
      assert options["Etc/UTC"].label == "Coordinated Universal Time"
      assert map_size(options) == length(TimeZones.known())
    end

    test "can each be stored" do
      for zone <- TimeZones.known(), do: assert({:ok, ^zone} = TimeZones.cast(zone))
    end
  end

  defp day_heading(at) do
    %{static: static} = state = State.init("activity", ActivityEntry, %{id: "u", site_id: nil})

    entry =
      ActivityEntry.from_entry(%{
        id: "probe",
        severity: :info,
        message: "Probed",
        inserted_at: at,
        first_of_day?: true,
        day_count: 1
      })

    %{__changed__: nil, id: "row", record: entry, static: static, state: state, myself: nil}
    |> ActivityTimeline.render_item()
    |> rendered_to_string()
  end

  defp assert_moment(at, expected), do: assert(DateTime.compare(at, expected) == :eq)

  defp new_site!(more), do: more |> new_site() |> then(fn {:ok, site} -> site end)

  defp new_site(more) do
    number = System.unique_integer([:positive])

    Site
    |> Ash.Changeset.for_create(
      :create,
      Map.merge(%{name: "clock #{number}", host: "clock-#{number}.test"}, more),
      authorize?: false
    )
    |> Ash.create()
  end
end
