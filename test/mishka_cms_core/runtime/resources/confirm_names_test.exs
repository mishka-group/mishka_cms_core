# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.ConfirmNamesTest do
  @moduledoc """
  The box a table of core asks before it archives, restores, confirms or deletes says which record
  it is, by the name its row shows, or how many rows are picked; and its button says the same thing
  as the question. The tables are found, not listed: a new one with a question fails here until it
  names its record.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaCmsCore.Accounts.{Permission, User}
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Runtime.{Component, ErrorPage, ErrorPageDraft, HeadCode, JsHook, Layout}
  alias MishkaCmsCore.Runtime.{LayoutDraft, Media, Page, PageDraft, Redirect, Site, Stylesheet}
  alias MishkaCmsCore.Runtime.Translation
  alias MishkaCmsCoreWeb.Live.Admin.Components.SiteDetailsModal
  alias MishkaCmsCoreWeb.Templates.VersionHistory
  alias MishkaGervaz.Helpers
  alias MishkaGervaz.Question
  alias MishkaGervaz.Resource.Info.Table
  alias MishkaGervaz.Table.Web.State

  # The tables whose records are archived first, with what the box calls one and the field its row
  # names it by.
  @archived [
    {Page, "page", :title},
    {Layout, "layout", :name},
    {ErrorPage, "error page", :name},
    {Component, "component", :name},
    {HeadCode, "head code entry", :name},
    {JsHook, "JS hook", :name},
    {Redirect, "redirect", :from_path},
    {Site, "site", :name},
    {Stylesheet, "stylesheet", :name},
    {Media, "file", :name}
  ]

  # The tables whose records are gone at once.
  @deleted [
    {User, "user", :email},
    {Permission, "permission", :name},
    {Notification, "notification", :title},
    {PageDraft, "draft", :label},
    {LayoutDraft, "draft", :label},
    {ErrorPageDraft, "draft", :label},
    {Translation, "word", :key}
  ]
  @tables @archived ++ @deleted

  defp tables do
    {:ok, modules} = :application.get_key(:mishka_cms_core, :modules)

    for module <- modules,
        Spark.Dsl.is?(module, Ash.Resource),
        MishkaGervaz.Resource in Spark.extensions(module),
        do: module
  end

  defp asks?(%{confirm: confirm}), do: confirm not in [nil, false]
  defp asks?(_separator), do: false

  # What each row of `resource` that asks calls its button, and what it asks about a record named
  # `name`.
  defp asked(resource, field, name) do
    record = struct(resource, %{field => name})

    for %{confirm: confirm} = action <- row_actions(resource),
        asks?(action),
        do: {label(action), confirm |> question(record) |> unmarked()}
  end

  defp question(confirm, record) do
    if Question.question?(confirm),
      do: Question.build(confirm, record).title,
      else: Helpers.resolve_confirm(confirm, record)
  end

  # A button with no words of its own reads the word of its type.
  defp label(%{ui: %{label: label}}) when not is_nil(label), do: Helpers.resolve_label(label)
  defp label(%{type: :destroy}), do: "Delete"
  defp label(%{type: :unarchive}), do: "Restore"
  defp label(%{type: :permanent_destroy}), do: "Delete permanently"

  # The buttons of a row, those of its menu too.
  defp row_actions(resource) do
    case Table.config(resource).row_actions do
      %{actions: actions, dropdowns: menus} -> actions ++ Enum.flat_map(menus, & &1.items)
      nil -> []
    end
  end

  # What each bulk box of `resource` asks about `count` rows, `nil` when the table cannot tell.
  defp asked_of_many(resource, count) do
    for %{confirm: confirm} = action <- Table.bulk_actions(resource), asks?(action) do
      confirm |> Question.build(count, count: count) |> Map.fetch!(:title) |> unmarked()
    end
  end

  test "every table of core that asks is among those read here" do
    asking =
      for table <- tables(),
          Enum.any?(row_actions(table) ++ Table.bulk_actions(table), &asks?/1),
          do: table

    assert Enum.sort(asking) == @tables |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  end

  test "a row's box names the record as its row does, quotes and markup as they were typed" do
    for {resource, kind, field} <- @tables,
        name <- [~s(Our story), ~s(The "best" <b>50%</b> {$name} %{name} {{off}})] do
      boxes = for {_label, box} <- asked(resource, field, name), do: box
      assert boxes != []
      for box <- boxes, do: assert(box =~ "“#{name}”", inspect({resource, box}))

      if {resource, kind, field} in @archived do
        assert "Archive the #{kind} “#{name}”?" in boxes, inspect(resource)

        assert "Permanently delete the #{kind} “#{name}”? This cannot be undone." in boxes,
               inspect(resource)
      else
        assert Enum.any?(boxes, &String.starts_with?(&1, "Delete the #{kind} “#{name}”")),
               inspect(resource)
      end
    end
  end

  test "a row's button says what its box asks" do
    for {resource, _kind, field} <- @tables,
        {label, box} <- asked(resource, field, "Our story") do
      [asks | _rest] = String.split(box, " the ")
      said = %{"Permanently delete" => "Delete permanently"} |> Map.get(asks, asks)

      assert String.starts_with?(String.downcase(label), String.downcase(said)),
             inspect({resource, label, box})
    end
  end

  test "a long name is cut, and one of many lines stands on one" do
    long = String.duplicate("a", 200)

    for {resource, _kind, field} <- @tables do
      for {_label, box} <- asked(resource, field, long),
          do: assert(box =~ "“#{String.duplicate("a", 59)}…”")

      for {_label, box} <- asked(resource, field, "One\n  two"),
          do: assert(box =~ "“One two”")
    end
  end

  test "a draft nobody named is still called something" do
    for resource <- [PageDraft, LayoutDraft, ErrorPageDraft], label <- [nil, ""] do
      assert [{"Delete", "Delete the draft “Untitled draft”? This cannot be undone."}] =
               asked(resource, :label, label)
    end
  end

  test "a bulk box says how many are picked, and asks for all when the table cannot tell" do
    for {resource, _kind, _field} = table <- @tables, resource not in [HeadCode, Translation] do
      many = asked_of_many(resource, 12)
      assert length(many) >= if(table in @archived, do: 3, else: 1)
      for box <- many, do: assert(box =~ " 12 selected ", inspect({resource, box}))
      for box <- asked_of_many(resource, 1), do: assert(box =~ " the selected ", box)

      for box <- asked_of_many(resource, nil),
          do: assert(box =~ ~r/^[A-Z][a-z ]+ selected [A-Za-z ]+\?/, box)
    end
  end

  # What each template a table can be drawn with draws while a bulk question of it is asked.
  defp drawn_asking(resource, confirm) do
    state = State.init("table", resource, %{id: "u-1", site_id: nil, permissions: []})

    for template <- Enum.uniq([state.template | state.static.switchable_templates]) do
      html =
        render_component(&template.render/1,
          static: state.static,
          state: state,
          stream: [],
          myself: nil,
          before_table: nil,
          empty?: true,
          failed?: false,
          question: Question.build(confirm, 2, count: 2)
        )

      {template, html}
    end
  end

  test "a bulk box opens in every template that can draw its table" do
    for {resource, _kind, _field} <- @tables,
        %{confirm: confirm} = action <- Table.bulk_actions(resource),
        asks?(action),
        {template, html} <- drawn_asking(resource, confirm) do
      assert html =~ ~s(data-role="gervaz-question"), inspect({resource, template, action.name})
    end
  end

  # The boxes a page draws beside its tables, as a browser reads them from the button.
  defp page_boxes(component, assigns) do
    component
    |> render_component(assigns)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-confirm]")
    |> LazyHTML.attribute("data-confirm")
    |> Enum.map(&unmarked/1)
  end

  test "a site's own window names the site it takes offline" do
    site = %Site{id: "s-1", name: "Our shop", host: "shop.example", active: true, master: false}

    assert "Deactivate the site “Our shop”? It will stop serving requests." in page_boxes(
             &SiteDetailsModal.modal/1,
             site_modal: %{record: site, active_tab: "overview"},
             current_user: %{site_id: nil}
           )
  end

  test "a version's box says which version comes back" do
    version = %{
      id: "v-1",
      version_inserted_at: ~U[2026-12-24 09:30:00Z],
      version_action_name: :update,
      changes: %{},
      user_id: nil
    }

    assert ["Restore the version of 2026-12-24 09:30:00? What is there now is replaced."] ==
             page_boxes(&VersionHistory.panel/1,
               id: "versions",
               versions: [version],
               loading: false,
               page: 1,
               per_page: 10,
               total: 1
             )
  end
end
