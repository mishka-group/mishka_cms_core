# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.ActivityUnionProbe do
  @moduledoc """
  Test plugin for `activity:sources`: a union source with no table of its own, whose branch is one
  shared row carrying a parameter of its own, so a test can see a plugin's rows reach the log
  through the core's filters and its own values arrive bound, not written into the SQL. Its row
  links to a page of the site, and it names one resource of its own for the Resource filter. Its
  sentence is searchable (`sentences/0`), beside one action that is no plain name and must never
  reach the SQL, and it names one job worker in words (`job_label/1`).
  """
  use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50

  @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  alias MishkaCmsCore.Activity.Query

  @said "said through a parameter"
  @resource "'Elixir.MishkaCmsCore.Runtime.Page'"

  @link "/admin/dashboard/runtime/pages"

  @doc "Where the probe's one row links to."
  @spec link() :: String.t()
  def link, do: @link

  @doc "What the probe's one row says."
  @spec said() :: String.t()
  def said, do: @said

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def id, do: "probe"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def union_branch(%{site_id: site_id, severity: severity, shown: shown, first_param: n} = read) do
    sql = """
    (SELECT 'probe' AS source, #{@resource} AS resource, 'update' AS action,
            NULL::text AS source_id, 'probe-row' AS event_id, site_id::text AS site_id,
            NULL::text AS user_id, (now() AT TIME ZONE 'utc') AS inserted_at,
            jsonb_build_object('said', $#{n}::text) AS payload
       FROM (SELECT NULL::uuid AS site_id) probe
      WHERE TRUE#{Query.version_site_clause(site_id, true)}#{Query.content_severity_clause(severity, "'update'")}#{Query.resource_clause(@resource)}#{Query.shown_clause(@resource, shown)}#{Query.search_clause(["$#{n}::text"], "'update'", read.search_actions)}
      LIMIT $1)\
    """

    {sql, [@said]}
  end

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def sentences, do: [{"update", "Probe record updated"}, {"not a name'--", "updated"}]

  @doc "The worker of a job the probe names in words (`job_label/1`)."
  @spec worker() :: String.t()
  def worker, do: "MishkaCmsCore.Test.ProbeRecord.SweepWorker"

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def job_label("MishkaCmsCore.Test.ProbeRecord.SweepWorker"), do: "Probe records swept"
  def job_label(_worker), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def resources, do: [{"Probe record", "Elixir.MishkaCmsCore.Test.ProbeRecord"}]

  @doc "The page an email about a probe record opens."
  @spec record_path() :: String.t()
  def record_path, do: "/admin/dashboard/runtime/pages"

  # One small read each, as a real source's would be, so a test counts them.
  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def about_label("Elixir.MishkaCmsCore.Test.ProbeRecord", id) do
    %{rows: [[short]]} = MishkaCmsCore.Repo.query!("SELECT left($1::text, 8)", [id])
    {"Probe record " <> short, record_path()}
  end

  def about_label(_resource, _id), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def drawer_details(%{source: "probe"}) do
    %{rows: [[said]]} = MishkaCmsCore.Repo.query!("SELECT 'read once'::text", [])
    %{said: said}
  end

  def drawer_details(_entry), do: nil

  @impl MishkaCmsCore.Activity.Behaviours.UnionSource
  def entry_from_row(row) do
    %{
      id: "probe-#{row["event_id"]}",
      resource_label: "Probe",
      badge_label: "PROBE",
      badge_tone: nil,
      action: :update,
      severity: :info,
      tone: :updated,
      inserted_at: MishkaCmsCore.Activity.Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      message: row["payload"]["said"],
      link: @link
    }
  end
end
