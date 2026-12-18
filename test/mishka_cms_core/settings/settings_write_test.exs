# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.SettingsWriteTest do
  @moduledoc """
  The two write paths on `MishkaCmsCore.Settings` and the coercion both editors share.

  `put/3` is the trusted infra path — boot seeding and plugin registration, where there is no user
  to speak for — and deliberately skips authorization. `put_as/4` is what anything an admin typed
  goes through, and it must not: a master writes the global row and any site's, a tenant only its
  own, and a user with no roles nothing. `cast/2` is the gate in front of both, so a value that a
  definition does not allow never reaches a row in the first place.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Setting
  alias MishkaCmsCore.Settings

  require Ash.Query

  @keys ~w(cms.offline site.tagline)

  setup do
    site = create_site!()
    other_site = create_site!()

    forget_settings(@keys, [nil, site.id, other_site.id])

    %{
      site: site,
      other_site: other_site,
      master: create_user_with_permissions!(["admin:dashboard:*"]),
      tenant: create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id),
      roleless: create_user!(site_id: site.id)
    }
  end

  defp stored(key, site_id) do
    Setting
    |> Ash.Query.filter(key == ^key)
    |> then(
      &if is_nil(site_id),
        do: Ash.Query.filter(&1, is_nil(site_id)),
        else: Ash.Query.filter(&1, site_id == ^site_id)
    )
    |> Ash.read!(action: :read_any, authorize?: false)
    |> case do
      [%{value: %{"value" => value}}] -> value
      [] -> :none
    end
  end

  describe "put_as/4 — master with roles" do
    test "writes the global row", %{master: master} do
      assert {:ok, true} = Settings.put_as(master, "cms.offline", true)
      assert stored("cms.offline", nil) == true
    end

    test "writes any site's row", %{master: master, site: site, other_site: other_site} do
      assert {:ok, "A"} = Settings.put_as(master, "site.tagline", "A", site_id: site.id)
      assert {:ok, "B"} = Settings.put_as(master, "site.tagline", "B", site_id: other_site.id)

      assert stored("site.tagline", site.id) == "A"
      assert stored("site.tagline", other_site.id) == "B"
    end
  end

  describe "put_as/4 — tenant with roles" do
    test "writes its own site's row without naming it", %{tenant: tenant, site: site} do
      assert {:ok, "Mine"} = Settings.put_as(tenant, "site.tagline", "Mine")
      assert stored("site.tagline", site.id) == "Mine"
    end

    test "is refused another site's row, and writes nothing", %{
      tenant: tenant,
      other_site: other_site
    } do
      assert {:error, _} =
               Settings.put_as(tenant, "site.tagline", "Theirs", site_id: other_site.id)

      assert stored("site.tagline", other_site.id) == :none
    end

    # `site_id: nil` is indistinguishable from omitting it, and for a tenant that means "my own
    # site" — so this does not fail, it lands on the tenant's row. What matters is the one thing a
    # tenant must never manage: the shared global row stays untouched.
    test "cannot reach the shared global row by asking for a nil site", %{
      tenant: tenant,
      site: site
    } do
      assert {:ok, true} = Settings.put_as(tenant, "cms.offline", true, site_id: nil)

      assert stored("cms.offline", nil) == :none
      assert stored("cms.offline", site.id) == true
    end

    test "cannot overwrite a value a master set globally", %{master: master, tenant: tenant} do
      assert {:ok, "Global"} = Settings.put_as(master, "site.tagline", "Global")
      assert {:ok, "Mine"} = Settings.put_as(tenant, "site.tagline", "Mine")

      assert stored("site.tagline", nil) == "Global"
    end
  end

  describe "put_as/4 — tenant without roles" do
    test "writes nothing at all", %{roleless: roleless, site: site} do
      assert {:error, _} = Settings.put_as(roleless, "site.tagline", "Nope")
      assert stored("site.tagline", site.id) == :none
    end
  end

  describe "put_as/4 — no actor" do
    test "is refused rather than silently treated as a master" do
      assert {:error, :no_actor} = Settings.put_as(nil, "cms.offline", true)
      assert stored("cms.offline", nil) == :none
    end
  end

  describe "put/3 — the trusted infra path" do
    test "still writes without an actor, which is what boot seeding relies on" do
      assert {:ok, true} = Settings.put("cms.offline", true)
      assert stored("cms.offline", nil) == true
    end
  end

  describe "reads resolve site over global" do
    test "a tenant sees its own value, another tenant the global default", %{
      master: master,
      tenant: tenant,
      site: site,
      other_site: other_site
    } do
      assert {:ok, _} = Settings.put_as(master, "site.tagline", "Default")
      assert {:ok, _} = Settings.put_as(tenant, "site.tagline", "Mine")

      assert Settings.get("site.tagline", nil, site.id) == "Mine"
      assert Settings.get("site.tagline", nil, other_site.id) == "Default"
      assert Settings.get("site.tagline") == "Default"
    end
  end

  describe "cast/2" do
    test "hands on the sentence a validator refuses with, and refuses a bare false as before" do
      sentence = "Use a code of three letters."
      definition = &Settings.define("k", :string, default: "", validate: &1)

      assert Settings.cast(definition.(&(String.length(&1) == 3)), "abc") == {:ok, "abc"}
      assert Settings.cast(definition.(&(String.length(&1) == 3)), "abcd") == :error
      assert Settings.cast(definition.(fn _value -> :error end), "abcd") == :error

      assert Settings.cast(definition.(fn _value -> {:error, sentence} end), "abcd") ==
               {:error, sentence}

      assert Settings.cast(definition.(&{:ok, String.upcase(&1)}), "abc") == {:ok, "ABC"}
    end

    test "clamps an integer to the definition's declared bounds" do
      definition = Settings.define("k", :integer, default: 4, min: 1, max: 12)

      assert Settings.cast(definition, "6") == {:ok, 6}
      assert Settings.cast(definition, "0") == {:ok, 1}
      assert Settings.cast(definition, "99") == {:ok, 12}
      assert Settings.cast(definition, 7) == {:ok, 7}
    end

    test "refuses a number it cannot parse instead of writing a zero" do
      definition = Settings.define("k", :integer, default: 4, min: 1, max: 12)

      assert Settings.cast(definition, "abc") == :error
      assert Settings.cast(definition, "") == :error
      assert Settings.cast(definition, nil) == :error
      assert Settings.cast(definition, "6 posts") == :error
    end

    test "takes a picture as a path on the site or a web address, and nothing else" do
      definition = Settings.define("k", :image, default: "")

      assert Settings.cast(definition, " /uploads/site/media/logo.svg ") ==
               {:ok, "/uploads/site/media/logo.svg"}

      assert Settings.cast(definition, "https://cdn.test/logo.png") ==
               {:ok, "https://cdn.test/logo.png"}

      assert Settings.cast(definition, "") == {:ok, ""}
      assert Settings.cast(definition, "//elsewhere.test/logo.png") == :error
      assert Settings.cast(definition, "javascript:alert(1)") == :error
      assert Settings.cast(definition, "logo.png") == :error
      assert Settings.cast(definition, nil) == :error
    end

    test "reads a checkbox, treating anything absent as false" do
      definition = Settings.define("k", :boolean, default: true)

      assert Settings.cast(definition, "on") == {:ok, true}
      assert Settings.cast(definition, "true") == {:ok, true}
      assert Settings.cast(definition, true) == {:ok, true}
      assert Settings.cast(definition, nil) == {:ok, false}
      assert Settings.cast(definition, "off") == {:ok, false}
    end

    test "refuses a select value that is not one of the declared options" do
      definition = Settings.define("k", :select, default: "a", options: ["a", "b"])

      assert Settings.cast(definition, "a") == {:ok, "a"}
      assert Settings.cast(definition, "b") == {:ok, "b"}
      assert Settings.cast(definition, "c") == :error
    end

    test "accepts a select declared as {label, value} pairs, as a widget descriptor writes them" do
      definition = Settings.define("k", :select, default: 7, options: [{"Seven", 7}, {"Ten", 10}])

      assert Settings.cast(definition, "7") == {:ok, 7}
      assert Settings.cast(definition, 10) == {:ok, 10}
      assert Settings.cast(definition, 8) == :error
    end

    test "takes any binary for a string or text, and refuses a non-binary" do
      assert Settings.cast(Settings.define("k", :string), "hello") == {:ok, "hello"}
      assert Settings.cast(Settings.define("k", :text), "") == {:ok, ""}
      assert Settings.cast(Settings.define("k", :string), nil) == :error
      assert Settings.cast(Settings.define("k", :string), 5) == :error
    end

    test "splits a list typed as comma-separated text, and keeps a list of strings" do
      definition = Settings.define("k", :list, default: ["en"])

      assert Settings.cast(definition, " en, he ,,en, ar ") == {:ok, ["en", "he", "ar"]}
      assert Settings.cast(definition, ["en", " ar "]) == {:ok, ["en", "ar"]}
      assert Settings.cast(definition, "") == {:ok, []}
    end

    # The help an admin reads names example codes no site is assumed to speak.
    test "the site languages help shows neutral example codes" do
      Settings.load_definitions()
      %{description: description} = Settings.definition("site.languages")

      assert description =~ "— en, de, es."
    end

    test "refuses a list holding anything but strings" do
      definition = Settings.define("k", :list, default: ["en"])

      assert Settings.cast(definition, ["en", 5]) == :error
      assert Settings.cast(definition, nil) == :error
    end

    test "refuses a value of the right type that the definition's validate refuses" do
      definition = Settings.define("k", :list, validate: &(&1 != []))

      assert Settings.cast(definition, "en, ar") == {:ok, ["en", "ar"]}
      assert Settings.cast(definition, " , ") == :error
    end

    test "refuses a type it does not know" do
      assert Settings.cast(%{type: :colour}, "red") == :error
      assert Settings.cast(%{}, "red") == :error
    end

    test "strips the whitespace around a string only when the definition asks to trim" do
      plain = Settings.define("k", :string)
      trimmed = Settings.define("k", :text, trim: true)

      assert Settings.cast(plain, "  Acme ") == {:ok, "  Acme "}
      assert Settings.cast(trimmed, "  Acme \n") == {:ok, "Acme"}
      assert Settings.cast(trimmed, "   ") == {:ok, ""}

      bounded = Settings.define("k", :string, trim: true, validate: &(String.length(&1) <= 3))
      assert Settings.cast(bounded, "  abc ") == {:ok, "abc"}
      assert Settings.cast(bounded, "  abcd ") == :error
    end
  end

  describe "the App & home screen settings" do
    setup do
      Settings.load_definitions()
      :ok
    end

    test "are a site's own, optional, and share one collapsed group on the general tab" do
      for key <- ~w(site.app_short_name site.theme_color site.background_color) do
        assert %{
                 type: :string,
                 default: "",
                 scope: :site,
                 category: "general",
                 group: "App & home screen",
                 collapsed: true,
                 trim: true
               } = Settings.definition(key),
               key
      end
    end

    test "take a color as #rgb or #rrggbb, trimmed, or nothing; nothing else" do
      for key <- ~w(site.theme_color site.background_color) do
        definition = Settings.definition(key)

        for color <- ["#abc", "#ABC", "#0b0a14", "#07070D", "#000", "#ffffff"],
            do: assert(Settings.cast(definition, color) == {:ok, color}, "#{key}: #{color}")

        assert Settings.cast(definition, "  #0b0a14 \n") == {:ok, "#0b0a14"}
        assert Settings.cast(definition, "") == {:ok, ""}
        assert Settings.cast(definition, "   ") == {:ok, ""}

        for refused <- [
              "red",
              "#12",
              "#1234",
              "#12345",
              "#1234567",
              "#ggg",
              "#12345g",
              "0b0a14",
              "# 0b0a14",
              "rgb(1, 2, 3)",
              "#0b0a14;",
              "#0b0a14\"><script>",
              "url(x)",
              nil,
              5
            ],
            do:
              assert(Settings.cast(definition, refused) == :error, "#{key}: #{inspect(refused)}")
      end
    end

    test "take a short name of up to 30 characters, trimmed, or nothing" do
      definition = Settings.definition("site.app_short_name")
      thirty = String.duplicate("a", 30)

      assert Settings.cast(definition, "  Mishka ") == {:ok, "Mishka"}
      assert Settings.cast(definition, "") == {:ok, ""}
      assert Settings.cast(definition, thirty) == {:ok, thirty}
      assert Settings.cast(definition, " " <> thirty <> " ") == {:ok, thirty}
      assert Settings.cast(definition, thirty <> "a") == :error

      # Characters, not bytes.
      arabic = String.duplicate("م", 30)
      assert Settings.cast(definition, arabic) == {:ok, arabic}
      assert Settings.cast(definition, arabic <> "م") == :error
      assert Settings.cast(definition, nil) == :error
    end
  end
end
