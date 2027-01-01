# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.ActivityEntry do
  @moduledoc """
  Synthetic, read-only resource representing one unified activity-log entry, and
  the gervaz timeline table over it.

  No database table — `Ash.DataLayer.Simple` plus a single `manual` read whose
  `manual_read/2` delegates to `MishkaCmsCore.Activity.Query`, which merges every
  AshPaperTrail version table + AshEvents event log + Oban jobs in ONE DB-side
  UNION. Attributes mirror the `MishkaCmsCore.Activity.Behaviours.Source` entry
  shape so gervaz columns/filters bind by name and the stream gets a stable `:id`.

  Tenant scoping is enforced in the query (Ash won't enforce multitenancy for a
  manual-over-Simple read): a master sees every site; a tenant sees its own site
  plus global rows of the shared runtime resources (`Query.shares_globals?/1`),
  never another tenant. The `:activity_site` column is shown to everyone (a tenant's
  rows resolve to its own site or "Global").

  Beside its message and resource, a row draws the entry's `badge_label` ("UPDATE", "WORKER", a
  union source's own) as a chip tinted by its `badge_tone`
  (`MishkaCmsCoreWeb.Templates.ActivityTimeline.badge_class/1`), for any source that sets one.

  A background job that failed carries a red **Failed** badge and a Skip action, and one an admin
  skipped (`MishkaCmsCore.Skip`) a grey **Skipped** badge, its reason and a Bring back action
  (`job_outcome/1`). Both actions are gervaz row actions of type `:event`, answered by the page
  (`MishkaCmsCoreWeb.Live.Admin.Dashboard.Activity.Index`): Skip asks for an optional free-text
  reason, which a gervaz `confirm` question cannot carry (its field only checks a word typed to
  match), so the page asks it in `MishkaCmsCoreWeb.Live.Admin.Components.SkipQuestion`. The
  Severity filter's Skipped choice lists the skipped jobs, which the Error choice and the error
  count leave out.

  A row's Details opens the gervaz row drawer with all the entry keeps
  (`MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer`): the drawer reads the entry again by its
  id, which ends with the entry's moment (`@<microseconds>`) so the read is one `until` read
  (`MishkaCmsCore.Activity.Query` "One record's story") rather than a walk through the log. That
  read alone may ask for a little more for the drawer (`details`,
  `MishkaCmsCore.Activity.Behaviours.UnionSource.drawer_details/1`): one small read at most, never
  one a row of a page pays. The emails the CMS sent are rows too, the Source filter's Emails.

  One record's story is the same read through `MishkaCmsCore.Activity.RecordEntry`, the table a
  record's page mounts.

  The search is read as typed, tags and all (`MishkaCmsCore.Activity.Events.SearchAsTyped`): it is a
  bound parameter, never HTML, so `<b>bold</b>` looks for that text rather than quietly for `bold`.
  """
  use MishkaCmsCore.Activity.EntryResource
  import Phoenix.Component, only: [sigil_H: 2, link: 1]
  import MishkaCmsCore.CoreComponents, only: [icon: 1]

  alias MishkaCmsCore.Activity.{Helpers, Query}
  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Sources.Oban, as: ObanSource
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.TimeZones
  alias MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer
  alias MishkaCmsCoreWeb.Templates.ActivityTimeline

  @entry_keys [
    :id,
    :resource_label,
    :action,
    :severity,
    :tone,
    :inserted_at,
    :source_id,
    :site_id,
    :user_id,
    :message,
    :badge_label,
    :badge_tone,
    :actor_label,
    :site_label,
    :skip_reason,
    :worker,
    :link,
    :source,
    :payload,
    :facts,
    :details
  ]

  @default_limit 20
  # How many rows before an entry's moment the drawer's read looks through for it: entries of one
  # moment are few, so its own is always among them.
  @find_window 20

  mishka_gervaz do
    table do
      identity do
        name :activity_logs
        route "/admin/dashboard/runtime/activity"
        stream_name :activity_logs
      end

      source do
        actions do
          read :read
          get :read
        end
      end

      columns do
        column :activity_info do
          static true

          requires [
            :action,
            :severity,
            :badge_label,
            :badge_tone,
            :resource_label,
            :message,
            :kind,
            :skip_reason,
            :link
          ]

          label fn -> dgettext("mishka_gervaz", "Activity") end
          position :first

          # The timeline node is the template's (it owns the rail); this is the message + its badge.
          render fn record ->
            assigns = %{
              message: record.message,
              link: record.link,
              resource_label: record.resource_label,
              badge_label: record.badge_label,
              badge_class: ActivityTimeline.badge_class(record.badge_tone),
              outcome: MishkaCmsCore.Activity.ActivityEntry.job_outcome(record),
              skip_reason: record.skip_reason
            }

            ~H"""
            <div class="flex flex-wrap items-center gap-2">
              <.link
                :if={@link}
                navigate={@link}
                data-role="entry-link"
                class="text-[13px] font-semibold text-[#1b1a18] underline-offset-2 hover:text-[#5b57d6] hover:underline"
              >
                {@message}
              </.link>
              <span :if={!@link} class="text-[13px] font-semibold text-[#1b1a18]">{@message}</span>
              <span class="rounded-md bg-[#eeedfb] px-[7px] py-0.5 text-[8.5px] font-bold tracking-[0.05em] text-[#5b57d6]">
                {@resource_label}
              </span>
              <span
                :if={@badge_label}
                data-role="entry-badge"
                class={[
                  "rounded-md px-[7px] py-0.5 text-[8.5px] font-bold uppercase tracking-[0.05em]",
                  @badge_class
                ]}
              >
                {@badge_label}
              </span>
              <span
                :if={@outcome == :failed}
                data-role="job-failed"
                class="rounded-md bg-[#fbe9e7] px-[7px] py-0.5 text-[8.5px] font-bold tracking-[0.05em] text-[#c0473d]"
              >
                {dgettext("mishka_gervaz", "Failed")}
              </span>
              <span
                :if={@outcome == :skipped}
                data-role="job-skipped"
                class="rounded-md bg-[#f0efea] px-[7px] py-0.5 text-[8.5px] font-bold tracking-[0.05em] text-[#6d6a63]"
              >
                {dgettext("mishka_gervaz", "Skipped")}
              </span>
              <span
                :if={@outcome == :skipped and @skip_reason}
                data-role="skip-reason"
                dir="auto"
                class="text-[11.5px] font-medium text-[#8a877f]"
              >
                {@skip_reason}
              </span>
            </div>
            """
          end
        end

        column :activity_actor do
          static true
          requires [:user_id, :id, :actor_label, :severity, :tone]
          label fn -> dgettext("mishka_gervaz", "Actor") end

          # The avatar echoes the row's tone-or-severity, like the timeline node beside it — not the
          # actor, which the name already says.
          render fn record, state ->
            name = record.actor_label || actor_name(record.user_id, state.current_user)

            assigns = %{
              id: record.id,
              initials: Helpers.initials(name),
              name: name,
              tone: ActivityTimeline.avatar_tone_class(record.tone || record.severity)
            }

            ~H"""
            <span id={"activity-actor-#{@id}"} class="inline-flex items-center gap-[5px]">
              <span class={[
                "grid size-4 place-items-center rounded-[5px] font-['Space_Grotesk'] text-[8px] font-bold",
                @tone
              ]}>
                {@initials}
              </span>
              <span class="text-[11.5px] font-medium text-[#8a877f]">{@name}</span>
            </span>
            """
          end
        end

        column :activity_date do
          static true
          requires [:inserted_at]
          label fn -> dgettext("mishka_gervaz", "Date") end

          # The day heading above the row already carries the year; the row only needs the day.
          render fn record ->
            assigns = %{
              time: MishkaCmsCore.Localized.time(record.inserted_at, :Hm),
              day: MishkaCmsCore.Localized.date(record.inserted_at, :MMMd)
            }

            ~H"""
            <div class="font-['Space_Grotesk'] text-[12px] font-semibold text-[#5c5a54]">
              {@time}
            </div>
            <div class="mt-0.5 text-[10.5px] font-medium text-[#bcb9b2]">{@day}</div>
            """
          end
        end

        column :activity_site do
          static true
          requires [:site_id, :site_label]
          label fn -> dgettext("mishka_gervaz", "Site") end

          render fn record ->
            assigns = %{site_name: record.site_label || site_name(record.site_id)}

            ~H"""
            <span class="inline-flex items-center gap-[5px] rounded-[20px] bg-[#f4f3ef] px-[9px] py-[3px] text-[10.5px] font-semibold text-[#6d6a63]">
              <.icon name="hero-globe-alt" class="size-[11px] text-[#a8a5a0]" />{@site_name}
            </span>
            """
          end
        end
      end

      filters do
        filter :severity, :select do
          source :severity

          options fn ->
            [
              {dgettext("mishka_gervaz", "Info"), "info"},
              {dgettext("mishka_gervaz", "Warning"), "warn"},
              {dgettext("mishka_gervaz", "Error"), "error"},
              {dgettext("mishka_gervaz", "Skipped"), "skipped"}
            ]
          end

          ui do
            prompt dgettext_noop("mishka_gervaz", "All severities")
            label fn -> dgettext("mishka_gervaz", "Severity") end
          end
        end

        filter :kind, :select do
          source :kind

          options fn ->
            [
              {dgettext("mishka_gervaz", "Content"), "content"},
              {dgettext("mishka_gervaz", "Background"), "job"},
              {dgettext("mishka_gervaz", "Emails"), "email"}
            ]
          end

          ui do
            prompt dgettext_noop("mishka_gervaz", "All sources")
            label fn -> dgettext("mishka_gervaz", "Source") end
          end
        end

        # Whose background jobs (`MishkaCmsCore.Activity.Sources.Oban.owners/0`): the core's or one
        # extension's, read off the installer's registry, so a new extension is listed by registering.
        filter :owner, :select do
          source :worker

          options fn ->
            for owner <- MishkaCmsCore.Activity.Sources.Oban.owners(), do: {owner.label, owner.id}
          end

          ui do
            prompt dgettext_noop("mishka_gervaz", "Every job")
            label fn -> dgettext("mishka_gervaz", "Jobs of") end
          end
        end

        # The jobs that finished well are most of the log and rarely what an admin looks for, so
        # they stay out of it until "Show" is picked (`normalize_filters/1` reads no value as hide).
        filter :finished, :select do
          source :action
          options fn -> [{dgettext("mishka_gervaz", "Show"), "show"}] end

          ui do
            prompt dgettext_noop("mishka_gervaz", "Hide")
            label fn -> dgettext("mishka_gervaz", "Finished jobs") end
          end
        end

        filter :resource, :select do
          source :resource_label
          options fn -> MishkaCmsCore.Activity.Query.resource_options() end

          ui do
            prompt dgettext_noop("mishka_gervaz", "All resources")
            label fn -> dgettext("mishka_gervaz", "Resource") end
          end
        end

        filter :site_id, :relation do
          virtual true
          resource MishkaCmsCore.Runtime.Site
          mode :search
          display_field :name
          search_field :name
          min_chars 1
          page_size 15
          restricted true
          apply fn query, _site_id, _state -> query end

          ui do
            label fn -> dgettext("mishka_gervaz", "Site") end
            placeholder fn -> dgettext("mishka_gervaz", "Search sites...") end
          end
        end

        filter :search, :text do
          source :message

          ui do
            prompt dgettext_noop("mishka_gervaz", "Search events…")
            label fn -> dgettext("mishka_gervaz", "Search") end
          end
        end
      end

      row_actions do
        action :open do
          type :drawer
          open &ActivityDrawer.body/1
          visible &ActivityDrawer.opens?/2

          drawer ActivityDrawer.head()

          ui do
            label fn -> dgettext("mishka_gervaz", "Details") end
            icon "hero-information-circle"

            class "inline-flex cursor-pointer items-center gap-1 text-[11.5px] font-semibold text-[#8a877f] hover:text-[#5b57d6]"
          end
        end

        action :skip_job do
          type :event
          event "skip_job"

          visible fn record, _state ->
            MishkaCmsCore.Activity.ActivityEntry.job_outcome(record) == :failed
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Skip") end
            icon "hero-forward"

            class "inline-flex cursor-pointer items-center gap-1 text-[11.5px] font-semibold text-[#8a877f] hover:text-[#5c5a54]"
          end
        end

        action :bring_back_job do
          type :event
          event "bring_back_job"

          visible fn record, _state ->
            MishkaCmsCore.Activity.ActivityEntry.job_outcome(record) == :skipped
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Bring back") end
            icon "hero-arrow-uturn-left"

            class "inline-flex cursor-pointer items-center gap-1 text-[11.5px] font-semibold text-[#8a877f] hover:text-[#5b57d6]"
          end
        end
      end

      row do
        selectable false
      end

      events do
        sanitization MishkaCmsCore.Activity.Events.SearchAsTyped
      end

      pagination do
        type :load_more
        page_size 20
        page_size_options [20, 50, 100]

        ui do
          show_total true
          load_more_label dgettext_noop("mishka_gervaz", "Load more events")
        end
      end

      url_sync do
        mode :bidirectional
        params [:filters, :page, :page_size]
        prefix "activity"
        max_filter_length 500
      end

      presentation do
        template MishkaCmsCoreWeb.Templates.ActivityTimeline
        template_options timestamp: :inserted_at, max_cap: Query.max_cap()
        features [:filter, :paginate]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No matching events"),
                  icon: "hero-bars-3-bottom-left"

      hooks do
        # `full_count` is how a manual read tells Ash its total (`Ash.DataLayer.Simple` can't count
        # one itself) — with it set, the page carries a count and gervaz can say "20 of 10,000+ shown"
        # instead of guessing from the rows it happens to hold.
        on_load fn query, state ->
          filters = state.filter_values || %{}

          {:cont,
           query
           |> Ash.Query.set_argument(:gervaz_filters, filters)
           |> Ash.Query.set_context(%{
             full_count: MishkaCmsCore.Activity.ActivityEntry.total(state)
           })}
        end

        # The synthetic record has no DB row, so the default realtime path
        # (`reload_and_insert` → `Ash.get`) can't work. Insert the carried record
        # ourselves and halt — but only when it's visible to the viewer AND matches
        # the active filters (otherwise a new info job would jump into a
        # "Warning"-filtered view).
        on_realtime fn notification, socket ->
          state = socket.assigns.table_state
          record = notification.data

          socket =
            if MishkaCmsCore.Activity.ActivityEntry.live_visible?(record, state) do
              Phoenix.LiveView.stream_insert(socket, state.static.stream_name, record, at: 0)
            else
              socket
            end

          {:halt, socket}
        end
      end
    end
  end

  actions do
    default_accept []

    read :read do
      primary? true

      description "The activity log the reader may see: who changed what, on which site, newest first."

      manual fn query, _data_layer_query, context -> manual_read(query, context) end

      pagination offset?: true,
                 default_limit: 20,
                 max_page_size: 100,
                 countable: true,
                 required?: false

      argument :gervaz_filters, :map,
        allow_nil?: true,
        default: %{},
        description:
          "Which entries: severity (info, warn, error or skipped), kind (content, job or email), finished (show, to have the jobs that ended well too), owner, resource (a resource's module name) and search (words). The action counts has the totals."
    end

    action :skip_job, :map do
      description "Skips a failed background job (its entry is a job whose action is discarded or retryable; job_id is the number after oban- in the entry's id): it is not tried again, and keeps reason, who skipped it and when. Answers the job's id, state and that it is skipped."
      argument :job_id, :integer, allow_nil?: false, constraints: [min: 1]
      argument :reason, :string, constraints: [max_length: MishkaCmsCore.Skip.reason_max()]
      run {MishkaCmsCore.Activity.Actions.JobSkip, step: :skip}
    end

    action :counts, :map do
      description "The activity log's totals over every site and area the actor may see, as the log's headline shows them: total, info, warn, error and skipped (a skipped job counts as skipped, not as an error)."

      run fn _input, context ->
        totals = MishkaCmsCore.Activity.ActivityEntry.counts(context.actor)
        {:ok, totals}
      end
    end

    action :bring_back_job, :map do
      description "Brings back a background job that was skipped (job_id as skip_job takes it): it counts as failed again and waits for a person; it does not run by itself. Answers the job's id, state and that it is no longer skipped."
      argument :job_id, :integer, allow_nil?: false, constraints: [min: 1]
      run {MishkaCmsCore.Activity.Actions.JobSkip, step: :bring_back}
    end
  end

  # The log is the admin's Activity page, so reading it takes the activity section,
  # `admin:<surface>:runtime:activity`. Whose rows it holds is decided in `manual_read/2` from the
  # viewer: the sites by
  # `MishkaCmsCore.Activity.Helpers.reach/1`, which gives every site to a master (`site_id` nil)
  # alone, and the resources by `MishkaCmsCore.Activity.Helpers.resources_for/1`, which gives a
  # holder the entries of the areas it holds.
  policies do
    policy always() do
      access_type :strict

      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: [
                      "admin:dashboard:runtime:activity",
                      "admin:api:runtime:activity"
                    ]}
    end
  end

  @doc """
  Builds an `%ActivityEntry{}` struct (or a `module`'s, `MishkaCmsCore.Activity.RecordEntry`) from
  a unified source entry map, deriving `:kind` (content, background job or email), its drawer's
  `:facts` and its id: the source's own, then `@` and the entry's moment in microseconds, which the
  drawer's read finds it by (`find/3`). Used by the manual read and the live path.

  The day heading the timeline draws is the read's, not the entry's, so `mark_days/2`'s marks ride
  along as metadata (see `MishkaCmsCoreWeb.Templates.ActivityTimeline`); a live entry carries none
  and simply gets no heading.
  """
  def from_entry(entry, module \\ __MODULE__) do
    fields =
      entry
      |> Map.take(@entry_keys)
      |> Map.put(:id, entry_id(entry))
      |> Map.put(:kind, kind_of(entry))
      |> Map.put(:link, Helpers.local_path(Map.get(entry, :link)))
      |> Map.put(:facts, Map.get(entry, :facts) || Helpers.facts(Map.get(entry, :payload)))
      |> Map.put(:source, Map.get(entry, :source) || core_source(entry))

    module
    |> struct(fields)
    |> Ash.Resource.put_metadata(:first_of_day?, Map.get(entry, :first_of_day?, false))
    |> Ash.Resource.put_metadata(:day_count, Map.get(entry, :day_count, 0))
  end

  defp entry_id(%{id: id, inserted_at: %DateTime{} = at}),
    do: "#{id}@#{DateTime.to_unix(at, :microsecond)}"

  defp entry_id(%{id: id}), do: to_string(id)

  # A live entry comes from a broadcast, not a row of the query, so its branch is read off its id:
  # the drawer reads it again from that branch.
  defp core_source(%{id: "pt-" <> _}), do: "version"
  defp core_source(%{id: "event-" <> _}), do: "event"
  defp core_source(%{id: "draft-" <> _}), do: "draft"
  defp core_source(%{id: "oban-" <> _}), do: "job"
  defp core_source(%{id: "mail-" <> _}), do: "mail"
  defp core_source(_entry), do: nil

  defp kind_of(%{id: "oban-" <> _}), do: :job
  defp kind_of(%{id: "mail-" <> _}), do: :email
  defp kind_of(_), do: :content

  @doc """
  What a background job's row says about it: `:failed` for a job that failed (`:discarded`, or
  `:retryable` while it waits for its next try), `:skipped` for one an admin skipped
  (`MishkaCmsCore.Skip`), and `nil` for any other row. The badge and the Skip / Bring back actions
  follow it.
  """
  @spec job_outcome(map()) :: :failed | :skipped | nil
  def job_outcome(%{kind: :job, action: action}) when action in [:discarded, :retryable],
    do: :failed

  def job_outcome(%{kind: :job, action: :skipped}), do: :skipped
  def job_outcome(_record), do: nil

  @doc """
  Whether a live record should appear in a given table view — tenant-visible AND
  matching the active filters. Used by the realtime `on_realtime` hook so a live
  insert never violates the current Severity/Source filter.
  """
  def live_visible?(record, state) do
    Helpers.visible_to?(record.site_id, state.current_user) and
      matches_view_filters?(record, state.filter_values)
  end

  defp matches_view_filters?(record, filter_values) do
    filters = normalize_filters(filter_values)

    site_match?(record.site_id, Map.get(filters, :site_id)) and
      severity_match?(record, Map.get(filters, :severity), Map.get(filters, :finished)) and
      kind_match?(record.kind, Map.get(filters, :kind)) and
      owner_match?(record, Map.get(filters, :owner)) and
      resource_match?(record, Map.get(filters, :resource)) and
      search_match?(record, Map.get(filters, :search))
  end

  defp site_match?(_site_id, nil), do: true
  defp site_match?(site_id, picked), do: to_string(site_id) == picked

  # A job that finished well is left out while finished jobs are hidden, whatever the severity.
  defp severity_match?(%{kind: :job, action: :completed}, _value, "hide"), do: false
  defp severity_match?(_record, nil, _finished), do: true
  defp severity_match?(record, value, _finished), do: to_string(record.severity) == value

  defp kind_match?(_kind, nil), do: true
  defp kind_match?(kind, value), do: to_string(kind) == value

  defp owner_match?(_record, nil), do: true

  defp owner_match?(%{kind: :job, worker: worker}, owner),
    do: ObanSource.owner_of(worker) == owner

  defp owner_match?(_record, _owner), do: false

  defp resource_match?(_record, nil), do: true
  defp resource_match?(record, value), do: record.resource_label == Query.resource_label_of(value)

  defp search_match?(_record, nil), do: true

  defp search_match?(record, term),
    do: String.contains?(shown_words(record.message), shown_words(term))

  defp shown_words(text), do: text |> Localized.unmark() |> String.downcase()

  # The manual read backing the :read action. Delegates the merge to the DB:
  # `MishkaCmsCore.Activity.Query.page/1` runs one UNION across every source with
  # the tenant scope + gervaz filters (carried in via the `:gervaz_filters`
  # argument set by the `on_load` hook) pushed down, and lets Postgres do the
  # filtering, ordering and pagination. Ash sets limit = page_size + 1 and derives
  # `more?` from the extra row, so the load_more table needs no exact count.
  #
  # A read with no actor and `authorize?: false` is the system's own, and reads every site, as
  # system calls do everywhere; any other viewer reaches what `Helpers.reach/1` says.
  @doc false
  def manual_read(query, context) do
    picked = query |> Ash.Query.get_argument(:gervaz_filters) |> normalize_filters()
    read(query, context, Map.take(picked, [:site_id]), __MODULE__)
  end

  @doc """
  The read both tables over the log share: `query`'s page of the log as `context`'s actor may see
  it, narrowed to `scope` (`:about_id`, `:about_resource`, `:recipient`, `:kind`, `:site_id`; `%{}`
  for the whole log) and built as `module`'s structs. A query whose filter names one `id` reads that
  entry alone (the row drawer's read, `find/3`). The whole log also marks the days its timeline
  heads (one more query); one record's story does not.
  """
  @spec read(Ash.Query.t(), map(), map(), module()) :: {:ok, [struct()]}
  def read(query, context, scope, module) do
    actor = Map.get(context, :actor) || get_in(Map.get(context, :private, %{}), [:actor])

    viewer =
      case {actor, Map.get(context, :authorize?)} do
        {nil, false} -> {:system, nil, :all}
        _viewer -> viewer(actor, scope)
      end

    case {viewer, Ash.Filter.fetch_simple_equality_predicate(query.filter, :id)} do
      {:nothing, _id} ->
        {:ok, []}

      {{_who, site_id, resources}, {:ok, id}} ->
        find(id, %{site_id: site_id, resources: resources}, actor, module)

      {{_who, site_id, resources}, _page} ->
        read_page(
          query,
          actor,
          Map.merge(scope, %{site_id: site_id, resources: resources}),
          module
        )
    end
  end

  # The site and the resources `actor` reads, narrowed to the one site `scope` names: any site for a
  # master, and only its own for a site's admin.
  defp viewer(actor, scope) do
    case {Helpers.reach(actor), Map.get(scope, :site_id)} do
      {:nothing, _site} ->
        :nothing

      {:everything, site} ->
        {:viewer, site, Helpers.resources_for(actor)}

      {{:site, site}, wanted} when wanted in [nil, site] ->
        {:viewer, site, Helpers.resources_for(actor)}

      {{:site, _own}, _other} ->
        :nothing
    end
  end

  @doc """
  The entry `id` names (`from_entry/2`), as `opts` (`:site_id`, `:resources`) let it be seen: one
  read of the log up to the moment the id ends with, a few rows long, never a walk through it.
  `{:ok, []}` for an id with no moment or no entry.

  An entry the open page drew from a broadcast carries the moment it was heard, a little after its
  row was written, and an id its row may not share (a change's id names the second it was heard), so
  when no row has the id the newest row of the same branch and record up to that moment is the one.
  """
  @spec find(String.t(), map(), map() | nil, module()) :: {:ok, [struct()]}
  def find(id, opts, actor \\ nil, module \\ __MODULE__) do
    with [_source_id, micro] <- String.split(id, "@", parts: 2),
         {micro, ""} <- Integer.parse(micro),
         {:ok, until} <- DateTime.from_unix(micro, :microsecond) do
      entries =
        opts
        |> Map.merge(%{until: until, limit: @find_window, offset: 0})
        |> Query.page()
        |> resolve_labels(actor)
        |> Enum.map(&from_entry(&1, module))

      {:ok, entries |> found(id) |> with_details() |> List.wrap()}
    else
      _no_moment -> {:ok, []}
    end
  end

  # The drawer of the one entry found may ask for a little more than the entry keeps: the label of
  # the record an email is about, a source's own read (`UnionSource.drawer_details/1`).
  defp with_details(nil), do: nil
  defp with_details(entry), do: %{entry | details: UnionSource.drawer_details(entry)}

  defp found(entries, id) do
    Enum.find(entries, &(&1.id == id)) ||
      Enum.find(entries, &same_record?(&1, id))
  end

  # Same branch prefix (`pt-`, `oban-`…) and the same record named right after it.
  defp same_record?(%{id: other, source_id: source_id}, id) when is_binary(source_id) do
    [prefix | _rest] = String.split(id, "-", parts: 2)

    String.starts_with?(other, prefix <> "-") and
      String.starts_with?(id, prefix <> "-" <> source_id)
  end

  defp same_record?(_entry, _id), do: false

  defp read_page(query, actor, scope, module) do
    filters = normalize_filters(Ash.Query.get_argument(query, :gervaz_filters))
    limit = query.limit || @default_limit
    offset = query.offset
    days? = module == __MODULE__

    opts =
      Map.merge(
        %{
          kind: Map.get(filters, :kind),
          severity: Map.get(filters, :severity),
          finished: Map.get(filters, :finished),
          owner: Map.get(filters, :owner),
          resource: Map.get(filters, :resource),
          search: Map.get(filters, :search)
        },
        scope
      )

    # Read one row BEFORE the window too: it is what tells the first row of page 2 whether it really
    # opens a new day, or is just more of the day page 1 ended on. Without it every `load_more` would
    # repeat the heading mid-list. It is dropped again before the page is returned.
    lead = if days?, do: min(offset, 1), else: 0

    entries =
      opts
      |> Map.merge(%{limit: limit + lead, offset: offset - lead})
      |> Query.page()
      |> resolve_labels(actor)

    entries = if days?, do: mark_days(entries, Query.day_counts(opts)), else: entries

    {:ok,
     entries
     |> Enum.drop(lead)
     |> Enum.map(&from_entry(&1, module))}
  end

  # The log reads as one day-grouped stream, but the rows render through a LiveView stream — which
  # never hands a row its predecessor. The page IS ordered here, so each entry is told whether it
  # opens a new day, and the opener carries that day's total; the template draws the heading off both.
  defp mark_days(entries, day_counts) do
    entries
    |> Enum.map_reduce(nil, fn entry, previous_day ->
      day = entry.inserted_at && TimeZones.day(entry.inserted_at)
      opens? = day != previous_day

      entry =
        entry
        |> Map.put(:first_of_day?, opens?)
        |> Map.put(:day_count, (opens? && Map.get(day_counts, day, 0)) || 0)

      {entry, day}
    end)
    |> elem(0)
  end

  @doc """
  How many entries the table's current view matches — the total behind "20 of 10,000+ shown", scoped
  to the viewer and narrowed by whatever filters are active, a master's Site filter included; another
  site's id from a site's admin counts nothing, as the read answers nothing. Called from the
  `on_load` hook, which is where gervaz's filter state lives.
  """
  @spec total(map()) :: non_neg_integer()
  def total(state) do
    picked = normalize_filters(state.filter_values)

    case viewer(state.current_user, Map.take(picked, [:site_id])) do
      :nothing -> 0
      {:viewer, site_id, resources} -> count(state, site_id, resources)
    end
  end

  defp count(state, site_id, resources) do
    filters = normalize_filters(state.filter_values || %{})

    Query.total(%{
      site_id: site_id,
      kind: Map.get(filters, :kind),
      severity: Map.get(filters, :severity),
      finished: Map.get(filters, :finished),
      owner: Map.get(filters, :owner),
      resource: Map.get(filters, :resource),
      search: Map.get(filters, :search),
      resources: resources
    })
  end

  @doc """
  The log's KPI totals for `viewer` — `%{total:, info:, warn:, error:, skipped:}` over the sites and
  the areas it may see (`MishkaCmsCore.Activity.Query.counts/1`); a skipped job counts under
  `skipped`, not `error`. All zero for no viewer.
  """
  @spec counts(map() | nil) :: %{
          total: non_neg_integer(),
          info: non_neg_integer(),
          warn: non_neg_integer(),
          error: non_neg_integer(),
          skipped: non_neg_integer()
        }
  def counts(viewer) do
    case Helpers.reach(viewer) do
      :nothing ->
        %{total: 0, info: 0, warn: 0, error: 0, skipped: 0}

      reach ->
        Query.counts(%{site_id: scope_site_id(reach), resources: Helpers.resources_for(viewer)})
    end
  end

  # `MishkaCmsCore.Activity.Query` reads a `nil` site as every site, which is a master's reach alone;
  # a viewer that reaches nothing never gets this far.
  defp scope_site_id(:everything), do: nil
  defp scope_site_id({:site, site_id}), do: site_id

  # Label every actor and site on the page in a fixed number of reads, as the viewer may see them.
  defp resolve_labels(entries, viewer) do
    actors = entries |> distinct_ids(:user_id) |> Helpers.actor_labels(viewer)
    sites = entries |> distinct_ids(:site_id) |> Query.site_names()

    Enum.map(entries, fn entry ->
      entry
      |> Map.put(:actor_label, Helpers.actor_label(actors, entry.user_id))
      |> Map.put(:site_label, entry[:site_label] || site_label(entry.site_id, sites))
    end)
  end

  defp distinct_ids(entries, key),
    do: entries |> Enum.map(&Map.get(&1, key)) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  defp normalize_filters(nil), do: normalize_filters(%{})

  defp normalize_filters(map) when is_map(map),
    do: %{
      severity: allowed(filter_value(map, :severity), ~w(info warn error skipped)),
      finished: allowed(filter_value(map, :finished), ~w(show)) || "hide",
      kind: allowed(filter_value(map, :kind), ~w(content job email)),
      owner: owner(filter_value(map, :owner)),
      site_id: site_id(filter_value(map, :site_id)),
      resource: filter_value(map, :resource),
      search: filter_value(map, :search)
    }

  defp filter_value(map, key),
    do: blank_to_nil(Map.get(map, key) || Map.get(map, to_string(key)))

  defp blank_to_nil(v) when v in [nil, "", "all"], do: nil
  defp blank_to_nil(v), do: to_string(v)

  # Coerce a URL-supplied filter value to its known enum (or nil). The gervaz
  # :select `options` are UI-only — UrlSync passes the raw value through — so this
  # is the boundary that stops an out-of-enum value (e.g. ?…severity=evil) from ever
  # reaching the SQL clause builders.
  defp allowed(value, set), do: if(value in set, do: value, else: nil)

  defp site_id(value) do
    case Ash.Type.UUID.cast_input(value, []) do
      {:ok, site_id} -> site_id
      _no_id -> nil
    end
  end

  defp owner(nil), do: nil
  defp owner(value), do: allowed(value, Enum.map(ObanSource.owners(), & &1.id))

  # One actor's label for a live insert, through the same resolver as a page.
  @doc false
  def actor_name(user_id, viewer),
    do: [user_id] |> Helpers.actor_labels(viewer) |> Helpers.actor_label(user_id)

  @doc false
  def site_name(nil), do: dgettext("mishka_gervaz", "Global")
  def site_name(site_id), do: site_label(site_id, Query.site_names([site_id]))

  defp site_label(nil, _sites), do: dgettext("mishka_gervaz", "Global")

  defp site_label(site_id, sites),
    do: Map.get(sites, site_id) || String.slice(site_id, 0, 8) <> "…"
end
