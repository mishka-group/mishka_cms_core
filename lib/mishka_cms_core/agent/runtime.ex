# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.Runtime do
  @moduledoc """
  The runtime's pages, layouts, components and redirects as operations an agent receipt can be
  kept for, on the core's own `"agent:operations"` event (`MishkaCmsCore.Agent.Operation`). A tool
  caller, such as an MCP hub, finds them there and runs each as the person it acts for:

      page
      |> Ash.Changeset.for_update(:update, %{title: "About us"}, actor: admin, tenant: site.id)
      |> MishkaCmsCore.Agent.Receipts.run("runtime:page:update", source: :agent)

  Each operation is one action and its master twin: a site admin runs the action on their own
  site, a master the twin on any site. Who may run it is the action's own policy, the same one the
  admin page asks: the area of the page (`admin:dashboard:runtime:page`, its `admin:api:` twin, or
  code), and a site user's own site only. The receipt is read by whoever holds that area.

  | Operation | Read back from the table |
  |---|---|
  | `runtime:page:create`, `runtime:page:update` | the title, path, language and template the action returned |
  | `runtime:page_draft:create`, `runtime:page_draft:update` | the same, on the draft |
  | `runtime:page_draft:publish` | the draft published, and the live page it wrote (`:page_written`) |
  | `runtime:layout:create`, `runtime:layout:update` | the name, path and template |
  | `runtime:layout_draft:create`, `runtime:layout_draft:update` | the same, on the draft |
  | `runtime:layout_draft:publish` | the draft published, and the live layout it wrote (`:layout_written`) |
  | `runtime:component:create`, `runtime:component:update` | the name and template |
  | `runtime:redirect:create`, `runtime:redirect:update` | the address, target, status and switch |

  Every write also checks its broadcast. A draft is the safe way to change a page: it is invisible
  until it is published, and publishing writes the live page, so a hub may ask a person first.

  ## Languages

  A page is one language of its group: its `language` (a code such as `"en"`) is an input of the
  page and draft writes, and a translation is another page in the same `language_group_id`. Their
  descriptions say so, for the caller that builds a tool from them.

  ## Reading

  `runtime:<resource>:read` (`:read`, and `:master_read` for a master) reads the rows the person may
  see. It keeps no receipt: `MishkaCmsCore.Agent.Receipts.run/3` takes a changeset, so a read never
  reaches the bounded store, and its one stage says only that the read answered.
  """
  use MishkaCmsCore.Agent.Operation

  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Runtime.{Component, Layout, LayoutDraft, Page, PageDraft, Redirect}

  @written [:dispatched, :validated, :action_committed]
  @required [:action_committed, :db_read_back]

  @language "It takes the page's language, a code such as \"en\": a page is one language of its group, and a translation is another page with the same language_group_id."

  @page_fields [title: :claimed, path: :claimed, language: :claimed, template: :claimed]
  @layout_fields [name: :claimed, path: :claimed, template: :claimed]

  @publish [{:db_read_back, expect: [status: :published, applied_at: :present]}]

  @resources [
    {"page", Page, ~w(admin:dashboard:runtime:page admin:api:runtime:page),
     create: {"Creates a page on the site. " <> @language, @page_fields},
     update: {"Changes a page on the site. " <> @language, @page_fields}},
    {"page_draft", PageDraft, ~w(admin:dashboard:runtime:page admin:api:runtime:page),
     create:
       {"Creates a draft of a page, unseen until it is published. " <> @language, @page_fields},
     update:
       {"Changes a draft of a page, unseen until it is published. " <> @language, @page_fields},
     publish:
       {"Publishes a page's draft over the live page visitors see.",
        {:page_written, Page, &__MODULE__.page_written/1}}},
    {"layout", Layout, ~w(admin:dashboard:runtime:layout admin:api:runtime:layout),
     create: {"Creates a layout on the site.", @layout_fields},
     update: {"Changes a layout on the site.", @layout_fields}},
    {"layout_draft", LayoutDraft, ~w(admin:dashboard:runtime:layout admin:api:runtime:layout),
     create: {"Creates a draft of a layout, unseen until it is published.", @layout_fields},
     update: {"Changes a draft of a layout, unseen until it is published.", @layout_fields},
     publish:
       {"Publishes a layout's draft over the live layout visitors see.",
        {:layout_written, Layout, &__MODULE__.layout_written/1}}},
    {"component", Component, ~w(admin:dashboard:runtime:component admin:api:runtime:component),
     create: {"Creates a component on the site.", [name: :claimed, template: :claimed]},
     update: {"Changes a component on the site.", [name: :claimed, template: :claimed]}},
    {"redirect", Redirect, ~w(admin:dashboard:runtime:redirect admin:api:runtime:redirect),
     create:
       {"Creates a redirect on the site.",
        [from_path: :claimed, to: :claimed, status: :claimed, active: :claimed]},
     update:
       {"Changes a redirect on the site.",
        [from_path: :claimed, to: :claimed, status: :claimed, active: :claimed]}}
  ]

  @operations for(
                {segment, resource, visibility, writes} <- @resources,
                {action, {description, checked}} <- writes,
                do:
                  Operation.new!(%{
                    name: "runtime:#{segment}:#{action}",
                    resource: resource,
                    action: action,
                    master_action: :"master_#{action}",
                    visibility: visibility,
                    description: description,
                    stages:
                      @written ++
                        case checked do
                          {name, live, by} ->
                            @publish ++
                              [
                                {:db_read_back, name,
                                 resource: live, by: by, expect: [updated_at: :since_start]}
                              ]

                          fields ->
                            [{:db_read_back, expect: fields}]
                        end ++ [:broadcast_published],
                    required:
                      case checked do
                        {name, _live, _by} -> @required ++ [name]
                        _fields -> @required
                      end
                  })
              ) ++
                for(
                  {segment, resource, visibility, _writes} <- @resources,
                  do:
                    Operation.new!(%{
                      name: "runtime:#{segment}:read",
                      resource: resource,
                      action: :read,
                      master_action: :master_read,
                      visibility: visibility,
                      description:
                        "Reads the site's #{String.replace(segment, "_", " ")}s, as the person who asks may see them.",
                      stages: [:dispatched, :action_committed],
                      required: [:action_committed]
                    })
                )

  @impl MishkaCmsCore.Agent.Operation
  def operations, do: @operations

  @doc false
  def page_written(%{result: {:ok, %PageDraft{} = draft}}),
    do: written(draft.source_page_id, draft)

  def page_written(_ctx), do: []

  @doc false
  def layout_written(%{result: {:ok, %LayoutDraft{} = draft}}),
    do: written(draft.source_layout_id, draft)

  def layout_written(_ctx), do: []

  defp written(nil, draft), do: [name: draft.name]
  defp written(id, _draft), do: [id: id]
end
