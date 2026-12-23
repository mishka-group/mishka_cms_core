# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.MediaContent do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.Media`'s actions that take a file an agent can send, not a
  form upload: `:upload_content` and `:master_upload_content` take it as base64 text, and
  `:upload_from_url` and `:master_upload_from_url` take an https address to download it from.
  `:replace_content`, `:replace_from_url` and their master twins take the same, plus the `:id` of
  the record whose file they replace.

  Either way the file is written to a temporary file owned by the calling process (removed when it
  ends) and handed to the `:upload` or `:master_upload` action named by the `:upload` option, as the
  same actor and on the same site. So every check an upload makes is made: the extension, the size,
  the file's first bytes against its extension, a picture's pixels and metadata, and the media
  section's permission. The action's own policies and its site check run before anything is
  decoded or downloaded.

  A replacement reads the record with the read named first in the `:replace` option, as the same
  actor on the same site, and saves the file through the update named second, as the media
  manager's form does: the file is copied to a staged upload (`MishkaCmsCore.Runtime.Media.staged_upload/2`)
  and handed over as `media_files`. A record the actor cannot read is not found.

  ## Text

  The text is decoded strictly; one that is not base64 is an `Ash.Error.Changes.InvalidArgument`
  on `:content`.

  ## An address

  The download is `MishkaCmsCore.Runtime.SafeFetch.download/2`: https only, to a public address
  checked once and connected to as checked, each redirect checked the same way, at most 10 MB in
  15 seconds. The answer's `Content-Type` must be the one the file's name
  says (`Media.content_type/1`), another name servers give the same recording (`audio/x-m4a`) or
  `application/octet-stream`, the type a server answers when it does not know; the upload's check of the first bytes against the name follows either way.
  `:original_filename` defaults to the address's last part. A refused address or answer is an
  `Ash.Error.Changes.InvalidArgument` on `:url` whose message says why.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Runtime.{Media, SafeFetch}

  @not_base64 dgettext_noop("errors", "is not base64 text")
  @no_name dgettext_noop("errors", "names no file: give original_filename")
  @most_bytes 10_000_000
  @deadline 15_000

  # What servers also call the types of a recording.
  @also_named %{
    "audio/mpeg" => ["audio/mp3"],
    "audio/mp4" => ["audio/x-m4a", "audio/m4a"],
    "audio/wav" => ["audio/x-wav", "audio/wave", "audio/vnd.wave"],
    "audio/ogg" => ["application/ogg"]
  }

  @impl true
  def run(%{arguments: %{content: content} = arguments} = input, opts, context) do
    with {:ok, bytes} <- decoded(content),
         {:ok, path} <- written(bytes) do
      handed(input, opts, context, Map.delete(arguments, :content), path)
    end
  end

  def run(%{arguments: %{url: url} = arguments} = input, opts, context) do
    with {:ok, name} <- file_name(arguments),
         {:ok, path} <- downloaded(url, name) do
      params =
        arguments
        |> Map.delete(:url)
        |> Map.put(:original_filename, name)

      handed(input, opts, context, params, path)
    end
  end

  defp handed(input, opts, context, arguments, path) do
    case Keyword.fetch(opts, :replace) do
      {:ok, {read, update}} -> replaced(input, {read, update}, context, arguments, path)
      :error -> uploaded(input, opts, context, arguments, path)
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  # The staged name is a fresh UUID and the base name of the file, in the system's temporary folder.
  defp replaced(input, {read, update}, context, %{id: id, original_filename: name}, path) do
    staged = Path.join(System.tmp_dir!(), "gervaz_#{Ash.UUID.generate()}_#{Path.basename(name)}")
    opts = [actor: context.actor, tenant: context.tenant]

    with {:ok, media} <- Ash.get(input.resource, id, [action: read] ++ opts),
         :ok <- File.cp(path, staged) do
      result =
        media
        |> Ash.Changeset.for_update(
          update,
          %{media_files: [%{path: staged, client_name: name}]},
          opts
        )
        |> Ash.update()

      File.rm(staged)
      result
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

  # sobelow_skip ["Traversal.FileModule"]
  # The path is a fresh `Plug.Upload.random_file!/1`.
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
    type = Media.content_type(name)

    options = [
      max_bytes: @most_bytes,
      timeout: @deadline,
      content_types: [type, "application/octet-stream" | Map.get(@also_named, type, [])]
    ]

    case SafeFetch.download(url, options) do
      {:ok, path} -> {:ok, path}
      {:error, sentence} -> {:error, InvalidArgument.exception(field: :url, message: sentence)}
    end
  end
end
