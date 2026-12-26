# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.States.SettingsStateTest do
  @moduledoc """
  The settings cache while the database does not answer: what is known stays, and it is read again
  by itself. The settings' table is renamed for that, so a read really fails; the test's transaction
  gives it back.
  """
  use MishkaCmsCore.DataCase, async: false

  import ExUnit.CaptureLog

  alias MishkaCmsCore.{Repo, Settings}
  alias MishkaCmsCore.Runtime.Setting
  alias MishkaCmsCore.Runtime.States.SettingsState

  @key "settings_state.kept"
  @unread [:mishka_cms, :settings, :unread]
  @read_again [:mishka_cms, :settings, :read_again]

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    ref = :telemetry_test.attach_event_handlers(self(), [@unread, @read_again])
    on_exit(fn -> :telemetry.detach(ref) end)
    {:ok, site: create_site!(), ref: ref}
  end

  defp database(:gone), do: Repo.query!("ALTER TABLE #{table()} RENAME TO #{table()}_gone")
  defp database(:back), do: Repo.query!("ALTER TABLE #{table()}_gone RENAME TO #{table()}")
  defp table, do: AshPostgres.DataLayer.Info.table(Setting)

  # The row alone, as a write whose broadcast never came.
  defp stored(site_id, value) do
    {:ok, row, untold} =
      Setting
      |> Ash.Changeset.for_create(
        :master_set,
        %{key: @key, value: %{"value" => value}, site_id: site_id},
        authorize?: false
      )
      |> Ash.create(return_notifications?: true)

    {row, untold}
  end

  defp told(untold, value),
    do: for(note <- untold, do: put_in(note.data.value, %{"value" => value}))

  # The looks its timer brings, now: a key waits for the second one.
  defp read_again do
    for _round <- 1..2, do: send(SettingsState, :read_again)
    :sys.get_state(SettingsState)
  end

  test "a read that fails keeps the site's own value, and says so once", %{site: site, ref: ref} do
    {:ok, _off} = Settings.put(@key, false, site_id: site.id)
    site_id = site.id
    database(:gone)

    log =
      capture_log(fn ->
        :ok = SettingsState.refresh_key(site_id, @key)
        for _read <- 1..4, do: assert_receive({@unread, ^ref, _count, %{key: @key}})
        :sys.get_state(SettingsState)
      end)

    assert Settings.get(@key, true, site_id) == false
    assert length(String.split(log, "[SettingsState]")) == 2
    assert log =~ "undefined_table"
    refute log =~ site_id

    database(:back)
    assert_receive {@read_again, ^ref, %{count: 1}, _what}
  end

  test "what was written meanwhile is there once the database answers", %{site: site, ref: ref} do
    {:ok, _off} = Settings.put(@key, false, site_id: site.id)
    stored(site.id, true)
    database(:gone)
    capture_log(fn -> :ok = SettingsState.refresh_key(site.id, @key) end)
    database(:back)

    assert_receive {@read_again, ^ref, %{count: 1}, _what}
    assert Settings.get(@key, false, site.id) == true
  end

  # The database holds `false` for the key throughout, so a later read would bring that back.
  test "what is said of an unread setting stands, and is not read over", %{site: %{id: site_id}} do
    {_row, untold} = stored(site_id, false)
    :ok = SettingsState.put(site_id, @key, %{"value" => "restored"})
    snapshot = SettingsState.snapshot()

    says = [
      {fn -> SettingsState.put(site_id, @key, %{"value" => "put"}) end, "put"},
      {fn -> SettingsState.delete(site_id, @key) end, nil},
      {fn -> SettingsState.restore(snapshot) end, "restored"},
      {fn -> untold |> told("broadcast") |> Ash.Notifier.notify() end, "broadcast"}
    ]

    for {say, value} <- says do
      database(:gone)
      :ok = SettingsState.refresh_key(site_id, @key)
      say.()
      database(:back)
      read_again()
      assert {value, Settings.get_own(@key, nil, site_id)} == {value, value}
    end
  end

  test "a key waits a whole round before it is read again, as its broadcast may be on its way" do
    entry = {nil, @key}
    state = %{unread: [], fresh: [entry], again: :first}
    database(:gone)

    assert {:noreply, %{unread: [^entry], fresh: []} = waited} =
             SettingsState.handle_info(:read_again, state)

    refute_received {@unread, _ref, _count, %{key: @key}}

    log = capture_log(fn -> SettingsState.handle_info(:read_again, waited) end)
    assert_received {@unread, _ref, _count, %{key: @key}}
    assert log =~ "[SettingsState]"
  end

  test "a restore stands over a reload that failed", %{site: %{id: site_id}} do
    :ok = SettingsState.put(site_id, @key, %{"value" => "restored"})
    snapshot = SettingsState.snapshot()
    database(:gone)
    :ok = SettingsState.refresh()
    :ok = SettingsState.restore(snapshot)
    database(:back)
    read_again()
    assert Settings.get_own(@key, nil, site_id) == "restored"
  end

  test "a reload that fails keeps everything, and is done once the database answers", ctx do
    %{site: site, ref: ref} = ctx
    {:ok, _off} = Settings.put(@key, false, site_id: site.id)
    server = Process.whereis(SettingsState)
    known = SettingsState.snapshot() |> Enum.sort()
    stored(nil, "for all")
    database(:gone)

    capture_log(fn -> :ok = SettingsState.refresh() end)
    assert SettingsState.snapshot() |> Enum.sort() == known
    assert Process.whereis(SettingsState) == server

    database(:back)
    assert_receive {@read_again, ^ref, %{count: 1}, _what}
    assert Settings.get(@key) == "for all"
    assert Settings.get(@key, true, site.id) == false
  end

  test "a reload drops what is no longer stored", %{site: site} do
    :ok = SettingsState.put(site.id, @key, %{"value" => "never stored"})
    :ok = SettingsState.refresh()
    assert Settings.get(@key, nil, site.id) == nil
  end

  test "a start whose read fails is no start, so nothing is served as if nothing were set" do
    supervisor = MishkaCmsCore.TestSupervisor
    :ok = Supervisor.terminate_child(supervisor, SettingsState)
    database(:gone)

    capture_log(fn ->
      assert {:error, _why} = Supervisor.restart_child(supervisor, SettingsState)
    end)

    database(:back)
    assert {:ok, _server} = Supervisor.restart_child(supervisor, SettingsState)
  end
end
