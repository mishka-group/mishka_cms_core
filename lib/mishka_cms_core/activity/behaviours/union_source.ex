# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.Behaviours.UnionSource do
  @moduledoc """
  A table of an extension's own merged into the activity log, as one more branch of the `UNION ALL`
  `MishkaCmsCore.Activity.Query` runs.

  The core's branches read what every installation has: AshPaperTrail versions, AshEvents logs, the
  runtime drafts and Oban jobs. A record that is none of those — the visual editor's history is the
  first — would never reach the log, so its owner contributes the branch. It registers on
  `activity:sources`, a collect event, through `MishkaCmsCore.ProviderRegistry`:

      use MishkaCmsCore.ProviderRegistry, event: "activity:sources", priority: 50
      @behaviour MishkaCmsCore.Activity.Behaviours.UnionSource

  With no source registered the log is the core's branches alone.

  ## The branch

  `union_branch/1` answers `{sql, params}` for one read, or `nil` when the read cannot reach any of
  its rows (a `warn` read of a table that only ever holds information, say), so its table is not
  scanned to return nothing. `sql` is one parenthesised `(SELECT … LIMIT $1)` selecting, in this
  order and with these types, the columns every branch selects:

      source text      -- the source's id/0, which is how its rows find entry_from_row/1 again
      resource text    -- the module name an entry is filed under ("Elixir.MishkaCmsCore.Runtime.Page")
      action text, source_id text, event_id text, site_id text, user_id text,
      inserted_at timestamp, payload jsonb

  It filters and orders itself, newest first, and caps itself at `$1`, so the merged top of the log
  is the top of each branch. The read's filters arrive as the shared positional parameters, which
  `MishkaCmsCore.Activity.Query`'s public clause builders write: `$1` the cap, `$4` the resource
  (`resource_clause/1`), `$5` the search (`search_clause/1`) and `$6` the tenant's site
  (`version_site_clause/2`, only when `site_id` is set); `shown_clause/2` and
  `content_severity_clause/2` narrow it by the viewer's resources and the read's severity.

  A value of the source's own is a parameter too, never text written into the SQL: `params` lists
  them, and the first is `$` followed by `first_param`, the next `first_param + 1`, and so on. Each
  is cast where it is used (`$7::text`), because Postgres must infer every parameter's type.

  ## Searching the sentence

  The search is matched in SQL, against the expressions the branch hands `search_clause/1`: a
  number, a title, a name. The sentence an entry reads as is built by `entry_from_row/1`, after the
  read, so a word of it ("published", "refunded") is in no column and finds nothing. A source that
  names its sentences in `sentences/0` gets them searched too: the read's `search_actions` are the
  actions whose words hold the search, and `MishkaCmsCore.Activity.Query.search_clause/3` keeps
  their rows beside the ones its expressions match:

      def sentences do
        [{"paid", gettext("Order paid")}, {"refunded", gettext("Order refunded")}]
      end

      # in the branch
      Query.search_clause(["o.number::text"], "o.kind", read.search_actions)

  An action is a plain name (letters, digits and `_`); any other is left out of the SQL.

  ## Its resources in the Resource filter

  The log's Resource filter lists the resources the core's branches discover. A source whose rows
  are filed under resources of its own names them in `resources/0`, as `{label, module_string}`,
  and they join the filter under their extension's group (`MishkaCmsCore.Activity.Query.resource_options/0`):

      def resources, do: [{"Order", "Elixir.MyShop.Order"}]

  Filing a row under a real resource module also decides who sees it: an admin who is not a full
  dashboard admin sees the rows of the resources whose areas their own policies ask for
  (`MishkaCmsCore.Activity.Helpers.resources_for/1`, the `shown` of the read).

  ## A link to the record

  An entry may carry `link`, a path of the same site (`"/admin/dashboard/shop/orders/1"`): the log
  draws its message as a link to it. Anything that is not a local path is dropped
  (`MishkaCmsCore.Activity.Helpers.local_path/1`), so a row can never send an admin to another host.

  ## One record's story

  A record's page shows the log of that record alone (`MishkaCmsCore.Activity.RecordEntry`): the
  read carries `about_id` (the record's uuid), maybe `about_resource` (its module, a hint), maybe
  `recipient` (an address) and, when one entry is read again for its drawer, `until` (no row newer
  than it). A source that narrows its branch by them says so with `scoped?/0`, and narrows with
  `MishkaCmsCore.Activity.Query.scope_clause/2`, which binds them as the read's parameters; a source
  that does not is left out of such a read. A scoped read may also show what the plain log leaves
  out, such as each download of an order: the branch knows it is scoped when `about_id` is set.

      def scoped?, do: true

      # in the branch
      Query.scope_clause(read, record: "o.id", at: "o.inserted_at")

  ## The drawer of an entry

  An entry opens a drawer with all it keeps. A source may draw the drawer of its own entries with
  `drawer/1`: a spec of its head, its chips, its sections (rows, a dotted list with times, a tinted
  note, a block of code) and its buttons, which
  `MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer` documents and draws in the admin's look.
  The spec is built from the entry, so drawing it reads nothing.

  The drawer's read of one entry (`MishkaCmsCore.Activity.ActivityEntry.find/4`, which runs once as
  the drawer opens, never for a page of rows) may ask for a little more and puts it in the entry's
  `details`, which `drawer/1` then reads:

    * `drawer_details/1`: a source's own read for one of its entries (an order's other steps), one
      small query at most;
    * `about_label/2`: the label and the page of a record of its own an email is about
      (`{"Order MS-1020", "/admin/dashboard/shop/orders/…"}`), which the email's drawer shows and
      opens. Only the source that names the record's resource in `resources/0` is asked, so an
      email's drawer reads one row at most.

  A source may add buttons to the foot of any entry's drawer with `entry_links/1`
  (`[{label, path}]`, local paths only), for its own entries and for the core's emails it sent: the
  store's "Edit this message" beside an email of the store. `purpose_label/1` names the purpose of an
  email it sends (`"file_seller_receipt"` → "Receipt"), which the core's email entries read as.

  ## Its jobs in words

  The core's job entries read as the worker's name in words ("Customer: provider name" for
  `MyShop.Customer.ProviderNameWorker`). A source whose extension runs jobs of its own may say what
  each does in plain words with `job_label/1`, which the log asks first:

      def job_label("MyShop.Customer.ProviderNameWorker"),
        do: gettext("Customer names sent to the provider")
      def job_label(_worker), do: nil

  ## An event log of its own

  The core reads every `AshEvents.EventLog` it discovers as one more branch, with one sentence for
  any event ("Order updated"). An extension that wants its events told in its own words (its
  record's number, the amount, the reason) reads its event log in its own branch and names it in
  `event_logs/0`, so the core's branch leaves it out and no event is listed twice.

  ONE BROKEN BRANCH EMPTIES THE WHOLE LOG. The read is one query, so SQL that Postgres refuses fails
  every source with it, and the log answers "no matching events" (the failure is logged). A branch
  that raises or answers anything but `{sql, params}` is left out of the read on its own.

  ## New rows while the log is open

  The open Activity page reads the core's records live, but it cannot know when a source's table
  gains a row. A source tells it with `changed/1`, after the row is written, with the site the row
  belongs to (`nil` for a row of no site):

      MishkaCmsCore.Activity.Behaviours.UnionSource.changed(order.site_id)

  Every open log that may show that site's rows (its own site's, and every master's) reads its first
  page and its counts again, once for the changes that arrive together, so a burst of rows written in
  one go costs one read. The log keeps its filters, and a row the viewer may not see stays out, as
  on any read. The message is `{:activity_changed, site_id}` on `topic/1`; a page of its own may
  `subscribe/1` to it too.
  """

  alias MishkaCmsCore.Activity.Behaviours.Source
  alias MishkaCmsCore.Activity.Helpers
  alias MishkaCmsCore.ProviderRegistry

  @event "activity:sources"
  @topic "activity:changed"

  @typedoc """
  The read a branch is asked for. `site_id` is the one site read, `nil` for every site (a master);
  `severity` is `"info"`, `"warn"`, `"error"` or `nil`; `shown` is `:all` or the module strings
  the viewer may see; `first_param` is the position of the source's first own parameter;
  `search_actions` the actions whose sentence holds the words searched for (`search_actions/2`),
  `[]` when nothing is searched for or the source names no sentences; `about_id`, `about_resource`,
  `recipient` and `until` one record's story (see "One record's story"), `nil` when not set, and
  `positions` where `MishkaCmsCore.Activity.Query.scope_clause/2` finds their parameters.
  """
  @type read :: %{
          site_id: String.t() | nil,
          severity: String.t() | nil,
          shown: :all | [String.t()],
          first_param: pos_integer(),
          search_actions: [String.t()],
          about_id: String.t() | nil,
          about_resource: String.t() | nil,
          recipient: String.t() | nil,
          until: String.t() | nil,
          positions: map()
        }

  @doc "The value the branch writes in the `source` column: unique, and none of the core's own."
  @callback id() :: String.t()

  @doc "The branch for one read and its own parameters, or `nil` when the read reaches none of it."
  @callback union_branch(read()) :: {String.t(), [term()]} | nil

  @doc "One row the branch produced, as an entry of the log."
  @callback entry_from_row(map()) :: Source.entry()

  @doc "The resources its rows are filed under, as `{label, module_string}`, for the Resource filter."
  @callback resources() :: [{String.t(), String.t()}]

  @doc """
  The words each action's message says, as `{action, words}`: the value the branch's `action` column
  holds and its sentence without the record's own values, in the viewer's language (a `gettext`
  call), so a search for a word of the sentence finds the rows (see "Searching the sentence").
  """
  @callback sentences() :: [{String.t(), String.t()}]

  @doc "Whether the branch narrows itself by a read's `about_id`, `recipient` and `until`."
  @callback scoped?() :: boolean()

  @doc "The words an email of its own (`MishkaCmsCore.Mail.deliver/2` `purpose`) reads as, or `nil`."
  @callback purpose_label(String.t()) :: String.t() | nil

  @doc """
  How a job of its own reads in the log, for its `worker` as Oban stores it
  (`"MyShop.Order.ReminderWorker"`), in the viewer's language (a `gettext` call); `nil` for a worker
  it does not name (see "Its jobs in words").
  """
  @callback job_label(String.t()) :: String.t() | nil

  @doc "The buttons the drawer of `entry` ends with, as `{label, local_path}`; `[]` for none."
  @callback entry_links(map()) :: [{String.t(), String.t()}]

  @doc """
  The drawer the source draws for one of its own entries, as a spec built from the entry and its
  `details` (`MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer`: `:title`, `:sub`, `:icon`,
  `:tone`, `:chips`, `:sections`, `:actions`); a key it leaves out keeps the default.
  """
  @callback drawer(map()) :: map()

  @doc """
  What the drawer of one of its entries needs beyond the entry, read once as the drawer opens (one
  small query at most), or `nil`: the entry's `details`.
  """
  @callback drawer_details(map()) :: map() | nil

  @doc """
  The label and the admin page of the record `id` of `resource` (a module string the source names
  in `resources/0`), as `{label, local_path}`, or `nil`: what an email about it shows and opens.
  """
  @callback about_label(String.t(), String.t()) :: {String.t(), String.t() | nil} | nil

  @doc """
  The `AshEvents.EventLog` resources the source reads itself (see "An event log of its own"), which
  the core's event branch then leaves out.
  """
  @callback event_logs() :: [module()]

  @optional_callbacks resources: 0,
                      sentences: 0,
                      scoped?: 0,
                      purpose_label: 1,
                      job_label: 1,
                      entry_links: 1,
                      drawer: 1,
                      drawer_details: 1,
                      about_label: 2,
                      event_logs: 0

  @doc "The event a union source registers on."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  The `MishkaCmsCore.PubSub` topic a log of `site_id`'s rows hears `{:activity_changed, site_id}` on;
  `nil` is every site's, the one a master's log hears.
  """
  @spec topic(String.t() | nil) :: String.t()
  def topic(nil), do: @topic
  def topic(site_id) when is_binary(site_id), do: @topic <> ":" <> site_id

  @doc """
  Subscribes the calling process to the topic of what `viewer` may see: every site's for a master,
  its own site's for a site user, and none for anyone else
  (`MishkaCmsCore.Activity.Helpers.reach/1`).
  """
  @spec subscribe(map() | nil) :: :ok | {:error, term()}
  def subscribe(viewer) do
    case Helpers.reach(viewer) do
      :everything -> Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic(nil))
      {:site, site_id} -> Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic(site_id))
      :nothing -> :ok
    end
  end

  @doc """
  Tells every open activity log that may show `site_id`'s rows that a source wrote new ones: the
  logs of that site and every master's log. Call it after the row is written (see "New rows while
  the log is open"); `nil` is a row of no site, which only a master's log shows.
  """
  @spec changed(String.t() | nil) :: :ok
  def changed(site_id) when is_binary(site_id) or is_nil(site_id) do
    for topic <- Enum.uniq([topic(site_id), topic(nil)]),
        do: Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic, {:activity_changed, site_id})

    :ok
  end

  @doc """
  The actions of `source` whose sentence (`sentences/0`) holds `search`, ignoring case and the
  spaces around it: the read's `search_actions`. `[]` for no search, a blank one, or a source that
  names no sentences.
  """
  @spec search_actions(module(), String.t() | nil) :: [String.t()]
  def search_actions(source, search) when is_binary(search) do
    with term when term != "" <- search |> String.trim() |> String.downcase(),
         true <- function_exported?(source, :sentences, 0) do
      for {action, words} <- List.wrap(source.sentences()),
          is_binary(action) and is_binary(words),
          String.contains?(String.downcase(words), term),
          uniq: true,
          do: action
    else
      _no_search -> []
    end
  end

  def search_actions(_source, _search), do: []

  @doc "Whether `source` narrows itself by a scoped read (`scoped?/0`)."
  @spec scoped?(module()) :: boolean()
  def scoped?(source), do: function_exported?(source, :scoped?, 0) and source.scoped?() == true

  @doc """
  The words the first installed source gives an email's `purpose` (`purpose_label/1`), or `nil`
  when none names it.
  """
  @spec purpose_label(String.t() | nil, [module()]) :: String.t() | nil
  def purpose_label(purpose, sources \\ all())

  def purpose_label(purpose, sources) when is_binary(purpose),
    do: Enum.find_value(sources, &source_purpose(&1, purpose))

  def purpose_label(_purpose, _sources), do: nil

  defp source_purpose(source, purpose) do
    case function_exported?(source, :purpose_label, 1) && source.purpose_label(purpose) do
      label when is_binary(label) -> label
      _none -> nil
    end
  end

  @doc """
  The words the first installed source gives a job's `worker` (`job_label/1`), or `nil` when none
  names it.
  """
  @spec job_label(String.t() | nil, [module()]) :: String.t() | nil
  def job_label(worker, sources \\ all())

  def job_label(worker, sources) when is_binary(worker),
    do: Enum.find_value(sources, &source_job_label(&1, worker))

  def job_label(_worker, _sources), do: nil

  defp source_job_label(source, worker) do
    case function_exported?(source, :job_label, 1) && source.job_label(worker) do
      label when is_binary(label) and label != "" -> label
      _none -> nil
    end
  end

  @doc """
  The buttons of `entry`'s drawer every installed source gives (`entry_links/1`), as `{label, path}`,
  each path a local one (`MishkaCmsCore.Activity.Helpers.local_path/1`).
  """
  @spec entry_links(map(), [module()]) :: [{String.t(), String.t()}]
  def entry_links(entry, sources \\ all()) do
    for source <- sources,
        function_exported?(source, :entry_links, 1),
        {label, path} <- List.wrap(source.entry_links(entry)),
        is_binary(label),
        path = Helpers.local_path(path),
        do: {label, path}
  end

  @doc """
  The drawer `source` draws for `entry` (`drawer/1`), or `%{}` when it draws none or answers
  anything but a map.
  """
  @spec drawer(module(), map()) :: map()
  def drawer(source, entry) do
    case function_exported?(source, :drawer, 1) && source.drawer(entry) do
      %{} = spec -> spec
      _none -> %{}
    end
  end

  @doc """
  What the drawer of `entry` needs beyond the entry, read once as the drawer opens: for an email
  about a record, `%{about: {label, path}}` from the source that names the record's resource
  (`about_label/2`); for a source's own entry, its `drawer_details/1`. `nil` when there is nothing to
  read, and then nothing is read.
  """
  @spec drawer_details(map(), [module()]) :: map() | nil
  def drawer_details(entry, sources \\ all())

  def drawer_details(
        %{source: "mail", payload: %{"about_resource" => resource, "about_id" => id}},
        sources
      )
      when is_binary(resource) and is_binary(id) do
    case about_label(resource, id, sources) do
      {label, path} when is_binary(label) -> %{about: {label, Helpers.local_path(path)}}
      _none -> nil
    end
  end

  def drawer_details(%{source: source} = entry, sources) when is_binary(source) do
    with union when is_atom(union) and not is_nil(union) <-
           Enum.find(sources, &(&1.id() == source)),
         true <- function_exported?(union, :drawer_details, 1),
         %{} = details <- union.drawer_details(entry) do
      details
    else
      _none -> nil
    end
  end

  def drawer_details(_entry, _sources), do: nil

  @doc """
  The label and page of the record `id` of `resource` from the one installed source that names
  `resource` in `resources/0` and answers `about_label/2`; `nil` when none does.
  """
  @spec about_label(String.t(), String.t(), [module()]) :: {String.t(), String.t() | nil} | nil
  def about_label(resource, id, sources \\ all()) do
    owner =
      Enum.find(sources, fn source ->
        function_exported?(source, :about_label, 2) and
          Enum.any?(resources([source]), &(elem(&1, 1) == resource))
      end)

    case owner && owner.about_label(resource, id) do
      {label, path} when is_binary(label) -> {label, path}
      _none -> nil
    end
  end

  @doc "The event logs the installed sources read themselves (`event_logs/0`)."
  @spec event_logs([module()]) :: [module()]
  def event_logs(sources \\ all()) do
    for source <- sources,
        function_exported?(source, :event_logs, 0),
        log <- List.wrap(source.event_logs()),
        is_atom(log),
        uniq: true,
        do: log
  end

  @doc "Every union source installed, the first of each id."
  @spec all() :: [module()]
  def all, do: ProviderRegistry.all(@event, __MODULE__)

  @doc """
  The resources every installed source files its rows under (`resources/0`), as
  `{label, module_string}`; a source that names none, or answers anything else, adds nothing.
  """
  @spec resources([module()]) :: [{String.t(), String.t()}]
  def resources(sources \\ all()) do
    for source <- sources,
        function_exported?(source, :resources, 0),
        {label, module} <- List.wrap(source.resources()),
        is_binary(label) and is_binary(module),
        do: {label, module}
  end
end
