# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.MediaContent do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.Media`'s actions that take a file an agent can send, not a
  form upload: `:upload_content` and `:master_upload_content` take it as base64 text, and
  `:upload_from_url` and `:master_upload_from_url` take an https address to download it from.

  Either way the file is written to a temporary file owned by the calling process (removed when it
  ends) and handed to the `:upload` or `:master_upload` action named by the `:upload` option, as the
  same actor and on the same site. So every check an upload makes is made: the extension, the size,
  the file's first bytes against its extension, a picture's pixels and metadata, and the media
  section's permission. The action's own policies and its site check run before anything is
  decoded or downloaded.

  ## Text

  The text is decoded strictly; one that is not base64 is an `Ash.Error.Changes.InvalidArgument`
  on `:content`.

  ## An address

  The download is `MishkaCmsCore.Runtime.SafeFetch.download/2`: https only, to a public address
  checked once and connected to as checked, each redirect checked the same way, at most 10 MB in
  15 seconds. The answer's `Content-Type` must be the one the file's name
  says (`MIME.from_path/1`) or `application/octet-stream`, the type a server answers when it does
  not know; the upload's check of the first bytes against the name follows either way.
  `:original_filename` defaults to the address's last part. A refused address or answer is an
  `Ash.Error.Changes.InvalidArgument` on `:url` whose message says why.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Runtime.SafeFetch

  @not_base64 dgettext_noop("errors", "is not base64 text")
  @no_name dgettext_noop("errors", "names no file: give original_filename")
  @most_bytes 10_000_000
  @deadline 15_000

  @impl true
  def run(%{arguments: %{content: content} = arguments} = input, opts, context) do
    with {:ok, bytes} <- decoded(content),
         {:ok, path} <- written(bytes) do
      uploaded(input, opts, context, Map.delete(arguments, :content), path)
    end
  end

  def run(%{arguments: %{url: url} = arguments} = input, opts, context) do
    with {:ok, name} <- file_name(arguments),
         {:ok, path} <- downloaded(url, name) do
      params =
        arguments
        |> Map.delete(:url)
        |> Map.put(:original_filename, name)

      uploaded(input, opts, context, params, path)
    end
  end

  defp uploaded(input, opts, context, arguments, path) do
    params = Map.put(arguments, :file, Ash.Type.File.from_path(path))

    input.resource
    |> Ash.ActionInput.for_action(Keyword.fetch!(opts, :upload), params,
      actor: context.actor,
      tenant: context.tenant
    )
    |> Ash.run_action()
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

  defp file_name(%{original_filename: name}) when is_binary(name), do: {:ok, name}

  defp file_name(%{url: url}) do
    name = (URI.parse(url).path || "") |> Path.basename() |> URI.decode()

    case String.length(name) do
      length when length in 3..255 -> {:ok, name}
      _none -> {:error, InvalidArgument.exception(field: :url, message: @no_name)}
    end
  end

  defp downloaded(url, name) do
    options = [
      max_bytes: @most_bytes,
      timeout: @deadline,
      content_types: [MIME.from_path(name), "application/octet-stream"]
    ]

    case SafeFetch.download(url, options) do
      {:ok, path} -> {:ok, path}
      {:error, sentence} -> {:error, InvalidArgument.exception(field: :url, message: sentence)}
    end
  end
end
