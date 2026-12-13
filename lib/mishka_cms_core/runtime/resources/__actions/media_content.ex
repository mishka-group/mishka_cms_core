# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.MediaContent do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.Media`'s `:upload_content` and `:master_upload_content`: a
  file sent as base64 text, as an agent sends one, becomes an upload.

  The text is decoded strictly, written to a temporary file owned by the calling process
  (`Plug.Upload.random_file!/1`, removed when it ends), and handed to the `:upload` or
  `:master_upload` action named by the `:upload` option, as the same actor and on the same site. So
  every check an upload makes is made: the extension, the size, the file's first bytes against its
  extension, a picture's pixels and metadata, and the media section's permission.

  A text that is not base64 is an `Ash.Error.Changes.InvalidArgument` on `:content`.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument

  @not_base64 dgettext_noop("errors", "is not base64 text")

  @impl true
  def run(%{arguments: %{content: content} = arguments} = input, opts, context) do
    with {:ok, bytes} <- decoded(content),
         {:ok, path} <- written(bytes) do
      params =
        arguments
        |> Map.delete(:content)
        |> Map.put(:file, Ash.Type.File.from_path(path))

      input.resource
      |> Ash.ActionInput.for_action(Keyword.fetch!(opts, :upload), params,
        actor: context.actor,
        tenant: context.tenant
      )
      |> Ash.run_action()
    end
  end

  defp decoded(content) do
    case Base.decode64(content, ignore: :whitespace) do
      {:ok, bytes} -> {:ok, bytes}
      :error -> {:error, InvalidArgument.exception(field: :content, message: @not_base64)}
    end
  end

  defp written(bytes) do
    path = Plug.Upload.random_file!("mishka_media")

    case File.write(path, bytes) do
      :ok -> {:ok, path}
      {:error, reason} -> {:error, reason}
    end
  end
end
