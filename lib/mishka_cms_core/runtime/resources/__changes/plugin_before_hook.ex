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
  `site_id` the site the record is for, whether the tenant or a master named it, and `origin` the map
  the write carried (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.origin/1`).

  ## A master's twin

  An action and its `master_` twin write the same thing, so the twin fires the event under the name of
  the action it twins, and a plugin that refuses for one refuses for both:

      create :master_create do
        change {MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook, event: :create}

  ## Before any save of a kind

  With `event: :save` the change fires `"<app>:<resource>:before_save"` (`save_event_name/1`) in place
  of the action's own name, the before of `PluginHook`'s `after_save`: a plugin that has to hear
  several actions listens there once, and tells them apart by `changeset.action`. The admin's writes
  of an account carry it (`MishkaCmsCore.Accounts.User`):

      change {MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook, event: :save}

  A plugin refuses the write with a sentence for the field it is about, which the form shows there:

      defmodule MyExtension.KeepsName do
        use MishkaInstaller.Event.Hook,
          event: PluginBeforeHook.save_event_name(MishkaCmsCore.Accounts.User)

        def call(changeset) do
          case Ash.Changeset.changing_attribute?(changeset, :name) do
            true ->
              refused = [field: :name, message: "This name is kept by the shop."]
              {:reply, :halt, Ash.Changeset.add_error(changeset, refused)}

            false ->
              {:reply, changeset}
          end
        end
      end

  It runs after the action's own validations, so it hears only a write the actor may make. While its
  plugins cannot run, or when one raises, the write is refused: what they would refuse cannot be told.

  > A `before_action` makes the action **non-atomic**. That is harmless on `create` actions, but on
  > `update`/`destroy` it flips an *unauthorized* request from 403 to 404 (the non-atomic path loads the
  > record first). So prefer it on creates + admin-only actions; rely on the after-notifier elsewhere.

  See `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook` (after events) and `MishkaInstaller.Event.Hook`.
  """
  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def change(changeset, opts, context) do
    event = event_name(changeset.resource, opts[:event] || changeset.action.name)

    # The origin is read when the action runs, so one handed to `Ash.update/2` is seen too.
    Ash.Changeset.before_action(changeset, fn changeset ->
      meta = %{
        actor: context.actor,
        site_id: changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id),
        origin: MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.origin(changeset)
      }

      MishkaInstaller.Event.Hook.call(event, changeset, [meta: meta] ++ unheard(opts, changeset))
    end)
  end

  @doc """
  The event a change with `event: :save` fires for `resource`:
  `save_event_name(MishkaCmsCore.Accounts.User)` is `"cms_core:user:before_save"`.
  """
  @spec save_event_name(module()) :: String.t()
  def save_event_name(resource), do: event_name(resource, :save)

  defp event_name(resource, name), do: "#{prefix(resource)}:before_#{name}"

  defp unheard([event: :save], changeset) do
    refused =
      Ash.Changeset.add_error(changeset,
        message:
          dgettext_noop(
            "errors",
            "This cannot be saved now: an extension that checks it is not running. Try again soon."
          )
      )

    [cannot_run: refused, raised: refused]
  end

  defp unheard(_opts, _changeset), do: []

  defp prefix(resource) do
    segments = Module.split(resource)
    app = segments |> List.first() |> Macro.underscore() |> String.replace_prefix("mishka_", "")
    "#{app}:#{segments |> List.last() |> Macro.underscore()}"
  end
end
