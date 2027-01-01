# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SafeFetchTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.SafeFetch` reaches only public https servers. Every address class a
  request must never reach is refused before any request is made, a name resolving to one of them
  is refused as the address itself is, the connection goes to the address that was checked, each
  redirect is checked again, and a download stops at its size, its type and a timeout, leaving no
  connection pool behind. The server is a local plug through Req's `plug:`, or a TLS server on
  `127.0.0.1` with a test certificate where a real connection is needed, and names resolve through
  a test resolver: nothing here leaves the machine.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.SafeFetch

  @public {93, 184, 216, 34}
  @public_v6 {0x2606, 0x2800, 0x220, 1, 0, 0, 0, 0x1}

  @names %{
    "files.example" => [@public],
    "xn--bcher-kva.example" => [@public],
    "other.example" => [@public],
    "v6.example" => [@public_v6],
    "inside.example" => [{10, 0, 0, 7}],
    "mixed.example" => [@public, {127, 0, 0, 1}],
    "metadata.example" => [{169, 254, 169, 254}]
  }

  setup do
    test_pid = self()
    handler = "safe-fetch-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:mishka_cms, :safe_fetch, :refused],
      fn _event, _measurements, metadata, _config -> send(test_pid, {:refused, metadata}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    name = :"safe_fetch_#{System.unique_integer([:positive])}"
    %{stub: name}
  end

  defp resolve(host) do
    case Map.fetch(@names, host) do
      {:ok, addresses} -> {:ok, addresses}
      :error -> {:error, :nxdomain}
    end
  end

  defp options(stub, extra \\ []),
    do: [resolver: &resolve/1, req_options: [plug: {Req.Test, stub}]] ++ extra

  defp serve(stub, fun) do
    test_pid = self()

    Req.Test.stub(stub, fn conn ->
      send(test_pid, {:requested, conn.host, conn.request_path})
      fun.(conn)
    end)
  end

  defp file(conn, type, body) do
    conn
    |> Plug.Conn.put_resp_content_type(type, nil)
    |> Plug.Conn.send_resp(200, body)
  end

  describe "check/2 refuses" do
    test "an address that is not https, carries a password or names no host" do
      for url <- ["http://files.example/a.png", "ftp://files.example/a", "files.example/a.png"] do
        assert {:error, "Only an https:// address is accepted."} =
                 SafeFetch.check(url, resolver: &resolve/1)
      end

      assert {:error, _sentence} =
               SafeFetch.check("https://me:pw@files.example/a", resolver: &resolve/1)

      assert_receive {:refused, %{reason: :credentials}}

      assert {:error, _sentence} = SafeFetch.check("https:///a.png", resolver: &resolve/1)
      assert_receive {:refused, %{reason: :host}}

      assert {:error, _sentence} = SafeFetch.check(nil)
    end

    test "every IPv4 address that is not public" do
      for host <- ~w(127.0.0.1 127.8.9.10 10.1.2.3 172.16.0.1 172.31.255.254 192.168.1.1
                     169.254.169.254 169.254.0.1 100.64.0.1 0.0.0.0 192.0.0.8 192.0.2.1
                     198.18.0.1 198.51.100.1 203.0.113.1 224.0.0.1 239.255.255.250 240.0.0.1
                     255.255.255.255) do
        assert {:error, "The address points inside a private network."} =
                 SafeFetch.check("https://#{host}/a.png"),
               "#{host} was allowed"
      end
    end

    test "a loopback address written as one number, in hex or in short form" do
      for host <- ~w(2130706433 0x7f000001 127.1) do
        assert {:error, "The address points inside a private network."} =
                 SafeFetch.check("https://#{host}/a.png"),
               "#{host} was allowed"
      end
    end

    test "every IPv6 address that is not public" do
      for host <- ~w(::1 :: fe80::1 fc00::1 fd00:ec2::254 fdff:ffff::1 ::ffff:127.0.0.1
                     ::ffff:10.0.0.1 ::ffff:169.254.169.254 64:ff9b::a00:1 2001:db8::1
                     2002:7f00:1::1 2001::1 fec0::1 ff02::1 100::1) do
        assert {:error, "The address points inside a private network."} =
                 SafeFetch.check("https://[#{host}]/a.png"),
               "#{host} was allowed"
      end
    end

    test "every IPv6 form that carries an inner IPv4 address, up to the end of its range" do
      for host <- ~w(::ffff:0:127.0.0.1 ::ffff:0:10.0.0.1 ::ffff:0:169.254.169.254
                     ::ffff:0:255.255.255.255 ::10.0.0.1 64:ff9b::10.0.0.1 64:ff9b:1::10.0.0.1
                     64:ff9b:1:a00:1:: 2002:a00:1:: 2001:0:a00:1::1) do
        assert {:error, "The address points inside a private network."} =
                 SafeFetch.check("https://[#{host}]/a.png"),
               "#{host} was allowed"
      end
    end

    test "a cloud's host address and the newest reserved IPv6 ranges, and nothing beside them" do
      for host <- ~w(168.63.129.16 [3fff::1] [3fff:fff:ffff::1] [5f00::1] [100:0:0:1::1]) do
        assert {:error, "The address points inside a private network."} =
                 SafeFetch.check("https://#{host}/a.png"),
               "#{host} was allowed"
      end

      for host <- ~w(168.63.129.15 168.63.129.17 [3ffe:ffff::1] [3fff:1000::1]) do
        assert {:ok, _target} = SafeFetch.check("https://#{host}/a.png"), "#{host} was refused"
      end
    end

    test "but not the public addresses beside those ranges" do
      for host <- ~w(::fffe:0:0:1 ::1:ffff:0:0:1 64:ff9c::1 2003::1 2606:4700::1111) do
        assert {:ok, _target} = SafeFetch.check("https://[#{host}]/a.png"), "#{host} was refused"
      end
    end

    test "a name resolving to a private address, to a mix of public and private, or to none" do
      for host <- ~w(inside.example mixed.example metadata.example) do
        assert {:error, "The address points inside a private network."} =
                 SafeFetch.check("https://#{host}/a.png", resolver: &resolve/1)

        assert_receive {:refused, %{reason: :address, host: ^host}}
      end

      assert {:error, "The address's host could not be found."} =
               SafeFetch.check("https://nowhere.example/a.png", resolver: &resolve/1)
    end
  end

  describe "check/2 allows" do
    test "a public address, and says to connect to it while naming the host for TLS" do
      assert {:ok, target} =
               SafeFetch.check("https://files.example/a.png?x=1", resolver: &resolve/1)

      assert %{url: "https://93.184.216.34/a.png?x=1", host: "files.example", address: @public} =
               target

      assert target.connect_options[:hostname] == "files.example"

      assert {:ok, %{url: "https://[2606:2800:220:1::1]/a.png", connect_options: options}} =
               SafeFetch.check("https://v6.example/a.png", resolver: &resolve/1)

      assert options[:transport_opts] == [inet6: true]
      assert SafeFetch.public?(@public)
      refute SafeFetch.public?("93.184.216.34")
      refute SafeFetch.public?({93, 184, 216, 340})
      refute SafeFetch.public?({93, 184, 216})
    end
  end

  describe "an international host" do
    test "is resolved and named for TLS in its ACE form, and its checks are unchanged" do
      assert {:ok, target} = SafeFetch.check("https://bücher.example/x.png", resolver: &resolve/1)

      assert %{
               url: "https://93.184.216.34/x.png",
               host: "xn--bcher-kva.example",
               address: @public
             } =
               target

      assert target.connect_options[:hostname] == "xn--bcher-kva.example"

      for url <- ["https://127。0。0。1/x", "https://[::1]/"] do
        assert {:error, "The address points inside a private network."} =
                 SafeFetch.check(url, resolver: &resolve/1),
               url
      end
    end

    test "that is not a valid name is refused as a host, not as a scheme" do
      assert {:error, sentence} =
               SafeFetch.check("https://a_b.bücher.example/", resolver: &resolve/1)

      refute sentence == "Only an https:// address is accepted."
      assert_receive {:refused, %{reason: :host}}
    end

    test "is followed through a redirect", %{stub: stub} do
      serve(stub, fn conn ->
        case conn.request_path do
          "/moved" -> redirect(conn, "https://bücher.example/a.png")
          "/a.png" -> file(conn, "image/png", "png bytes")
        end
      end)

      assert {:ok, path} = SafeFetch.download("https://files.example/moved", options(stub))
      assert File.read!(path) == "png bytes"
    end
  end

  describe "download/2" do
    test "writes a public server's file to a temporary file, connecting to the checked address",
         %{stub: stub} do
      serve(stub, &file(&1, "image/png", "png bytes"))

      assert {:ok, path} =
               SafeFetch.download(
                 "https://files.example/a.png",
                 options(stub, content_types: ["image/*"])
               )

      assert File.read!(path) == "png bytes"
      assert_receive {:requested, "93.184.216.34", "/a.png"}
    end

    test "a refused address makes no request at all", %{stub: stub} do
      serve(stub, &file(&1, "image/png", "png bytes"))

      assert {:error, _sentence} =
               SafeFetch.download("https://inside.example/a.png", options(stub))

      assert {:error, _sentence} = SafeFetch.download("https://[::1]/a.png", options(stub))
      refute_received {:requested, _host, _path}
    end

    test "follows a redirect to a public address and refuses one into a private network",
         %{stub: stub} do
      serve(stub, fn conn ->
        case conn.request_path do
          "/moved" -> redirect(conn, "https://files.example/a.png")
          "/inside" -> redirect(conn, "https://metadata.example/latest/meta-data")
          "/loop" -> redirect(conn, "/loop")
          "/a.png" -> file(conn, "image/png", "png bytes")
        end
      end)

      assert {:ok, path} = SafeFetch.download("https://files.example/moved", options(stub))
      assert File.read!(path) == "png bytes"

      assert {:error, "The address points inside a private network."} =
               SafeFetch.download("https://files.example/inside", options(stub))

      assert_receive {:refused, %{reason: :address, host: "metadata.example"}}
      refute_received {:requested, "169.254.169.254", _path}

      assert {:error, "The address sends the request on too many times."} =
               SafeFetch.download("https://files.example/loop", options(stub))

      assert {:error, _sentence} =
               SafeFetch.download("https://files.example/moved", options(stub, max_redirects: 0))
    end

    test "stops at the size cap while streaming, and at a declared length over it", %{stub: stub} do
      serve(stub, fn conn ->
        conn =
          conn |> Plug.Conn.put_resp_content_type("image/png", nil) |> Plug.Conn.send_chunked(200)

        {:ok, conn} = Plug.Conn.chunk(conn, String.duplicate("a", 60))
        {:ok, conn} = Plug.Conn.chunk(conn, String.duplicate("a", 60))
        conn
      end)

      assert {:error, sentence} =
               SafeFetch.download("https://files.example/a.png", options(stub, max_bytes: 100))

      assert sentence =~ "100"

      assert_receive {:refused, %{reason: :too_large}}

      serve(stub, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("content-length", "5000")
        |> file("image/png", "small")
      end)

      assert {:error, _sentence} =
               SafeFetch.download("https://files.example/a.png", options(stub, max_bytes: 100))
    end

    test "refuses a type that is not accepted, an empty answer included", %{stub: stub} do
      serve(stub, &file(&1, "text/html", "<html></html>"))

      assert {:error, "The address answered a kind of file that is not accepted here."} =
               SafeFetch.download(
                 "https://files.example/a.png",
                 options(stub, content_types: ["image/png"])
               )

      serve(stub, &file(&1, "text/html", ""))

      assert {:error, _sentence} =
               SafeFetch.download(
                 "https://files.example/a.png",
                 options(stub, content_types: ["image/png"])
               )

      assert_receive {:refused, %{reason: :content_type}}
    end

    test "refuses an answer that is not the file, a timeout and an unreachable server",
         %{stub: stub} do
      serve(stub, &Plug.Conn.send_resp(&1, 404, "gone"))

      assert {:error, sentence} =
               SafeFetch.download("https://files.example/a.png", options(stub))

      assert sentence =~ "404"
      assert_receive {:refused, %{reason: :status}}

      serve(stub, &Req.Test.transport_error(&1, :timeout))

      assert {:error, "The address took too long to answer."} =
               SafeFetch.download("https://files.example/a.png", options(stub))

      serve(stub, &Req.Test.transport_error(&1, :econnrefused))

      assert {:error, "The address could not be reached."} =
               SafeFetch.download("https://files.example/a.png", options(stub))
    end
  end

  describe "a real connection" do
    setup do
      san = {:Extension, {2, 5, 29, 17}, false, [{:dNSName, ~c"files.example"}]}
      key = [key: {:namedCurve, :secp256r1}, digest: :sha256]

      %{server_config: server, client_config: client} =
        :public_key.pkix_test_data(%{
          server_chain: %{root: key, intermediates: [], peer: [{:extensions, [san]} | key]},
          client_chain: %{root: key, intermediates: [], peer: key}
        })

      {:ok, listen} =
        :ssl.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}] ++ server)

      {:ok, {_ip, port}} = :ssl.sockname(listen)
      test_pid = self()
      start_supervised!({Task, fn -> serve_tls(listen, test_pid) end})

      handler = "safe-fetch-pool-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler,
        [:finch, :queue, :start],
        fn _event, _measurements, %{request: request, pool: pool}, _config ->
          request.port == port and send(test_pid, {:pool, pool})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      req_options = [
        url: "https://127.0.0.1:#{port}/a.png",
        connect_options: [hostname: "other.example", transport_opts: [cacerts: client[:cacerts]]]
      ]

      %{req_options: req_options}
    end

    test "names the checked host for TLS, and each download's pool is gone when it returns",
         %{req_options: req_options} do
      pools =
        for _download <- 1..5 do
          assert {:ok, path} =
                   SafeFetch.download("https://files.example/a.png",
                     resolver: &resolve/1,
                     req_options: req_options
                   )

          assert File.read!(path) == "png bytes"
          assert_receive {:served, ~c"files.example"}
          assert_receive {:pool, pool}
          gone(pool)
          pool
        end

      assert pools |> MapSet.new() |> MapSet.size() == 5
    end

    test "a certificate that does not name the host is refused, and its pool is gone too",
         %{req_options: req_options} do
      assert {:error, "The address could not be reached."} =
               SafeFetch.download("https://other.example/a.png",
                 resolver: &resolve/1,
                 req_options: req_options
               )

      assert_receive {:pool, pool}
      gone(pool)
      refute_received {:served, _sni}
    end
  end

  defp gone(pool) do
    ref = Process.monitor(pool)
    assert_receive {:DOWN, ^ref, :process, ^pool, _reason}
  end

  defp serve_tls(listen, test_pid) do
    {:ok, socket} = :ssl.transport_accept(listen)

    with {:ok, socket} <- :ssl.handshake(socket),
         {:ok, [sni_hostname: sni]} <- :ssl.connection_information(socket, [:sni_hostname]),
         {:ok, _request} <- :ssl.recv(socket, 0) do
      send(test_pid, {:served, sni})

      :ssl.send(
        socket,
        "HTTP/1.1 200 OK\r\ncontent-type: image/png\r\ncontent-length: 9\r\n\r\npng bytes"
      )

      :ssl.close(socket)
    end

    serve_tls(listen, test_pid)
  end

  defp redirect(conn, location) do
    conn
    |> Plug.Conn.put_resp_header("location", location)
    |> Plug.Conn.send_resp(302, "")
  end
end
