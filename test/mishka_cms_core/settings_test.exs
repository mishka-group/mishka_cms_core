# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.SettingsTest do
  @moduledoc """
  Real tests for the settings store: the arçade writes through the durable `Setting` resource and the
  ETS cache, and reads come back from RAM. The ETS cache is process-global (not sandboxed), so each
  test refreshes it from the (rolled-back) database in `on_exit`.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Setting
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  require Ash.Query

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    :ok
  end

  describe "get/2 and put/3" do
    test "round-trips a scalar value through the database and the RAM cache" do
      assert {:ok, "MishkaCMS"} = Settings.put("site.title", "MishkaCMS")

      # Read comes from ETS, not the DB.
      assert Settings.get("site.title") == "MishkaCMS"

      # And it is durable: exactly one row, value wrapped.
      assert [row] =
               Setting |> Ash.Query.filter(key == "site.title") |> Ash.read!(authorize?: false)

      assert row.value == %{"value" => "MishkaCMS"}
    end

    test "returns the default for an unknown key" do
      assert Settings.get("does.not.exist", 10) == 10
      assert Settings.get("does.not.exist") == nil
    end

    test "put/3 is an upsert — a second write updates in place, no duplicate row" do
      {:ok, _} = Settings.put("blog.posts_per_page", 10)
      {:ok, _} = Settings.put("blog.posts_per_page", 25)

      assert Settings.get("blog.posts_per_page") == 25

      assert Setting
             |> Ash.Query.filter(key == "blog.posts_per_page")
             |> Ash.count!(authorize?: false) == 1
    end

    test "stores non-scalar values (booleans, lists)" do
      {:ok, _} = Settings.put("cms.offline", false, category: "general")
      {:ok, _} = Settings.put("blog.tags", ["elixir", "phoenix"])

      assert Settings.get("cms.offline") == false
      assert Settings.get("blog.tags") == ["elixir", "phoenix"]
    end

    test "records the category and source for the settings page / extensions" do
      {:ok, _} = Settings.put("blog.posts_per_page", 10, category: "blog", source: :extension)

      setting =
        Setting
        |> Ash.Query.filter(key == "blog.posts_per_page")
        |> Ash.read_one!(authorize?: false)

      assert setting.category == "blog"
      assert setting.source == :extension
    end
  end

  test "all_global/0 returns every cached global setting unwrapped" do
    {:ok, _} = Settings.put("a.one", 1)
    {:ok, _} = Settings.put("a.two", "two")

    all = Settings.all_global()
    assert all["a.one"] == 1
    assert all["a.two"] == "two"
  end

  describe "what a page that lists every site asks" do
    setup do
      Settings.load_definitions()
      on_exit(fn -> :persistent_term.erase({Settings, :definitions}) end)
      {:ok, one: create_site!(), two: create_site!()}
    end

    test "sites_with_own/1 names the sites that set a setting themselves", ctx do
      {:ok, _} = Settings.put("site.tagline", "Everywhere", site_id: nil)
      assert Settings.sites_with_own("site.tagline") == MapSet.new()

      {:ok, _} = Settings.put("site.tagline", "Here", site_id: ctx.one.id)
      assert Settings.sites_with_own("site.tagline") == MapSet.new([ctx.one.id])
    end

    test "a secret is set or not set, and a blank one is not set", ctx do
      key = "mailer.resend.api_key"
      {:ok, _} = Settings.put(key, "re_hidden", site_id: ctx.one.id)
      {:ok, _} = Settings.put(key, "", site_id: ctx.two.id)

      assert Settings.sites_with_own(key) == MapSet.new([ctx.one.id])
      assert Settings.secret_set?(key, ctx.one.id)
      refute Settings.secret_set?(key, ctx.two.id)
    end
  end

  test "shown_when/3 says which setting the definition follows" do
    shown = Settings.shown_when(%{key: "probe.token"}, "probe.provider", "one")

    assert shown.shown_while == "probe.provider"
    assert Settings.visible?(shown, %{"probe.provider" => "one"})
    refute Settings.visible?(shown, %{"probe.provider" => "two"})
  end

  describe "authorization" do
    test "writes require a master/admin actor (reads are open)" do
      # No actor + authorization on → the write policy forbids it.
      assert {:error, %Ash.Error.Forbidden{}} =
               Setting
               |> Ash.Changeset.for_create(:master_set, %{key: "x.y", value: %{"value" => 1}})
               |> Ash.create()

      # Reads are open.
      assert {:ok, _} = Setting |> Ash.Query.for_read(:read) |> Ash.read()
    end
  end

  # THE CACHE IS PER NODE, THE CLUSTER IS NOT. `Settings.put/3` refreshes the key locally as soon as
  # its Ash write returns, so one machine was always right — but with `DNSCluster` there are several,
  # and a setting written on one node stayed stale on every other until that node restarted. There is
  # no second node in a test, so these drive the seam itself: the broadcast the resource already
  # publishes, delivered to a cache that did not write the row.
  describe "a write from another node" do
    defp remote_broadcast(setting, event) do
      Phoenix.PubSub.broadcast(
        MishkaCmsCore.PubSub,
        "setting:#{event}",
        %Phoenix.Socket.Broadcast{
          topic: "setting:#{event}",
          event: event,
          payload: %Ash.Notifier.Notification{
            resource: MishkaCmsCore.Runtime.Setting,
            data: setting
          }
        }
      )

      # The cache handles it in its own process; sync on a call so the assertion is not a race.
      _ = SettingsState.all_global()
      :sys.get_state(SettingsState)
    end

    test "reaches this node's cache" do
      {:ok, _} = Settings.put("cluster.probe", "written here")
      assert Settings.get("cluster.probe") == "written here"

      # The row moves on, and then the cache is put back to what it held before — which is the state
      # this node would be in had another node done the writing.
      {:ok, _} = Settings.put("cluster.probe", "written elsewhere")

      updated =
        Setting
        |> Ash.Query.filter(key == "cluster.probe")
        |> Ash.read_one!(action: :read_any, authorize?: false)

      :ets.insert(:mishka_cms_settings, {{nil, "cluster.probe"}, %{"value" => "written here"}})
      assert Settings.get("cluster.probe") == "written here", "precondition: cache is stale"

      remote_broadcast(updated, "updated")

      assert Settings.get("cluster.probe") == "written elsewhere"
    end

    test "a destroy elsewhere clears it here" do
      {:ok, _} = Settings.put("cluster.gone", "here")
      assert Settings.get("cluster.gone") == "here"

      setting =
        Setting
        |> Ash.Query.filter(key == "cluster.gone")
        |> Ash.read_one!(action: :read_any, authorize?: false)

      :ok = Ash.destroy(setting, action: :master_destroy, authorize?: false)
      :ets.insert(:mishka_cms_settings, {{nil, "cluster.gone"}, %{"value" => "here"}})

      assert Settings.get("cluster.gone") == "here",
             "precondition: cache still holds the deleted row"

      remote_broadcast(setting, "destroyed")

      assert Settings.get("cluster.gone", :absent) == :absent
    end
  end

  describe "text/1 — a definition's words, in the reader's language" do
    test "translates a marked text, and a text built from another" do
      MishkaCmsCore.Runtime.Languages.speak("ar")
      on_exit(fn -> MishkaCmsCore.Runtime.Languages.speak("en") end)

      assert Settings.text("Sites") == "[ar] Sites"

      assert unmarked(Settings.text({"{$label} — position", label: "Sites"})) ==
               "[ar] [ar] Sites — position"
    end

    test "returns a text no translation knows as it is, and nil as nil" do
      assert Settings.text("A label nobody translated") == "A label nobody translated"
      assert Settings.text(nil) == nil
    end
  end

  describe "seal/2 and open/2" do
    test "an extension seals its own secret under its own purpose, and only that purpose opens it" do
      sealed = Settings.seal("sk-live-1234", "my extension key")

      refute sealed =~ "sk-live-1234"
      assert Settings.open(sealed, "my extension key") == "sk-live-1234"
      assert Settings.open(sealed, "another purpose") == nil
      assert Settings.open(sealed) == nil
    end

    test "the settings' own purpose is the default, and what secret/2 opens" do
      sealed = Settings.seal("sk-live-1234")

      assert Settings.open(sealed) == "sk-live-1234"
      assert Settings.open("not sealed") == nil
      assert Settings.seal("") == nil
      assert Settings.seal(nil) == nil
      assert Settings.open(nil) == nil
    end
  end
end
