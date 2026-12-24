# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.DownloadControllerTest do
  @moduledoc """
  An extension's file route (`MishkaCmsCoreWeb.DownloadController.route/4`) reads the record under
  its resource's own policy as the signed-in user and hands its file back as an attachment; a
  record that is someone else's, missing, not a uuid or with no file yet is the 404 every missing
  page is, and a file served is told on telemetry. A master has a file of any site, one of a resource
  whose records always belong to a site included.
  """
  use MishkaCmsCore.ConnCase, async: true
  import MishkaCmsCore.Test.Admin, only: [create_admin: 1]
  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaCmsCore.ErrorsExceptions.NotFoundError
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Runtime.Redirect
  alias MishkaCmsCoreWeb.DownloadController

  defmodule Files do
    @moduledoc false
    def file(%{title: "no file"}), do: :error

    def file(%{from_path: from} = redirect) do
      %{site: %{name: site}} = Ash.load!(redirect, :site, authorize?: false)
      {:ok, %{body: "#{site},#{from}\n", filename: "redirect.csv", content_type: "text/csv"}}
    end

    def file(record),
      do:
        {:ok, %{body: "title,#{record.title}\n", filename: "note.csv", content_type: "text/csv"}}
  end

  setup do
    owner = create_admin("owner-#{System.unique_integer([:positive])}@example.com")
    other = create_admin("other-#{System.unique_integer([:positive])}@example.com")
    %{owner: owner, other: other}
  end

  defp note(user, title) do
    Notify.deliver({:user, user.id}, %{type: "test:x", title: title})

    Notification
    |> Ash.Query.filter(user_id == ^user.id and title == ^title)
    |> Ash.read_one!(authorize?: false, tenant: user.site_id)
  end

  defp download(conn, user, id, resource \\ Notification) do
    {:get, _path, DownloadController, :show, opts} =
      DownloadController.route("/files/:id", resource, {Files, :file})

    conn
    |> Plug.Conn.put_private(:mishka_download, opts[:private].mishka_download)
    |> Plug.Conn.assign(:current_user, user)
    |> DownloadController.show(%{"id" => id})
  end

  test "the route is a GET that answers any format, naming its resource and file" do
    assert {:get, "/notes/:id", DownloadController, :show, private: private} =
             DownloadController.route("/notes/:id", Notification, {Files, :file})

    assert private.accepts == :any
    assert private.mishka_download == %{resource: Notification, file: {Files, :file}}
  end

  test "the owner gets the file as an attachment, and it is told on telemetry", %{
    conn: conn,
    owner: owner
  } do
    record = note(owner, "Mine")
    ref = :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :download, :served]])

    conn = download(conn, owner, record.id)

    assert conn.status == 200
    assert conn.resp_body == "title,Mine\n"
    assert [disposition] = Plug.Conn.get_resp_header(conn, "content-disposition")
    assert disposition =~ "attachment"
    assert disposition =~ "note.csv"
    assert ["text/csv" <> _charset] = Plug.Conn.get_resp_header(conn, "content-type")

    assert_received {[:mishka_cms, :download, :served], ^ref, %{bytes: 11},
                     %{resource: Notification}}
  end

  test "someone else's record, a missing one, a bad id and one with no file are not here", %{
    conn: conn,
    owner: owner,
    other: other
  } do
    mine = note(owner, "Mine")
    empty = note(owner, "no file")

    assert_raise NotFoundError, fn -> download(conn, other, mine.id) end
    assert_raise NotFoundError, fn -> download(conn, owner, Ecto.UUID.generate()) end
    assert_raise NotFoundError, fn -> download(conn, owner, "not-a-uuid") end
    assert_raise NotFoundError, fn -> download(conn, owner, empty.id) end
    assert_raise NotFoundError, fn -> download(conn, nil, mine.id) end
  end

  describe "a file of a resource whose records always belong to a site" do
    setup do
      site = create_site!()
      %{site: site, redirect: create_redirect!(site_id: site.id)}
    end

    test "a master and the site's own admin have it, read in the site it belongs to", %{
      conn: conn,
      site: site,
      redirect: redirect
    } do
      file = "#{site.name},#{redirect.from_path}\n"
      master = create_user_with_permissions!(["admin:dashboard:*"])
      admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)

      assert %{status: 200, resp_body: ^file} = download(conn, master, redirect.id, Redirect)
      assert %{status: 200, resp_body: ^file} = download(conn, admin, redirect.id, Redirect)
    end

    test "it is not here for another site's admin, a stranger, or a master who may not read it",
         %{conn: conn, site: site, redirect: redirect} do
      other = create_user_with_permissions!(["admin:dashboard:*"], site_id: create_site!().id)
      master = create_user!()

      for person <- [other, create_user!(site_id: site.id), master, nil] do
        assert_raise NotFoundError, fn -> download(conn, person, redirect.id, Redirect) end
      end
    end

    test "a master asking for a missing one gets the missing page", %{conn: conn} do
      master = create_user_with_permissions!(["admin:dashboard:*"])

      assert_raise NotFoundError, fn ->
        download(conn, master, Ecto.UUID.generate(), Redirect)
      end
    end
  end
end
