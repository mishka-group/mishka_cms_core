# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.DownloadController do
  @moduledoc """
  Hands an admin a file that one record of an extension's resource holds (an export, a report),
  read under that resource's own policy as the signed-in user. An extension lists the route in its
  `routes(:admin)` with `route/4` and writes no controller of its own:

      def routes(:admin) do
        [
          MishkaCmsCoreWeb.DownloadController.route(
            "/my_extension/exports/:id",
            MyExtension.Export,
            {MyExtension.Export, :file}
          )
        ]
      end

  On a request the record is read with `Ash.get/3` as `conn.assigns.current_user` (tenant: the
  user's site, `nil` for a master), so the resource's read policy alone decides who may have it.
  The file function is given the record and answers
  `{:ok, %{body: binary, filename: String.t(), content_type: String.t()}}`, or anything else when
  the record has no file to give (not made yet, failed, swept).

  The answer is `Phoenix.Controller.send_download/3`: `content-disposition: attachment` with the
  file's name, so a link to it (`<a download>`, a hidden frame) saves the file and the page that
  asked stays where it is. A record that is not the user's, missing, an id that is not a uuid, no
  file, or no one signed in is the 404 every missing page is
  (`MishkaCmsCore.ErrorsExceptions.NotFoundError`).

  ## Telemetry

    * `[:mishka_cms, :download, :served]` for each file sent, with `%{bytes: n}` and
      `%{resource: module, user_id: id}`.
  """

  use Phoenix.Controller, formats: [:html]

  alias MishkaCmsCore.ErrorsExceptions.NotFoundError

  @served [:mishka_cms, :download, :served]

  @doc """
  The route of a file held by a record of `resource`: a `GET` on `path` (with an `:id` capture)
  answered by this controller for any format, with `file` (`{module, function}`) giving the file of
  the record it read.
  """
  @spec route(String.t(), module(), {module(), atom()}) :: MishkaCmsCore.ExtensionRouter.route()
  def route(path, resource, {module, function} = file) when is_atom(module) and is_atom(function),
    do:
      {:get, path, __MODULE__, :show,
       private: %{accepts: :any, mishka_download: %{resource: resource, file: file}}}

  @doc false
  def show(conn, %{"id" => id}) do
    %{resource: resource, file: {module, function}} = conn.private.mishka_download

    with %{id: user_id} = user <- conn.assigns[:current_user],
         {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, record} <- Ash.get(resource, id, actor: user, tenant: user.site_id),
         {:ok, %{body: body, filename: filename, content_type: type}} when is_binary(body) <-
           apply(module, function, [record]) do
      :telemetry.execute(@served, %{bytes: byte_size(body)}, %{
        resource: resource,
        user_id: user_id
      })

      send_download(conn, {:binary, body}, filename: filename, content_type: type)
    else
      _not_here -> raise NotFoundError, message: "File not found"
    end
  end
end
