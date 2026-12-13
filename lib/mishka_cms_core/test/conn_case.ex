# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.ConnCase do
  @moduledoc """
  Test case for the extension's JSON API, standing in for the CMS's `MishkaCmsWeb.ConnCase`.

  Same contract as the CMS's — a sandboxed connection per test and a `conn` to drive it with — but
  pointed at the endpoint `config :mishka_cms_core, endpoint: …` names: `MishkaCmsCore.TestEndpoint`
  in this library's own suite, an extension's test endpoint in its suite. So the suite runs without
  the CMS around it. See `MishkaCmsCore.Repo` for how the database is reached.

  `make_api_request/3` is here rather than in the factory: it builds requests, it does not build data.
  """

  use ExUnit.CaseTemplate

  # The configured endpoint, read when this module compiles, as every resource reads it. It is
  # called through `apply/3`, as the other modules call the host's endpoint: in a dev or prod build
  # of this library it names a test module that build does not compile.
  @endpoint Application.compile_env!(:mishka_cms_core, :endpoint)

  using do
    quote do
      @endpoint unquote(@endpoint)

      import Plug.Conn
      import Phoenix.ConnTest
      import MishkaCmsCore.ConnCase
      import MishkaCmsCore.Test.Text
    end
  end

  setup tags do
    MishkaCmsCore.DataCase.setup_sandbox(tags)

    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc """
  Calls the JSON:API the way a client does, and returns the `Plug.Conn` it answered with.

  The conn is built by hand rather than through `Phoenix.ConnTest.post/3` because JSON:API puts
  structure in the query string — `page[limit]=2`, `included_page[posts][limit]=1` — which Plug
  leaves as flat bracketed keys. `parse_json_api_params/1` folds those back into the nested maps the
  router expects.

  `host` matters: the tenant plug resolves which site a request belongs to from it, so a test that
  changes hosts is testing a different tenant.

  Every request goes through the test router's `:api` pipeline, whose
  `MishkaCmsCore.Runtime.Plugs.AdminSurfacePlug` puts it on the admin API's surface as the CMS's
  does: a policy asking for an area asks for `admin:api:<area>`.

  ## Options
    * `:method`  — defaults to `"POST"`
    * `:host`    — defaults to `"localhost"`
    * `:headers` — extra request headers, e.g. the bearer token from signing in
  """
  @spec make_api_request(String.t(), term(), keyword()) :: Plug.Conn.t()
  def make_api_request(path, data, opts \\ []) do
    headers = Keyword.get(opts, :headers, [])
    host = Keyword.get(opts, :host, "localhost")
    method = Keyword.get(opts, :method, "POST")

    {base_path, query_string} =
      case String.split(path, "?", parts: 2) do
        [p, q] -> {p, q}
        [p] -> {p, ""}
      end

    query_params =
      case query_string do
        "" -> %{}
        q -> q |> URI.decode_query() |> parse_json_api_params()
      end

    %Plug.Conn{} = conn = Phoenix.ConnTest.build_conn()

    %{
      conn
      | host: host,
        method: String.upcase("#{method}"),
        request_path: path,
        path_info: base_path |> String.trim_leading("/") |> String.split("/"),
        query_string: query_string,
        query_params: query_params,
        params: query_params
    }
    |> put_default_headers()
    |> put_custom_headers(headers)
    |> Map.put(:body_params, %{"data" => data})
    |> Map.update!(:params, fn existing ->
      Map.merge(parse_json_api_params(existing), %{"data" => data})
    end)
    |> then(&apply(@endpoint, :call, [&1, []]))
  end

  defp put_default_headers(conn) do
    conn
    |> Plug.Conn.put_req_header("content-type", "application/vnd.api+json")
    |> Plug.Conn.put_req_header("accept", "application/vnd.api+json")
  end

  defp put_custom_headers(conn, headers) do
    Enum.reduce(headers, conn, fn {key, value}, acc ->
      Plug.Conn.put_req_header(acc, key, value)
    end)
  end

  # `page[limit]=2` and `included_page[posts][limit]=1` arrive as flat keys; the router wants
  # `%{"page" => %{"limit" => "2"}}`. Two levels is as deep as the API's own routes go.
  defp parse_json_api_params(params) when is_map(params),
    do: Enum.reduce(params, %{}, fn {key, value}, acc -> put_param(acc, key, value) end)

  defp parse_json_api_params(_params), do: %{}

  defp put_param(acc, key, value) do
    cond do
      match = Regex.run(~r/^(\w+)\[(\w+)\]\[(\w+)\]$/, key) ->
        [_, parent, child1, child2] = match

        Map.update(
          acc,
          parent,
          %{child1 => %{child2 => value}},
          &Map.update(&1, child1, %{child2 => value}, fn child ->
            Map.put(child, child2, value)
          end)
        )

      match = Regex.run(~r/^(\w+)\[(\w+)\]$/, key) ->
        [_, parent, child] = match

        Map.update(acc, parent, %{child => value}, &Map.put(&1, child, value))

      true ->
        Map.put(acc, key, value)
    end
  end
end
