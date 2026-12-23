# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.VisitorSessionTest do
  @moduledoc """
  A visitor's key from the cookie to the page, behind the whole browser pipeline: the same on every
  page, in the HTTP render and on the socket, nowhere in what the browser is sent to read, claimed
  once as a guest signs in, and gone for the next person after a sign-out.

  `async: false` — `SiteState` and the event registry are process-global.
  """
  use MishkaCmsCore.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias AshAuthentication.Jwt.Config
  alias MishkaCmsCore.Accounts.{Token, User}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Runtime.VisitorKey
  alias MishkaCmsCore.Test.{EventCannotRun, Installer}
  alias MishkaInstaller.Event.Event

  # A controller test: the conn a request leaves behind is what it checks.
  @moduletag :plug_test

  @page "/_visitor"

  # An extension that keeps something for a guest, telling the test what it was handed.
  defmodule Claims do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "web:request:visitor_signed_in"

    @impl true
    def call(given) do
      send(self(), {:claimed, given})
      {:reply, given}
    end
  end

  defmodule BrokenClaims do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "web:request:visitor_signed_in"

    @impl true
    def call(_given), do: raise("the store is down")
  end

  # Fails the way the test names, each with all it was handed in what it fails with.
  defmodule LeakyClaims do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "web:request:visitor_signed_in"

    def fail_by(way), do: :persistent_term.put(__MODULE__, way)

    @impl true
    def call(given), do: fail(:persistent_term.get(__MODULE__), given)

    defp fail(:raise, given), do: raise("could not claim #{inspect(given)}")
    defp fail(:exit, given), do: exit({:shutdown, given})
    defp fail(:throw, given), do: throw(given)
    defp fail(:no_clause, given), do: only_nil(given)
    defp fail(:bad_argument, given), do: :erlang.apply(:erlang, :binary_to_atom, [given])

    defp fail(:timeout, given) do
      {:ok, store} = Agent.start(fn -> nil end)
      :ok = :sys.suspend(store)
      GenServer.call(store, given, 0)
    end

    # A process of the plugin's own, whose crash report names its arguments.
    defp fail(:crashed_task, given) do
      {:ok, task} = Task.start(__MODULE__, :only_nil, [given])
      monitor = Process.monitor(task)

      receive do
        {:DOWN, ^monitor, :process, ^task, _reason} -> exit(:task_gone)
      end
    end

    def only_nil(nil), do: nil
  end

  # A store that takes what it moves away from under the guest's hash.
  defmodule MovingClaims do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "web:request:visitor_signed_in"

    def keep(hash, thing) do
      __MODULE__ = :ets.new(__MODULE__, [:named_table, :public, :duplicate_bag])
      true = :ets.insert(__MODULE__, {hash, thing})
    end

    def moved,
      do: for([id, thing] <- :ets.match(__MODULE__, {{:account, :"$1"}, :"$2"}), do: {id, thing})

    @impl true
    def call(%{visitor_key: key, user_id: user_id} = given) do
      for {_hash, thing} <- :ets.take(__MODULE__, VisitorKey.hash(key)),
          do: :ets.insert(__MODULE__, {{:account, user_id}, thing})

      {:reply, given}
    end
  end

  defmodule KeySource do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "runtime:page:source"

    @impl true
    def call(%{section: "visitor"} = given),
      do: {:reply, :halt, %{given | source: %{kept_for: VisitorKey.hash(given.visitor_key)}}}

    def call(given), do: {:reply, given}
  end

  setup %{conn: conn} do
    SiteState.clear()
    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)

    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: site.active,
      master: site.master
    })

    :persistent_term.put(:mishka_installed, true)

    on_exit(fn ->
      :persistent_term.erase(:mishka_installed)
      SiteState.clear()
    end)

    %{conn: with_host(conn), site: site}
  end

  # Recycling a conn carries the cookies over and not the Host header, so every request names it.
  defp with_host(conn) do
    conn
    |> Map.put(:host, "localhost")
    |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
  end

  defp visit(conn, path \\ @page), do: conn |> recycle() |> with_host() |> get(path)

  defp hash(conn), do: conn |> VisitorKey.of() |> VisitorKey.hash()

  defp socket_hash(view),
    do: :sys.get_state(view.pid).socket.assigns.visitor_key |> VisitorKey.hash()

  # The browser as it is right after its sign-in: the guest's cookies with the account's token.
  defp sign_in(conn, user) do
    conn
    |> recycle()
    |> with_host()
    |> Plug.Test.init_test_session(Plug.Conn.get_session(conn))
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
    |> get(@page)
  end

  describe "a visitor's key" do
    test "is one key on every page, in the render, on the socket and after a live navigation", %{
      conn: conn
    } do
      first = visit(conn)
      {:ok, view, _html} = live(first)

      assert socket_hash(view) == hash(first)
      assert first |> visit(@page <> "/next") |> hash() == hash(first)

      {:ok, next, _html} =
        view |> element("#next") |> render_click() |> follow_redirect(with_host(recycle(first)))

      assert socket_hash(next) == hash(first)
    end

    test "is another in another browser", %{conn: conn} do
      refute hash(visit(conn)) == hash(visit(with_host(build_conn())))
    end

    test "is handed to the plugin that reads the page's rows", %{conn: conn} do
      Installer.register!(KeySource, "runtime:page:source")
      page = visit(conn)

      assert html_response(page, 200) =~ hash(page)
    end

    # THE LIVEVIEW'S SIGNED SESSION IS IN THE MARKUP and reads as plain base64, so a key put there
    # by a `live_session` would be in every page; the cookie is the browser's own and `HttpOnly`.
    test "is nowhere in the page, its signed session, its other headers or the log", %{conn: conn} do
      {page, log} = with_log([level: :debug], fn -> visit(conn) end)
      html = html_response(page, 200)
      {:ok, view, _html} = live(page)

      others = for {name, value} <- page.resp_headers, name != "set-cookie", do: value
      signed = for [part] <- Regex.scan(~r/[A-Za-z0-9_\-]{40,}/, html), do: decoded(part)
      sent = Enum.join([html, render(view), log, inspect(:sys.get_state(view.pid))] ++ others)

      assert html =~ ~s(data-known="true")

      assert Enum.any?(signed, &String.contains?(&1, "live_session")),
             "no signed session was read"

      for secret <- secrets(page) do
        for written <- writings(secret), do: refute(String.contains?(sent, written))
        for part <- signed, do: assert(:binary.match(part, secret) == :nomatch)
      end
    end

    test "is in a cookie no script can read", %{conn: conn} do
      [cookie] = Plug.Conn.get_resp_header(visit(conn), "set-cookie")

      assert cookie =~ "HttpOnly"
    end
  end

  # What the session holds, and what a page is handed.
  defp secrets(conn),
    do: [Plug.Conn.get_session(conn, "visitor_key").value, VisitorKey.of(conn).value]

  defp writings(secret),
    do: [
      secret,
      Base.encode16(secret),
      Base.encode16(secret, case: :lower),
      Base.encode64(secret, padding: false),
      Base.url_encode64(secret, padding: false),
      inspect(secret)
    ]

  defp decoded(part) do
    case Base.url_decode64(part, padding: false) do
      {:ok, bytes} -> bytes
      :error -> ""
    end
  end

  describe "a guest who signs in" do
    test "has the guest's key claimed once, then a key of the account's own", %{
      conn: conn,
      site: site
    } do
      Installer.register!(Claims, VisitorKey.signed_in_event())
      user = create_user!()
      guest = visit(conn)

      account = sign_in(guest, user)

      assert_received {:claimed, %{site_id: site_id, user_id: user_id, visitor_key: key}}
      assert {site_id, user_id} == {site.id, user.id}
      assert VisitorKey.hash(key) == hash(guest)
      refute hash(account) == hash(guest)

      assert account |> visit() |> hash() == hash(account)
      refute_received {:claimed, _given}
    end

    test "has nothing left to claim when no plugin listened", %{conn: conn} do
      account = conn |> visit() |> sign_in(create_user!())
      Installer.register!(Claims, VisitorKey.signed_in_event())

      assert account |> visit() |> hash() == hash(account)
      refute_received {:claimed, _given}
    end

    test "has it claimed on the next request when a plugin failed, once and for all", %{
      conn: conn
    } do
      guest = visit(conn)
      user = create_user!()
      account = failed_claim(guest, user)
      refute hash(account) == hash(guest)

      Installer.register!(Claims, VisitorKey.signed_in_event())
      retried = visit(account)

      assert_received {:claimed, %{user_id: user_id, visitor_key: key}}
      assert {user_id, VisitorKey.hash(key)} == {user.id, hash(guest)}
      assert hash(retried) == hash(account)

      visit(retried)
      refute_received {:claimed, _given}
    end

    test "is served while the event's plugins cannot run, and claims later", %{conn: conn} do
      EventCannotRun.stub!(VisitorKey.signed_in_event())
      guest = visit(conn)
      account = sign_in(guest, create_user!())

      assert account.status == 200
      refute hash(account) == hash(guest)
      assert Plug.Conn.get_session(account, "visitor_key").unclaimed
    end

    # Whichever way a plugin fails, the page is served, the claim waits, and the log, the crash
    # report of a process of the plugin's own included, names neither the key nor the person.
    for way <- [:raise, :no_clause, :bad_argument, :exit, :throw, :timeout, :crashed_task] do
      test "is served, and nothing of theirs is logged, when a plugin fails by #{way}", %{
        conn: conn
      } do
        on_exit(fn -> :persistent_term.erase(LeakyClaims) end)
        LeakyClaims.fail_by(unquote(way))
        Installer.register!(LeakyClaims, VisitorKey.signed_in_event())
        guest = visit(conn)
        user = create_user!()

        {account, log} = with_log([level: :debug], fn -> sign_in(guest, user) end)

        assert account.status == 200
        assert Plug.Conn.get_session(account, "visitor_key").unclaimed
        assert log =~ "web:request:visitor_signed_in"
        refute log =~ to_string(user.email)

        for secret <- secrets(guest) ++ secrets(account),
            written <- writings(secret),
            do: refute(String.contains?(log, written))
      end
    end

    # Two tabs restored at once both bring the cookie the sign-in left. What moves things once is a
    # claim that takes them away from under the hash, as the moduledoc asks of a plugin.
    test "moves what was kept once when two requests claim at once", %{conn: conn} do
      Installer.register!(MovingClaims, VisitorKey.signed_in_event())
      guest = visit(conn)
      user = create_user!()

      MovingClaims.keep(hash(guest), "cart")

      answered =
        [guest, guest]
        |> Task.async_stream(&sign_in(&1, user), timeout: :infinity)
        |> Enum.map(fn {:ok, account} -> account end)

      assert Enum.map(answered, & &1.status) == [200, 200]
      assert MovingClaims.moved() == [{user.id, "cart"}]
    end
  end

  # Signs the guest in while the plugin that would claim what they had fails.
  defp failed_claim(guest, user) do
    Installer.register!(BrokenClaims, VisitorKey.signed_in_event())
    {account, _log} = with_log(fn -> sign_in(guest, user) end)
    Event.unregister(:name, BrokenClaims, false)
    account
  end

  defp revoke(conn) do
    token = Plug.Conn.get_session(conn, "user_token")
    :ok = AshAuthentication.TokenResource.revoke(Token, token)
    conn
  end

  describe "a claim that failed" do
    setup %{conn: conn} do
      guest = visit(conn)
      %{guest: guest, account: failed_claim(guest, create_user!())}
    end

    # EVERY WAY A SESSION ENDS: the action, a token dead on the server, and a token simply gone.
    for how <- [:sign_out, :revoked, :expired, :dropped] do
      test "is nobody else's once the session ended: #{how}", %{guest: guest, account: account} do
        next = account |> end_session(unquote(how)) |> open()

        assert next.assigns.current_user == nil
        refute hash(next) in [hash(guest), hash(account)]

        claims_only_its_own(next, guest)
      end
    end

    test "is not the next account's, signed in over the first", context do
      Installer.register!(Claims, VisitorKey.signed_in_event())
      other = sign_in(context.account, create_user!())

      refute hash(other) in [hash(context.guest), hash(context.account)]
      refute_received {:claimed, _given}
    end
  end

  # The second account claims what the guest before it had, and not what the first account's had.
  defp claims_only_its_own(next, first_guest) do
    Installer.register!(Claims, VisitorKey.signed_in_event())
    sign_in(next, create_user!())

    assert_received {:claimed, %{visitor_key: key}}
    assert VisitorKey.hash(key) == hash(next)
    refute VisitorKey.hash(key) == hash(first_guest)
    refute_received {:claimed, _given}
  end

  defp end_session(conn, :sign_out),
    do: conn |> recycle() |> with_host() |> delete("/auth/sign-out")

  defp end_session(conn, :revoked), do: revoke(conn)
  defp end_session(conn, :dropped), do: with_session(conn, &Map.delete(&1, "user_token"))

  # A token past its time, signed as the real one is.
  defp end_session(conn, :expired) do
    {:ok, claims} = conn |> Plug.Conn.get_session("user_token") |> AshAuthentication.Jwt.peek()
    late = Map.merge(claims, %{"exp" => 1, "iat" => 0, "nbf" => 0})
    {:ok, token, _claims} = Joken.encode_and_sign(late, Config.token_signer(User))
    with_session(conn, &Map.put(&1, "user_token", token))
  end

  # The next request of a browser, or its first when its session was just changed.
  defp open(%Plug.Conn{state: :unset} = conn), do: get(conn, @page)
  defp open(conn), do: visit(conn)

  # The same browser with its session changed. The cookie it had is dropped, or it would win.
  defp with_session(conn, change) do
    session = conn |> Plug.Conn.get_session() |> change.()
    build_conn() |> with_host() |> Plug.Test.init_test_session(session)
  end

  describe "a session that ended before a page was opened with it" do
    test "leaves its guest's key to nobody", %{conn: conn} do
      guest = visit(conn)
      user = create_user!()

      signed_in =
        guest
        |> recycle()
        |> with_host()
        |> Plug.Test.init_test_session(Plug.Conn.get_session(guest))
        |> AshAuthentication.Plug.Helpers.store_in_session(user)

      next = signed_in |> revoke() |> get(@page)

      assert next.assigns.current_user == nil
      refute hash(next) == hash(guest)
      assert next |> visit() |> hash() == hash(next)
    end
  end

  describe "the next person at the same browser" do
    setup %{conn: conn} do
      user = create_user!()
      guest = visit(conn)
      %{guest: guest, user: user, account: sign_in(guest, user)}
    end

    test "has a new key after a sign-out", %{guest: guest, account: account} do
      signed_out = account |> recycle() |> with_host() |> delete("/auth/sign-out")
      next = visit(signed_out)

      assert next.assigns.current_user == nil
      refute hash(next) in [hash(guest), hash(account)]
    end

    test "has a new key once the account's token is revoked", %{account: account} = context do
      next = account |> revoke() |> visit()

      assert next.assigns.current_user == nil
      refute hash(next) in [hash(context.guest), hash(account)]
    end

    test "has their own key when they sign in, and claims nothing of the last", context do
      Installer.register!(Claims, VisitorKey.signed_in_event())
      other = sign_in(context.account, create_user!())

      refute hash(other) == hash(context.account)
      refute_received {:claimed, _given}
    end
  end
end
