# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.ApplicationTest do
  @moduledoc """
  The boot invariant every plugin in this repo depends on: mishka_installer's Mnesia registry is
  already up when the first plugin starts, and the tree those plugins run under is still standing
  when the suite does.

  Both were silently false whenever `deps/` was built with `MIX_ENV` exported. The library picks its
  own supervision tree in a compile-time branch that reads that variable before the `:project_env`
  the config sets, so it supervised nothing; the plugins then blocked in
  `:mnesia.wait_for_tables/2`, and whoever brought Mnesia up afterwards stopped it under all of them
  at once — more deaths in one moment than any supervisor's restart intensity allows, so every
  plugin tree in the run went down before the first test. Nothing failed out loud: `Hook.call/2`
  simply returned its payload untouched, which for `MishkaCmsCore.Sidebar` means an admin page no
  extension declares, and `Sidebar.PageGuard` refusing it.
  """
  use ExUnit.Case, async: false

  alias MishkaInstaller.Event.Event

  # What `MishkaInstaller.Application` supervises for itself when its branch says to — and the one
  # side of this that can change without us, since `MishkaCmsCore.Application` supervises the
  # complement of it. A release that adds a child (0.1.19 added `Event.Discovery`) would go
  # unsupervised wherever the branch compiled empty unless the core's own list names it, so the
  # library's list is checked against `MishkaCmsCore.Application.installer_tree/0`.

  # A build that compiled the empty branch answers `[]`, which says nothing about what the release
  # names; there is no way to ask it from here, so that answer is admitted rather than guessed at,
  # and the loop below is what carries the invariant in that build.
  test "the installer tree is supervised exactly once, whichever branch the dependency compiled" do
    installer = MishkaCmsCore.Application.installer_tree()

    assert MishkaInstaller.Application.supervised_children() in [[], installer]

    for child <- installer,
        do: assert(Process.whereis(child), "#{inspect(child)} is not running")
  end

  # What is checked is the running application itself, so there is no function of ours to call.
  # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
  test "the event table is loaded, so a plugin's wait_for_tables returns instead of blocking" do
    assert :mnesia.wait_for_tables([Event], 0) == :ok
  end

  # The plugin tree, not the individual plugins: a test may stop or unregister one of those on
  # purpose, and none of them may take the tree with it. This is the assertion the regression broke
  # — `MishkaCmsCore.Supervisor` was gone before the first test, and every `Hook.call/2` in the run
  # answered with its own payload.
  # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
  test "the tree this application supervises its plugins under is still up" do
    assert Process.whereis(MishkaCmsCore.Supervisor)
  end

  describe "the time zone database" do
    setup do
      before = Calendar.get_time_zone_database()
      on_exit(fn -> Calendar.put_time_zone_database(before) end)
    end

    test "is set at boot, so a date moves into any IANA zone" do
      assert Calendar.get_time_zone_database() == Tz.TimeZoneDatabase
      assert :ok = MishkaCmsCore.Application.put_time_zone_database()
      assert {:ok, berlin} = DateTime.shift_zone(~U[2026-12-02 12:00:00Z], "Europe/Berlin")
      assert berlin.hour == 13
      assert {:ok, kolkata} = DateTime.shift_zone(~U[2026-12-02 12:00:00Z], "Asia/Kolkata")
      assert {kolkata.hour, kolkata.minute} == {17, 30}
    end

    test "is put only when none is set, so a host's own choice stays" do
      Calendar.put_time_zone_database(Calendar.UTCOnlyTimeZoneDatabase)
      assert :ok = MishkaCmsCore.Application.put_time_zone_database()
      assert Calendar.get_time_zone_database() == Tz.TimeZoneDatabase

      Calendar.put_time_zone_database(MishkaCmsCore.ApplicationTest.HostZones)
      assert :ok = MishkaCmsCore.Application.put_time_zone_database()
      assert Calendar.get_time_zone_database() == MishkaCmsCore.ApplicationTest.HostZones
    end
  end
end
