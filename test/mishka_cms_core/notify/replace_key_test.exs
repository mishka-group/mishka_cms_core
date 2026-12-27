# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Notify.ReplaceKeyTest do
  @moduledoc """
  One unread row that stays true: a delivery with a `replace_key` renews the recipient's unread row
  of that key, `restate/2` changes its words where it is, and `withdraw/1` takes it back.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.{LiveHooks, Notification}

  @type_ "shop:order:waits"

  setup do
    site = create_site!()
    %{site: site, user: create_user!(site_id: site.id)}
  end

  defp tell(site, users, title, opts \\ []) do
    {:ok, _told} =
      Notify.deliver(
        %{type: @type_, title: title},
        Keyword.merge(
          [users: Enum.map(users, & &1.id), site_id: site && site.id, replace_key: "orders"],
          opts
        )
      )
  end

  defp key(site, opts \\ []),
    do: Keyword.merge([type: @type_, replace_key: "orders", site_id: site.id], opts)

  defp titles(user) do
    Notification
    |> Ash.Query.for_read(:feed)
    |> Ash.read!(actor: user, tenant: user.site_id, page: false)
    |> Enum.map(& &1.title)
  end

  defp read_all(user), do: Notify.mark_all_read(user)

  describe "deliver with a replace_key" do
    test "gives the unread row the new words and brings it to the top", %{site: site, user: user} do
      tell(site, [user], "2 orders")
      Notify.deliver(%{type: "shop:other", title: "Something else"}, user: user.id)
      assert titles(user) == ["Something else", "2 orders"]

      tell(site, [user], "3 orders")
      assert titles(user) == ["3 orders", "Something else"]
      assert LiveHooks.unread_count(user) == 2
    end

    test "leaves a row that was read alone, also once it is unread again",
         %{site: site, user: user} do
      tell(site, [user], "2 orders")
      :ok = read_all(user)
      tell(site, [user], "3 orders")
      assert titles(user) == ["3 orders", "2 orders"]

      Notification
      |> Ash.Query.for_read(:feed)
      |> Ash.read!(actor: user, tenant: site.id, page: false)
      |> List.last()
      |> Ash.Changeset.for_update(:mark_unread, %{}, actor: user, tenant: site.id)
      |> Ash.update!()

      tell(site, [user], "4 orders")
      assert titles(user) == ["4 orders", "2 orders"]
    end

    test "keeps the rows of another key, type, site and person apart", %{site: site, user: user} do
      master = create_user!()
      elsewhere = create_site!()

      tell(site, [user, master], "here")
      tell(elsewhere, [master], "elsewhere")
      tell(nil, [master], "of no site")
      tell(nil, [master], "of no site, again")
      tell(site, [user], "another key", replace_key: "returns")
      Notify.deliver(%{type: "shop:other", title: "another type"}, key(site, user: user.id))

      assert Enum.sort(titles(user)) == ["another key", "another type", "here"]
      assert Enum.sort(titles(master)) == ["elsewhere", "here", "of no site, again"]
    end

    test "without one writes a row each time", %{site: site, user: user} do
      for n <- 1..2, do: tell(site, [user], "#{n}", replace_key: nil)
      assert titles(user) == ["2", "1"]
    end
  end

  describe "restate/2" do
    test "changes the words where the row is, for these people, and writes none",
         %{site: site, user: user} do
      other = create_user!(site_id: site.id)
      silent = create_user!(site_id: site.id)
      tell(site, [user, other], "3 orders")
      Notify.deliver(%{type: "shop:other", title: "Newer"}, user: user.id)
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "notification:#{user.id}:updated")

      :ok = Notify.restate(%{title: "2 orders"}, key(site, users: [user.id, silent.id]))

      assert titles(user) == ["Newer", "2 orders"]
      assert titles(other) == ["3 orders"]
      assert titles(silent) == []
      assert_received %Phoenix.Socket.Broadcast{event: "restate"}

      :ok = read_all(user)
      :ok = Notify.restate(%{title: "1 order"}, key(site))
      assert titles(user) == ["Newer", "2 orders"]
      assert titles(other) == ["1 order"]
    end
  end

  describe "withdraw/1" do
    test "takes the unread rows of its key back, on its own site, and the open bells hear it",
         %{site: site, user: user} do
      master = create_user!()
      reader = create_user!(site_id: site.id)
      elsewhere = create_site!()
      tell(site, [user, master, reader], "3 orders")
      tell(elsewhere, [master], "elsewhere")
      :ok = read_all(reader)
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "notification:#{user.id}:updated")

      :ok = Notify.withdraw(key(site))

      assert titles(user) == []
      assert LiveHooks.unread_count(user) == 0
      assert titles(master) == ["elsewhere"]
      assert titles(reader) == ["3 orders"]
      assert_received %Phoenix.Socket.Broadcast{event: "withdraw"}
    end

    test "of no site leaves every site's rows", %{site: site, user: user} do
      master = create_user!()
      tell(site, [user], "here")
      tell(nil, [master], "of no site")

      :ok = Notify.withdraw(type: @type_, replace_key: "orders", site_id: nil)
      assert {titles(user), titles(master)} == {["here"], []}
    end

    test "takes it back from the people it names only", %{site: site, user: user} do
      other = create_user!(site_id: site.id)
      tell(site, [user, other], "3 orders")

      :ok = Notify.withdraw(key(site, users: [user.id]))
      assert {titles(user), titles(other)} == {[], ["3 orders"]}
    end

    test "holds a delivery that is still in the queue", %{site: site, user: user} do
      on_exit(fn -> Application.put_env(:mishka_cms_core, :env_test?, true) end)
      # Outside of tests a delivery is a job.
      Application.put_env(:mishka_cms_core, :env_test?, false)
      tell(site, [user], "3 orders")
      tell(site, [user], "a return", replace_key: "returns")
      :ok = Notify.withdraw(key(site))

      assert %{failure: 0} = Oban.drain_queue(queue: :notify)
      assert titles(user) == ["a return"]
    end

    test "neither is the reader's own, on their own row", %{site: site, user: user} do
      tell(site, [user], "3 orders")
      own = [actor: user, tenant: site.id]
      [row] = Ash.read!(Notification, own)

      assert {:error, %Ash.Error.Forbidden{}} =
               row |> Ash.Changeset.for_update(:restate, %{title: "Mine"}, own) |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(row, own ++ [action: :withdraw])
      assert titles(user) == ["3 orders"]
    end

    test "names its site, always" do
      assert_raise KeyError, fn -> Notify.withdraw(type: @type_, replace_key: "orders") end
    end
  end
end
