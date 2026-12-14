# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.InputBoundsTest do
  @moduledoc """
  `MishkaCmsCore.InputBounds` and the guarded fields of the setting, draft, account, grant and email
  resources: free text loses its markup and has a length, a free map or list has a size and a depth,
  a map of a known shape refuses a key it does not know, and a map keeps its string keys.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Accounts.{User, UserPermission}
  alias MishkaCmsCore.InputBounds
  alias MishkaCmsCore.Mail.Delivery
  alias MishkaCmsCore.Runtime.{ErrorPageDraft, LayoutDraft, PageDraft, Setting}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  defp nested(depth), do: Enum.reduce(1..depth, "leaf", fn _level, inner -> [inner] end)

  defp refused(resource, attrs) do
    {:error, errors} = resource.__guarded_change__(attrs)
    MapSet.new(errors, &{&1.field, &1.action})
  end

  describe "the ops" do
    test "max_bytes holds a term to its external size" do
      assert InputBounds.validate({:max_bytes, 100}, %{"a" => "b"}, :f) == %{"a" => "b"}

      assert {:error, :f, :max_bytes, _sentence} =
               InputBounds.validate({:max_bytes, 100}, String.duplicate("x", 200), :f)
    end

    test "max_depth counts maps and lists, a scalar being depth 0" do
      assert InputBounds.validate({:max_depth, 0}, "x", :f) == "x"
      assert InputBounds.validate({:max_depth, 3}, nested(3), :f) == nested(3)
      assert {:error, :f, :max_depth, _} = InputBounds.validate({:max_depth, 3}, nested(4), :f)

      assert {:error, :f, :max_depth, _} =
               InputBounds.validate({:max_depth, 1}, %{"a" => %{}}, :f)
    end

    test "max_depth stops counting at the bound, so a deep term costs no more than the bound" do
      assert {:error, :f, :max_depth, _} =
               InputBounds.validate({:max_depth, 2}, nested(100_000), :f)
    end

    test "only_keys takes atoms and strings and refuses any other key" do
      allowed = %{only_keys: [:value]}
      assert InputBounds.validate(allowed, %{"value" => 1}, :f) == %{"value" => 1}
      assert InputBounds.validate(allowed, %{value: 1}, :f) == %{value: 1}

      assert {:error, :f, :only_keys, _} =
               InputBounds.validate(allowed, %{"value" => 1, "x" => 2}, :f)
    end
  end

  describe "a setting" do
    setup do
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      :ok
    end

    test "keeps its value's string keys and refuses a key beside value" do
      assert {:ok, %{value: %{"value" => %{"label" => "x"}}}} =
               Setting.__guarded_change__(%{key: "a.b", value: %{"value" => %{"label" => "x"}}})

      assert {:value, :only_keys} in refused(Setting, %{value: %{"value" => 1, "extra" => 2}})
    end

    test "a value too large or nested too deep is never stored" do
      assert {:value, :max_bytes} in refused(Setting, %{
               value: %{"value" => String.duplicate("x", 300_000)}
             })

      assert {:value, :max_depth} in refused(Setting, %{value: %{"value" => nested(20)}})

      assert {:error, error} =
               Setting
               |> Ash.Changeset.for_create(:master_set, %{
                 key: "input_bounds.test",
                 value: %{"value" => 1, "extra" => 2}
               })
               |> Ash.create(authorize?: false)

      assert Enum.any?(
               error.errors,
               &match?(%Ash.Error.Changes.InvalidAttribute{field: :value}, &1)
             )
    end

    test "the settings facade still writes and reads a scalar through the guarded row" do
      assert {:ok, "MishkaCMS"} = Settings.put("site.title", "MishkaCMS")
      assert Settings.get("site.title") == "MishkaCMS"
    end
  end

  describe "the drafts" do
    test "a label, name and description lose their markup and keep a length" do
      assert {:ok, %{label: "x", name: "Home page"}} =
               PageDraft.__guarded_change__(%{label: "<b>x</b>", name: "<i>Home</i> page"})

      assert {:label, :max_len} in refused(PageDraft, %{label: String.duplicate("x", 121)})
      assert {:name, :max_len} in refused(LayoutDraft, %{name: String.duplicate("x", 201)})
    end

    test "a template has a length, a list of maps a count and a size, and keys stay strings" do
      assert {:template, :max_len} in refused(PageDraft, %{
               template: String.duplicate("x", 1_000_001)
             })

      assert {:seo_tags, :max_len} in refused(PageDraft, %{seo_tags: List.duplicate(%{}, 201)})

      assert {:ok, %{seo_tags: [%{"name" => "x"}], element_css: %{"scope" => "color: red"}}} =
               PageDraft.__guarded_change__(%{
                 seo_tags: [%{"name" => "x"}],
                 element_css: %{"scope" => "color: red"}
               })

      assert {:extra, :max_bytes} in refused(ErrorPageDraft, %{
               extra: %{"x" => String.duplicate("x", 300_000)}
             })

      assert {:element_css, :max_depth} in refused(LayoutDraft, %{
               element_css: %{"scope" => %{"a" => %{"b" => "c"}}}
             })
    end
  end

  describe "an account, a grant and an email" do
    test "an account's name loses its markup and keeps a length" do
      assert {:ok, %{name: "Sam"}} = User.__guarded_change__(%{name: "<b>Sam</b>"})
      assert {:name, :max_len} in refused(User, %{name: String.duplicate("x", 121)})
    end

    test "a grant names an account and a permission by id" do
      assert {:permission_id, :uuid} in refused(UserPermission, %{
               user_id: Ecto.UUID.generate(),
               permission_id: "not-an-id"
             })
    end

    test "an email's record has bounded text and a subject without markup" do
      assert {:ok, %{subject: "Hi"}} = Delivery.__guarded_change__(%{subject: "<b>Hi</b>"})
      assert {:error, :max_len} in refused(Delivery, %{error: String.duplicate("x", 301)})
      assert {:recipient, :max_len} in refused(Delivery, %{recipient: String.duplicate("x", 321)})
    end
  end
end
