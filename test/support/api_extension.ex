# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.TestApiExtension.Routes do
  @moduledoc """
  The routes of a stand-in extension with an API, listed in `config/test.exs` beside the core's own:
  `/_api_ext/ping` answers JSON, and `/_api_ext/ping.txt` names `accepts: :any` and answers any
  `Accept`, and `/_api_ext/session` answers what the session holds under `"probe"` for a `GET` and a
  `POST`. They belong to `:mishka_cms_core`, so its `mishka_cms_core.active` switch turns them off.
  `/admin/dashboard/_probe/inline` is a record page whose tab holds an inline form.
  """
  @behaviour MishkaCmsCore.ExtensionRouter

  @impl true
  def routes(:api) do
    [
      {:get, "/_api_ext/ping", MishkaCmsCore.TestApiExtension.PingController, :show},
      {:get, "/_api_ext/ping.txt", MishkaCmsCore.TestApiExtension.PingController, :show,
       private: %{accepts: :any}},
      {:get, "/_api_ext/session", MishkaCmsCore.TestApiExtension.PingController, :session},
      {:post, "/_api_ext/session", MishkaCmsCore.TestApiExtension.PingController, :session}
    ]
  end

  def routes(:admin),
    do: [{:live, "/_probe/inline", MishkaCmsCore.TestApiExtension.InlineLive, :show}]

  def routes(_type), do: []
end

defmodule MishkaCmsCore.TestApiExtension.InlineLive do
  @moduledoc """
  A record page with two tabs whose Settings tab holds an inline form (`settings-…`), guarded by
  `MishkaCmsCoreWeb.Live.Admin.Windows`' `inline:`.
  """
  use Phoenix.LiveView

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, RecordPage, Windows}

  @path "/admin/dashboard/_probe/inline"

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(heard: 0, tab: "overview")
      |> Windows.attach(inline: ["settings-"])

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, assign(socket, :tab, params["tab"] || "overview")}

  @impl true
  def handle_info({:form_dirty, _id, _dirty?}, socket),
    do: {:noreply, update(socket, :heard, &(&1 + 1))}

  @impl true
  def render(assigns) do
    tabs =
      for key <- ["overview", "settings"],
          do: %{key: key, label: key, patch: RecordPage.tab_path(@path, %{}, key)}

    assigns = assign(assigns, :tabs, tabs)

    ~H"""
    <div>
      <p id="state">heard={@heard} dirty={Windows.inline_dirty?(assigns)} tab={@tab}</p>
      <RecordPage.tabs tabs={@tabs} tab={@tab} guard={Windows.inline_dirty?(assigns)} />
      <Ask.window question={@question} />
    </div>
    """
  end
end

defmodule MishkaCmsCore.TestApiExtension.PingController do
  @moduledoc "Answers the stand-in extension's API routes with the site the request resolved, or its session."
  use Phoenix.Controller, formats: []

  def show(conn, _params),
    do: json(conn, %{site: conn.assigns.current_site.id, format: get_format(conn)})

  def session(conn, _params), do: json(conn, %{probe: Plug.Conn.get_session(conn, "probe")})
end
