# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.CacheControl do
  @moduledoc """
  How long a browser, or any cache, may keep a site's uploaded file before it asks again with the
  file's ETag: the `media.cache_seconds` setting on Settings → Media (Storage), 300 seconds by
  default. A master sets it for every site in the Global view; a site's admin, or a master with
  the site picked, sets the site's own, which falls back to the Global one. It is read from the
  settings cache, with no query.

  A file can be replaced or archived at the same address, so the change shows everywhere within
  this time. `0` means a cache keeps a copy but asks again each time (`public, no-cache`); the
  most is one year.

  The answer of an open site is `header/1`. A closed site's file is never public:
  `MishkaCmsCore.Runtime.Media.Delivery` sends a stored object `private, no-cache`, and the
  host's uploads gate sends a file on disk `private, no-store`.

  ## The plug

  `Plug.Static` fixes its cache header when the endpoint compiles, so the host puts this plug in
  front of its uploads `Plug.Static`. For a `GET` or `HEAD` under `/uploads/<site_id>/` of an
  open site, it sets the site's header on the `200`, `206` or `304` that is sent; the ETag and its
  `304` stay `Plug.Static`'s. A share card or a site icon (`share/`, `icons/`) is named by what it
  shows and keeps its year-long immutable header (`MishkaCmsCore.Runtime.ShareCard.static_headers/1`).

      plug MishkaCmsCore.Runtime.Media.CacheControl
      plug Plug.Static, at: "/", only: ~w(uploads), cache_control_for_vsn_requests: nil, ...
  """
  @behaviour Plug

  use Gettext, backend: MishkaCmsCore.Gettext

  import Plug.Conn

  alias MishkaCmsCore.Runtime.SiteAvailability
  alias MishkaCmsCore.Settings

  @key "media.cache_seconds"
  @default 300
  @most 31_536_000
  @kept ["share", "icons"]

  @doc "The setting's key."
  @spec setting_key() :: String.t()
  def setting_key, do: @key

  @doc "The setting, on the Media tab's Storage group: a Global value a site may override."
  @spec definition() :: Settings.definition()
  def definition do
    Settings.define(@key, :integer,
      default: @default,
      min: 0,
      max: @most,
      category: "media",
      group: gettext_noop("Storage"),
      scope: :both,
      label: gettext_noop("How long browsers may keep a file (seconds)"),
      description:
        gettext_noop(
          "A replaced or archived file shows everywhere within this time. 300 is five minutes, 3600 an hour; 0 makes browsers check every time. At most one year (31536000)."
        )
    )
  end

  @doc "The seconds `site_id`'s files may be kept: the site's own, else the Global one, else 300."
  @spec seconds(String.t() | nil) :: non_neg_integer()
  def seconds(site_id) do
    case Settings.get(@key, @default, site_id) do
      seconds when is_integer(seconds) and seconds >= 0 -> min(seconds, @most)
      _not_a_number -> @default
    end
  end

  @doc "The `cache-control` of an open site's file."
  @spec header(String.t() | nil) :: String.t()
  def header(site_id) do
    case seconds(site_id) do
      0 -> "public, no-cache"
      seconds -> "public, max-age=#{seconds}"
    end
  end

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%{method: method, path_info: ["uploads", site, folder | [_ | _]]} = conn, _opts)
      when method in ["GET", "HEAD"] do
    with false <- URI.decode(folder) in @kept,
         {:ok, site_id} <- site |> URI.decode() |> Ecto.UUID.cast(),
         :open <- SiteAvailability.state(site_id) do
      value = header(site_id)
      register_before_send(conn, &put_kept(&1, value))
    else
      _kept_unknown_or_closed -> conn
    end
  end

  def call(conn, _opts), do: conn

  defp put_kept(%{status: status} = conn, value) when status in [200, 206, 304],
    do: put_resp_header(conn, "cache-control", value)

  defp put_kept(conn, _value), do: conn
end
