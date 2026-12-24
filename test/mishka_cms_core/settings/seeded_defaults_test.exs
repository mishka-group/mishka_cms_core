# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.SeededDefaultsTest do
  @moduledoc """
  A declared default is stored as the global row at the first start. When a later version declares
  another one, the row follows it as long as nobody wrote the setting; what somebody saved stays.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Setting
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  require Ash.Query

  defmodule Provider do
    @moduledoc false
    def definitions, do: Application.get_env(:mishka_cms_core, __MODULE__, [])
  end

  @order "seeded_probe.order"

  setup do
    providers = Application.get_env(:mishka_cms_core, :settings_providers, [])
    snapshot = SettingsState.snapshot()
    Application.put_env(:mishka_cms_core, :settings_providers, [Provider | providers])

    on_exit(fn ->
      Application.put_env(:mishka_cms_core, :settings_providers, providers)
      Application.delete_env(:mishka_cms_core, Provider)
      Settings.load_definitions()
      SettingsState.restore(snapshot)
    end)

    Settings.load_definitions()
    :ok
  end

  defp start_with(definitions) do
    Application.put_env(:mishka_cms_core, Provider, definitions)
    Settings.load_definitions()
  end

  defp order(default), do: Settings.define(@order, :integer, default: default)

  defp row(key) do
    Setting
    |> Ash.Query.filter(key == ^key and is_nil(site_id))
    |> Ash.read_one!(action: :read_any, authorize?: false)
  end

  defp value(key), do: {Settings.get(key), row(key).value["value"]}

  test "a default nobody changed follows the declared one, again and again" do
    for default <- [40, 50, 20] do
      start_with([order(default)])
      assert value(@order) == {default, default}
    end
  end

  test "a value somebody saved stays, also when it was saved as the default of then" do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    for saved <- [70, 40] do
      start_with([order(40)])
      {:ok, ^saved} = Settings.put_as(master, @order, saved)
      start_with([order(50)])

      assert value(@order) == {saved, saved}
    end
  end

  test "a value written before the setting was declared stays" do
    {:ok, 70} = Settings.put(@order, 70)
    start_with([order(40)])
    start_with([order(50)])

    assert value(@order) == {70, 70}
  end

  test "every setting with a stored default follows, whichever scope and type it has" do
    declare = fn number, list ->
      [
        Settings.define("seeded_probe.master", :integer, default: number, scope: :master),
        Settings.define("seeded_probe.both", :integer, default: number, scope: :both),
        Settings.define("seeded_probe.list", :list, default: list)
      ]
    end

    start_with(declare.(1, ["en"]))
    start_with(declare.(2, ["en", "he"]))

    assert value("seeded_probe.master") == {2, 2}
    assert value("seeded_probe.both") == {2, 2}
    assert value("seeded_probe.list") == {["en", "he"], ["en", "he"]}
  end

  test "a site's own value stays" do
    site = create_site!()
    start_with([order(40)])
    {:ok, 70} = Settings.put(@order, 70, site_id: site.id)
    start_with([order(50)])

    assert Settings.get(@order, nil, site.id) == 70
    assert value(@order) == {50, 50}
  end

  test "loading the same declarations again asks the database nothing" do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    start_with([order(40)])
    {:ok, 70} = Settings.put_as(master, @order, 70)

    assert queries(fn -> start_with([order(40)]) end) == 0
    assert queries(fn -> start_with([order(50)]) end) == 1
  end

  defp queries(fun) do
    test = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:mishka_cms_core, :repo, :query],
      fn _event, _measurements, meta, _config ->
        if self() == test and meta.source == "cms_settings", do: send(test, id)
      end,
      nil
    )

    fun.()
    :telemetry.detach(id)
    count(id, 0)
  end

  defp count(id, counted) do
    receive do
      ^id -> count(id, counted + 1)
    after
      0 -> counted
    end
  end
end
