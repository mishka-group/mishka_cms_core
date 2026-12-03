# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Forms.GuardedKeysTest do
  @moduledoc """
  A guarded_struct module drawn as a gervaz `:key_map`: each field is the control its derives ask
  for, and what the form posts is cast back so the module's own `builder/1` takes it.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCoreWeb.Forms.GuardedKeys

  @moduletag :unit

  defmodule Settings do
    @moduledoc false
    use GuardedStruct

    guardedstruct do
      field(:url, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, url)"
      )

      field(:method, String.t(), default: "GET", derives: "validate(enum=String[GET::POST::PUT])")
      field(:timeout_ms, integer(), default: 5000, derives: "validate(integer, min_len=1)")
      field(:follow, boolean(), derives: "validate(boolean)")
      field(:headers, map(), default: %{}, derives: "validate(map)")
      field(:body, String.t(), derives: "validate(string, max_len=20000)")
      dynamic_field(:extra)

      sub_field(:auth, struct()) do
        field(:token, String.t(), derives: "validate(string)")
      end
    end
  end

  defp key(name), do: Enum.find(GuardedKeys.keys(Settings), &(&1[:name] == name))

  describe "keys/1" do
    test "draws one key a field, in the module's order, and none for a sub_field" do
      assert Enum.map(GuardedKeys.keys(Settings), & &1[:name]) ==
               [:url, :method, :timeout_ms, :follow, :headers, :body, :extra]
    end

    test "a string is text, an enum a select of its values, an integer a number, a boolean a toggle" do
      assert key(:url)[:type] == :text
      assert key(:method)[:type] == :select
      assert key(:method)[:options] == ["GET", "POST", "PUT"]
      assert key(:timeout_ms)[:type] == :number
      assert key(:follow)[:type] == :toggle
    end

    test "a map and a dynamic field take JSON, and long text a textarea" do
      assert key(:headers)[:type] == :json
      assert key(:extra)[:type] == :json
      assert key(:body)[:type] == :textarea
    end

    test "an enforced field is required, and a default is the placeholder" do
      assert key(:url)[:required]
      refute key(:method)[:required]
      assert key(:method)[:placeholder] == "GET"
      assert key(:timeout_ms)[:placeholder] == "5000"
      assert key(:timeout_ms)[:label] == "Timeout ms"
    end

    test "a JSON key's default is its placeholder spelled as JSON" do
      assert key(:headers)[:placeholder] == "{}"
    end
  end

  describe "cast/2" do
    test "what the form posts reaches the module's builder typed" do
      posted = %{
        "url" => "https://example.com",
        "method" => "POST",
        "timeout_ms" => "750",
        "follow" => "true",
        "headers" => ~s({"x-a": "1"}),
        "body" => "",
        "unknown" => "dropped"
      }

      cast = GuardedKeys.cast(posted, Settings)

      assert cast == %{
               "url" => "https://example.com",
               "method" => "POST",
               "timeout_ms" => 750,
               "follow" => true,
               "headers" => %{"x-a" => "1"}
             }

      assert {:ok, %Settings{timeout_ms: 750, follow: true, method: "POST"}} =
               Settings.builder(cast)
    end

    test "a value the module refuses is kept as typed, so the module's own check says why" do
      cast = GuardedKeys.cast(%{"url" => "https://example.com", "timeout_ms" => "soon"}, Settings)

      assert cast["timeout_ms"] == "soon"
      assert {:error, _errors} = Settings.builder(cast)
    end
  end
end
