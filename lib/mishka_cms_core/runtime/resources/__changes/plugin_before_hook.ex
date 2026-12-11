# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook do
  @moduledoc """
  A reusable `before_action` change that lets a plugin **transform or reject** an action before it runs
  (the WordPress `wp_insert_post_data` / `pre_comment_approved`, Joomla `onContentBeforeSave` seam).

  Add it to the actions you want to gate:

      create :create_public do
        change MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook
        ...
      end

  It hands the plugin the **changeset** for `"<app>:<resource>:before_<action>"`; the plugin returns the
  (possibly modified) changeset, or `Ash.Changeset.add_error(changeset, ...)` to reject. With no plugin
  registered, the changeset passes through untouched. Its `meta` is `%{actor:, site_id:, origin:}`,
  `origin` the map the write carried (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.origin/1`).

  > A `before_action` makes the action **non-atomic**. That is harmless on `create` actions, but on
  > `update`/`destroy` it flips an *unauthorized* request from 403 to 404 (the non-atomic path loads the
  > record first). So prefer it on creates + admin-only actions; rely on the after-notifier elsewhere.

  See `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook` (after events) and `MishkaInstaller.Event.Hook`.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    event = "#{prefix(changeset.resource)}:before_#{changeset.action.name}"
    # The origin is read when the action runs, so one handed to `Ash.update/2` is seen too.
    Ash.Changeset.before_action(changeset, fn changeset ->
      meta = %{
        actor: context.actor,
        site_id: changeset.tenant,
        origin: MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.origin(changeset)
      }

      MishkaInstaller.Event.Hook.call(event, changeset, meta: meta)
    end)
  end

  defp prefix(resource) do
    segments = Module.split(resource)
    app = segments |> List.first() |> Macro.underscore() |> String.replace_prefix("mishka_", "")
    "#{app}:#{segments |> List.last() |> Macro.underscore()}"
  end
end
