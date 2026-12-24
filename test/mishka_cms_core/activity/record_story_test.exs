# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.RecordStoryTest do
  @moduledoc """
  The emails the CMS sent are part of the activity log, and one record's story is the same log
  narrowed to that record: the mail branch, the scope of a read (`about_id`, `recipient`, `until`),
  the entry the drawer reads again by its id, `MishkaCmsCore.Activity.RecordEntry` and how long an
  email about a record is kept.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory

  @repo Application.compile_env!(:mishka_cms_core, :repo)

  alias MishkaCmsCore.Activity.{ActivityEntry, Query, RecordEntry}
  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Mail
  alias MishkaCmsCore.Mail.Delivery
  alias MishkaCmsCore.Test.Plugins.ActivityUnionProbe
  alias MishkaCmsCoreWeb.Live.Admin.Components.ActivityDrawer
  alias MishkaInstaller.Event.{Event, EventHandler}

  defp delivery!(site_id, attrs) do
    Delivery
    |> Ash.Changeset.for_create(
      :record,
      Map.merge(%{site_id: site_id, purpose: "welcome", recipient: "ada@example.com"}, attrs),
      authorize?: false,
      tenant: site_id
    )
    |> Ash.create!(authorize?: false)
  end

  defp about_user(user), do: %{about_resource: to_string(user.__struct__), about_id: user.id}

  defp mails(opts), do: opts |> Map.put(:kind, "email") |> Query.page()

  # Only this process's queries: a telemetry handler hears every process's.
  defp sql_of(fun) do
    handler = "record-story-sql-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach(
      handler,
      [:mishka_cms_core, :repo, :query],
      fn _event, _measurements, %{query: sql}, _config ->
        if self() == test, do: send(test, {:sql, handler, sql})
      end,
      nil
    )

    result = fun.()
    :telemetry.detach(handler)
    {result, collect(handler, [])}
  end

  defp collect(handler, sqls) do
    receive do
      {:sql, ^handler, sql} -> collect(handler, [sql | sqls])
    after
      0 -> Enum.reverse(sqls)
    end
  end

  # Making a user sends its confirmation email; each test starts from an empty mail log.
  setup do
    site = create_site!()
    user = create_user!(site_id: site.id)
    @repo.query!("DELETE FROM cms_mail_deliveries")
    %{site: site, user: user}
  end

  describe "the mail branch" do
    test "an email is an entry of kind email, its severity how it went", %{site: site} do
      sent = delivery!(site.id, %{status: :sent, subject: "Welcome"})
      failed = delivery!(site.id, %{status: :failed, error: "refused"})
      none = delivery!(site.id, %{status: :not_configured})

      entries = mails(%{site_id: site.id})
      by_id = Map.new(entries, &{&1.id, &1})

      assert %{severity: :info, action: :sent} = by_id["mail-#{sent.id}"]
      assert %{severity: :error, action: :failed} = by_id["mail-#{failed.id}"]
      assert %{severity: :warn, action: :not_configured} = by_id["mail-#{none.id}"]
      assert by_id["mail-#{sent.id}"].message =~ "ada@example.com"

      assert [%{id: id}] = mails(%{site_id: site.id, severity: "error"})
      assert id == "mail-#{failed.id}"
    end

    test "an email an admin's action sent names them, one the system sent names nobody", %{
      site: site,
      user: user
    } do
      email = Mail.email(site.id, to: "ada@example.com", subject: "Refund", text: "Done")

      {:ok, _refund} = Mail.deliver(email, site_id: site.id, purpose: "refund", actor: user)
      {:ok, _reminder} = Mail.deliver(email, site_id: site.id, purpose: "reminder")

      by_purpose = Map.new(mails(%{site_id: site.id}), &{&1.payload["purpose"], &1})

      assert by_purpose["refund"].user_id == user.id
      assert by_purpose["reminder"].user_id == nil

      assert {:ok, [%ActivityEntry{user_id: user_id}]} =
               by_purpose["refund"]
               |> ActivityEntry.from_entry()
               |> Map.fetch!(:id)
               |> ActivityEntry.find(%{site_id: site.id, resources: :all})

      assert user_id == user.id
    end

    test "its facts are what the log keeps, never a body", %{site: site} do
      delivery!(site.id, %{status: :sent, subject: "Welcome", provider: "resend"})

      [entry] = mails(%{site_id: site.id})
      record = ActivityEntry.from_entry(entry)
      labels = Enum.map(record.facts, &elem(&1, 0))

      assert record.kind == :email
      assert "To" in labels and "Subject" in labels and "Provider" in labels
      refute Enum.any?(record.facts, fn {_label, value} -> value =~ "<p>" end)
    end

    test "a master's email names the master site, and is not read by that site's admins" do
      head = create_site!(name: "head", host: "head.test", master: true)
      delivery!(nil, %{status: :sent, recipient: "boss@example.com"})

      assert [%{site_id: nil, site_label: label}] = mails(%{site_id: nil})
      assert String.replace(label, ["\u2068", "\u2069"], "") == "head (masters)"
      assert [] = mails(%{site_id: head.id})
    end

    test "another site's email is not read by a site", %{site: site} do
      other = create_site!(name: "other", host: "other.test")
      delivery!(other.id, %{status: :sent})

      assert mails(%{site_id: site.id}) == []
    end

    test "an email about a record is shown to the viewers of its area, one about nothing to the settings'",
         %{site: site, user: user} do
      delivery!(site.id, Map.merge(%{status: :sent}, about_user(user)))
      delivery!(site.id, %{status: :sent, recipient: "nobody@example.com"})

      user_module = to_string(user.__struct__)

      assert [%{source_id: id}] = mails(%{site_id: site.id, resources: [user_module]})
      assert id == user.id

      assert [%{payload: %{"recipient" => "nobody@example.com"}}] =
               mails(%{site_id: site.id, resources: ["Elixir.MishkaCmsCore.Mail.Delivery"]})

      assert mails(%{site_id: site.id, resources: []}) == []
    end

    test "the whole log is still one query", %{site: site} do
      delivery!(site.id, %{status: :sent})

      {_entries, sqls} = sql_of(fn -> Query.page(%{site_id: site.id}) end)

      assert [sql] = Enum.filter(sqls, &(&1 =~ "UNION ALL"))
      assert sql =~ "cms_mail_deliveries"
    end
  end

  describe "one record's story" do
    test "about_id keeps the record's own rows: its versions and the emails about it",
         %{site: site, user: user} do
      component = create_component!(site_id: site.id, active: true)
      other = create_component!(site_id: site.id, active: true)
      delivery!(site.id, Map.merge(%{status: :sent}, about_user(user)))

      ids =
        %{site_id: site.id, about_id: component.id} |> Query.page() |> Enum.map(& &1.source_id)

      assert ids != []
      assert Enum.all?(ids, &(&1 == component.id))
      refute other.id in ids

      assert [%{source_id: user_id}] =
               Query.page(%{site_id: site.id, about_id: user.id})
               |> Enum.filter(&String.starts_with?(&1.id, "mail-"))

      assert user_id == user.id
    end

    test "a record id that is no uuid reaches nothing", %{site: site} do
      create_component!(site_id: site.id, active: true)
      assert Query.page(%{site_id: site.id, about_id: "not-a-uuid"}) == []
      assert Query.total(%{site_id: site.id, about_id: "'; DROP TABLE users; --"}) == 0
    end

    test "recipient keeps the emails sent to that address alone", %{site: site} do
      delivery!(site.id, %{status: :sent, recipient: "ada@example.com"})
      delivery!(site.id, %{status: :sent, recipient: "bob@example.com"})
      create_component!(site_id: site.id, active: true)

      assert [%{payload: %{"recipient" => "ada@example.com"}}] =
               Query.page(%{site_id: site.id, recipient: "ada@example.com"})
    end

    test "a branch may name the record by any of several columns" do
      read = %{positions: %{about_id: "$7"}}

      assert Query.scope_clause(read, record: ["e.record_id", "e.about_id"]) ==
               " AND (e.record_id = $7::text::uuid OR e.about_id = $7::text::uuid)"

      assert Query.scope_clause(%{positions: %{}}, record: ["e.record_id"]) == ""
    end

    test "the values are bound as parameters, never written into the query", %{site: site} do
      {_entries, sqls} =
        sql_of(fn -> Query.page(%{site_id: site.id, recipient: "x'or'1'='1@example.com"}) end)

      refute Enum.any?(sqls, &(&1 =~ "x'or'1'='1"))
    end
  end

  describe "the drawer" do
    defp register_probe! do
      {:ok, _} =
        Event.write(%{
          name: ActivityUnionProbe,
          event: "activity:sources",
          extension: :mishka_installer,
          status: :started
        })

      :ok = EventHandler.do_compile("activity:sources", :start, false)
      on_exit(fn -> Event.unregister(:name, ActivityUnionProbe, false) end)
    end

    defp section(spec, title), do: Enum.find(spec.sections, &(&1[:title] == title))

    test "an email's drawer: its chips, who it went to, how it went, its provider and no body, from the entry alone",
         %{site: site} do
      delivery!(site.id, %{
        status: :failed,
        error: "refused",
        subject: "Hi",
        provider: "resend"
      })

      @repo.query!("UPDATE cms_mail_deliveries SET message_id = 're_123'")

      [row] = mails(%{site_id: site.id})
      entry = ActivityEntry.from_entry(row)

      {spec, sqls} = sql_of(fn -> ActivityDrawer.spec(entry) end)
      assert sqls == []

      assert spec.title == "Hi"
      assert spec.tone == :danger
      assert [{:danger, "Failed"}, {:mute, "resend"}, {:mute, "1 try"}] = spec.chips
      assert [%{kind: :note, tone: :danger, note: "refused"} | _rest] = spec.sections

      assert %{rows: [%{label: "Address", value: "ada@example.com", style: :mono} | _]} =
               section(spec, "Sent to")

      assert %{kind: :list, items: [handed, answered]} = section(spec, "How it went")
      assert unmarked(handed.text) == "Handed to resend"
      assert unmarked(handed.sub) == "try 1"
      assert handed.at != ""
      assert unmarked(answered.text) == "Provider answered: refused"
      assert answered.tone == :danger

      assert %{rows: [%{label: "Provider's id", value: "re_123", style: :mono}]} =
               section(spec, "Provider")

      assert %{kind: :note, tone: :mute} = List.last(spec.sections)
      assert spec.actions == []
    end

    test "an email about a record names it and opens it, read once as the drawer opens", %{
      site: site
    } do
      register_probe!()
      record_id = Ecto.UUID.generate()

      delivery!(site.id, %{
        status: :sent,
        about_resource: "Elixir.MishkaCmsCore.Test.ProbeRecord",
        about_id: record_id
      })

      plain = delivery!(site.id, %{status: :sent, recipient: "bob@example.com"})
      entries = Enum.map(mails(%{site_id: site.id}), &ActivityEntry.from_entry/1)
      about = Enum.find(entries, &(&1.source_id == record_id))
      alone = Enum.find(entries, &(&1.source_id == plain.id))
      opts = %{site_id: site.id, resources: :all}

      {{:ok, [_found]}, plain_sqls} = sql_of(fn -> ActivityEntry.find(alone.id, opts) end)
      {{:ok, [found]}, about_sqls} = sql_of(fn -> ActivityEntry.find(about.id, opts) end)

      assert length(about_sqls) == length(plain_sqls) + 1
      label = "Probe record " <> String.slice(record_id, 0, 8)
      assert found.details == %{about: {label, ActivityUnionProbe.record_path()}}

      {spec, sqls} = sql_of(fn -> ActivityDrawer.spec(found) end)
      assert sqls == []

      assert %{label: "About", value: ^label, style: {:link, _path}} =
               Enum.find(section(spec, "Sent to").rows, &(&1.label == "About"))

      assert [%{label: open_label, primary?: true}] = spec.actions
      assert unmarked(open_label) == "Open " <> label
    end

    test "a source's own read for its drawer is one query, and none for an entry of no source" do
      register_probe!()

      {details, sqls} = sql_of(fn -> UnionSource.drawer_details(%{source: "probe"}) end)
      assert details == %{said: "read once"}
      assert [_one] = sqls

      assert {nil, []} = sql_of(fn -> UnionSource.drawer_details(%{source: "version"}) end)
    end

    test "the first keys of a spec draw as sections and buttons" do
      spec = %{
        error: "It broke",
        facts: [{"To", "ada@example.com", :mono}, {"Empty", nil}],
        note: "A caption",
        links: [{"Open it", "/admin/x"}, {"Elsewhere", "https://evil.example"}]
      }

      entry = %{
        source: "probe",
        message: "Line",
        resource_label: "Probe",
        inserted_at: DateTime.utc_now(),
        actor_label: nil,
        action: :update,
        severity: :info,
        badge_label: nil,
        kind: :content,
        link: nil,
        facts: [],
        payload: %{}
      }

      drawn = ActivityDrawer.draw(entry, spec)

      assert [
               %{kind: :note, tone: :danger, note: "It broke"},
               %{kind: :rows, rows: [%{label: "To", style: :mono}]},
               %{kind: :note, tone: :mute, note: "A caption"}
             ] = drawn.sections

      assert [%{label: "Open it", path: "/admin/x", primary?: true}] = drawn.actions
    end

    test "an entry no source draws shows its plain facts, its code in a block and who did it",
         %{site: site} do
      component =
        create_component!(
          site_id: site.id,
          active: true,
          template: "<div>\n  <%= @title %>\n</div>"
        )

      [row | _rest] = Query.page(%{site_id: site.id, about_id: component.id})
      entry = ActivityEntry.from_entry(row)

      assert ActivityDrawer.source_spec(entry) == %{}
      {spec, sqls} = sql_of(fn -> ActivityDrawer.spec(entry) end)
      assert sqls == []

      rows = section(spec, "Details").rows

      refute Enum.any?(rows, fn row ->
               match?({:ok, _}, Ecto.UUID.cast(row.value)) or row.label =~ ~r/(^Id$| id$)/ or
                 String.contains?(row.value, "\n")
             end)

      assert %{kind: :code, code: "<div>" <> _} = section(spec, "Template")
      assert %{rows: [%{label: "Done by"}]} = section(spec, "Who")
      refute section(spec, "Who and when")
    end

    test "the facts leave out ids, moments and secrets, and give code and long text apart" do
      payload = %{
        "site_id" => Ecto.UUID.generate(),
        "id" => "x",
        "owner" => Ecto.UUID.generate(),
        "inserted_at" => "2026-12-01T10:00:00Z",
        "published_at" => "2026-12-01T10:00:00Z",
        "api_token" => "secret",
        "css" => "body { color: red }",
        "note" => String.duplicate("long ", 50),
        "active" => true,
        "priority" => 0
      }

      facts = MishkaCmsCore.Activity.Helpers.facts(payload)
      labels = Enum.map(facts, &elem(&1, 0))

      assert labels == ["Active", "Priority", "Published at"]
      assert {"Active", "Yes"} in facts
      refute {"Published at", "2026-12-01T10:00:00Z"} in facts

      assert [{"Css", "body { color: red }"}, {"Note", _long}] =
               MishkaCmsCore.Activity.Helpers.code_facts(payload)
    end
  end

  describe "the drawer's read" do
    test "finds an entry by its id, as its viewer may see it", %{site: site} do
      delivery = delivery!(site.id, %{status: :sent})
      [entry] = mails(%{site_id: site.id})
      id = ActivityEntry.from_entry(entry).id

      assert id =~ "mail-#{delivery.id}@"

      assert {:ok, [%ActivityEntry{id: ^id}]} =
               ActivityEntry.find(id, %{site_id: site.id, resources: :all})

      other = create_site!(name: "other", host: "other.test")
      assert {:ok, []} = ActivityEntry.find(id, %{site_id: other.id, resources: :all})
      assert {:ok, []} = ActivityEntry.find("mail-#{delivery.id}", %{site_id: site.id})
    end

    test "a line the open page drew from a broadcast opens its row too", %{site: site} do
      component = create_component!(site_id: site.id, active: true)
      [row | _rest] = Query.page(%{site_id: site.id, about_id: component.id})

      heard_at = DateTime.add(DateTime.utc_now(), 2, :second)

      live = %{
        row
        | id: "pt-#{component.id}-create-#{DateTime.to_unix(heard_at)}",
          inserted_at: heard_at
      }

      live = live |> Map.delete(:source) |> ActivityEntry.from_entry()

      assert live.source == "version"
      assert {:ok, [found]} = ActivityEntry.find(live.id, %{site_id: site.id, resources: :all})
      assert found.source_id == component.id
    end

    test "Ash.get reads one line of the Activity page", %{site: site} do
      delivery!(site.id, %{status: :failed, error: "refused"})
      [entry] = mails(%{site_id: site.id})
      id = ActivityEntry.from_entry(entry).id
      master = create_user_with_permissions!(["admin:dashboard:*"])

      assert {:ok, %ActivityEntry{id: ^id, severity: :error}} =
               Ash.get(ActivityEntry, id, actor: master)
    end
  end

  describe "RecordEntry" do
    defp story(actor, path) do
      RecordEntry
      |> Ash.Query.do_filter(path)
      |> Ash.read!(actor: actor, page: [offset: 0, limit: 10])
    end

    test "a master reads one record's story in the record's site", %{site: site, user: user} do
      delivery!(site.id, Map.merge(%{status: :sent}, about_user(user)))
      master = create_user_with_permissions!(["admin:dashboard:*"])

      %{results: [line]} = story(master, about_id: user.id, site_id: site.id)
      assert %RecordEntry{kind: :email} = line
    end

    test "a site's admin reads only its own site", %{site: site, user: user} do
      delivery!(site.id, Map.merge(%{status: :sent}, about_user(user)))
      other = create_site!(name: "other", host: "other.test")
      stranger = create_user_with_permissions!(["admin:dashboard:*"], site_id: other.id)

      assert %{results: []} = story(stranger, about_id: user.id, site_id: site.id)
    end

    test "with no record it shows nothing", %{site: site} do
      delivery!(site.id, %{status: :sent})
      master = create_user_with_permissions!(["admin:dashboard:*"])

      assert %{results: []} = story(master, site_id: site.id)
    end

    test "kind email with a recipient is the emails to that address", %{site: site} do
      delivery!(site.id, %{status: :sent, recipient: "ada@example.com"})
      create_component!(site_id: site.id, active: true)
      master = create_user_with_permissions!(["admin:dashboard:*"])

      %{results: lines} =
        story(master, recipient: "ada@example.com", kind: :email, site_id: site.id)

      assert [%RecordEntry{kind: :email}] = lines
    end
  end

  describe "keeping the history" do
    test "an email about a record outlives the history days, one about nothing does not",
         %{site: site, user: user} do
      loose = delivery!(site.id, %{status: :sent})
      linked = delivery!(site.id, Map.merge(%{status: :sent}, about_user(user)))
      ancient = delivery!(site.id, Map.merge(%{status: :sent}, about_user(user)))

      for {row, days} <- [{loose, 40}, {linked, 40}, {ancient, 400}] do
        @repo.query!(
          "UPDATE cms_mail_deliveries SET inserted_at = now() - ($2 || ' days')::interval WHERE id = $1",
          [Ecto.UUID.dump!(row.id), Integer.to_string(days)]
        )
      end

      :ok = Mail.prune(site.id)

      assert [%{id: id}] = Ash.read!(Delivery, authorize?: false, tenant: site.id)
      assert id == linked.id
    end
  end
end
