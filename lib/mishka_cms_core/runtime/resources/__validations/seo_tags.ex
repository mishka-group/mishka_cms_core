# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Validations.SeoTags do
  @moduledoc """
  Refuses stored head tags a page's head cannot carry, whoever writes them: a person in the admin or
  the editor, an import, or an agent. Each tag a page or a layout stores in `seo_tags` is drawn in
  every visitor's `<head>`, where a tag is never meant to run a script, so a tag that could
  (`MishkaCmsCore.Runtime.Seo.refused_tag/1`) is refused with a sentence that names it:

    * a tag that is not a `meta`, a `link` or a `title`, such as `<script>` or `<base>`;
    * an attribute such a tag does not carry, an `on…` handler among them;
    * a `meta http-equiv="refresh"`, which sends the visitor to another page;
    * a script address in a `link`'s `href`, or in the `content` of a meta that names an address.

  It checks only a write that changes the list. `:attribute` names the list when it is not
  `seo_tags`, as on a form that edits it under another name.
  """
  use Gettext, backend: MishkaCmsCore.Gettext
  use Ash.Resource.Validation

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Seo

  @impl true
  def init(opts), do: {:ok, Keyword.put_new(opts, :attribute, :seo_tags)}

  @impl true
  def validate(changeset, opts, _context) do
    attribute = Keyword.fetch!(opts, :attribute)

    with true <- Ash.Changeset.changing_attribute?(changeset, attribute),
         markup when is_binary(markup) <-
           changeset |> Ash.Changeset.get_attribute(attribute) |> Seo.refused_tag() do
      {:error, field: attribute, message: refusal(markup)}
    else
      _nothing_refused -> :ok
    end
  end

  @impl true
  def describe(_opts),
    do: [message: "Validates that each stored head tag cannot run a script", vars: []]

  @doc "The sentence a refused head tag is answered with, naming it as `markup`."
  @spec refusal(String.t()) :: String.t()
  def refusal(markup) do
    Localized.plain(
      "default",
      gettext_noop(
        "{$markup} cannot be a head tag: it can run a script or send the visitor to another page. A head tag is a meta, link or title tag with plain attributes, such as name, property, content, rel and href."
      ),
      markup: markup
    )
  end
end
