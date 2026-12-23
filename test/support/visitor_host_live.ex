# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.VisitorHostLive do
  @moduledoc """
  A public page as the CMS's runtime LiveView is one, for what a visitor's key does between
  requests: mounted behind the whole browser pipeline with `:live_user_lazy`, it reads its rows
  through `MishkaCmsCore.Runtime.PageSource` and draws all it was handed of the key, the ways a
  template might by mistake.
  """
  use Phoenix.LiveView

  alias MishkaCmsCore.Runtime.PageSource

  @impl true
  def mount(_params, session, socket), do: {:ok, assign(socket, runtime_page(session))}

  @impl true
  def handle_params(_params, _url, socket), do: {:noreply, PageSource.assign_source(socket)}

  # What the CMS's runtime LiveView assigns of a page, which `PageSource.assign_source/1` reads.
  defp runtime_page(session) do
    %{
      page: %{title: "Visitor", path: "/_visitor", section: "visitor", language: "en"},
      private: %{site_id: session["current_site"].id},
      extra: %{},
      query_params: %{}
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <main id="visitor" data-known={to_string(@visitor_key != nil)} data-key={inspect(@visitor_key)}>
      {inspect(@page_source)}
      <.link id="next" navigate="/_visitor/next">Next</.link>
    </main>
    """
  end
end
