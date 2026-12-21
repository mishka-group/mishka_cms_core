# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.VisitorKeyTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.VisitorKey` by itself: whose key a session holds, what it is on each site,
  and that nothing which writes a value out can write this one.
  """
  use ExUnit.Case, async: true

  import Plug.Test, only: [conn: 2, init_test_session: 2]
  import Plug.Conn, only: [assign: 3, get_session: 1, halt: 1]

  alias MishkaCmsCore.Runtime.VisitorKey

  # A plug's result is the conn it assigns to.
  @moduletag :plug_test

  @site %{id: "site-a"}

  defp visit(session \\ %{}, user \\ nil, site \\ @site) do
    :get
    |> conn("/")
    |> init_test_session(session)
    |> assign(:current_site, site)
    |> assign(:current_user, user)
    |> VisitorKey.settle(site)
  end

  defp hash(conn), do: conn |> VisitorKey.of() |> VisitorKey.hash()

  describe "a guest's key" do
    test "is made on the first request and stays through the next ones" do
      first = visit()

      assert first |> get_session() |> visit() |> hash() == hash(first)
    end

    test "is another for each visitor" do
      hashes = for _visitor <- 1..50, do: hash(visit())

      assert hashes == Enum.uniq(hashes)
    end

    test "is another on each site, for the same session" do
      session = get_session(visit())

      refute hash(visit(session, nil, %{id: "site-b"})) == hash(visit(session))
      assert get_session(visit(session, nil, %{id: "site-b"})) == session
    end

    test "is not what the session holds" do
      conn = visit()

      refute VisitorKey.of(conn) == get_session(conn)["visitor_key"]
    end

    test "costs the cookie little" do
      size =
        visit() |> get_session() |> :erlang.term_to_binary() |> Base.encode64() |> byte_size()

      assert size < 250
    end
  end

  describe "whose key it is" do
    test "an account's stays the account's" do
      signed_in = visit(%{}, %{id: "u1"})

      assert signed_in |> get_session() |> visit(%{id: "u1"}) |> hash() == hash(signed_in)
    end

    test "the next person at the browser has a new one, however the session ended" do
      account = visit(%{}, %{id: "u1"})
      session = get_session(account)

      for next <- [nil, %{id: "u2"}], do: refute(hash(visit(session, next)) == hash(account))
    end

    test "a session holding anything else under the name is given a new one" do
      assert %VisitorKey{} = VisitorKey.of(visit(%{"visitor_key" => "forged"}))
    end

    test "an account whose token could not be checked keeps its session as it is" do
      session = %{} |> visit(%{id: "u1"}) |> get_session() |> Map.put("user_token", "unread")

      assert session |> visit() |> get_session() == session
    end

    test "a page is handed neither whose key it is nor what is left to claim" do
      key = %{} |> visit(%{id: "u1"}) |> VisitorKey.of()

      assert %{owner: nil, unclaimed: nil} = key
    end

    test "an answered request writes nothing" do
      conn = :get |> conn("/") |> init_test_session(%{}) |> halt()

      assert conn |> VisitorKey.settle(@site) |> get_session() == %{}
    end
  end

  describe "of/1" do
    test "reads the same key from a LiveView's session as from the request" do
      conn = visit()
      session = conn |> get_session() |> Map.put("current_site", @site)

      assert VisitorKey.of(session) == VisitorKey.of(conn)
    end

    test "is nil with no key, no site or no visitor" do
      session = get_session(visit())

      assert VisitorKey.of(session) == nil
      assert VisitorKey.of(%{"current_site" => @site}) == nil
      assert VisitorKey.of(%{}) == nil
    end
  end

  # EVERY WAY A VALUE LEAVES THE SERVER BY MISTAKE: drawn, put in an address, encoded, logged.
  describe "the key" do
    test "is refused by everything that writes a value into a page, an address or JSON" do
      key = VisitorKey.of(visit())

      assert_raise Protocol.UndefinedError, fn -> Phoenix.HTML.Safe.to_iodata(key) end
      assert_raise Protocol.UndefinedError, fn -> to_string(key) end
      assert_raise Protocol.UndefinedError, fn -> Jason.encode!(key) end
      assert_raise Protocol.UndefinedError, fn -> JSON.encode!(key) end
      assert_raise ArgumentError, fn -> Phoenix.Param.to_param(key) end
    end

    test "inspects as nothing of itself, in the session too" do
      conn = visit(%{}, %{id: "u1"})

      for shown <- [inspect(VisitorKey.of(conn)), inspect(get_session(conn), limit: :infinity)] do
        assert shown =~ "VisitorKey<...>"
        refute shown =~ "value"
        refute shown =~ "u1"
      end
    end

    test "is not in its hash, and the hash is the same every time" do
      key = VisitorKey.of(visit())

      assert VisitorKey.hash(key) =~ ~r/\A[0-9a-f]{64}\z/
      assert VisitorKey.hash(key) == VisitorKey.hash(key)
      refute VisitorKey.hash(key) == Base.encode16(key.value, case: :lower)
    end
  end
end
