# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.DownloadControllerTest do
  @moduledoc """
  An extension's file route (`MishkaCmsCoreWeb.DownloadController.route/4`) reads the record under
  its resource's own policy as the signed-in user and hands its file back as an attachment; a
  record that is someone else's, missing, not a uuid or with no file yet is the 404 every missing
  page is, and a file served is told on telemetry.
  """
  use MishkaCmsCore.ConnCase, async: true
  import MishkaCmsCore.Test.Admin, only: [create_admin: 1]

  require Ash.Query

  alias MishkaCmsCore.ErrorsExceptions.NotFoundError
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCoreWeb.DownloadController

  defmodule Files do
    @moduledoc false
    def file(%{title: "no file"}), do: :error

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

  defp download(conn, user, id) do
    {:get, _path, DownloadController, :show, opts} =
      DownloadController.route("/notes/:id", Notification, {Files, :file})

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
end
