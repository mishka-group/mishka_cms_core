# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.CodeCheckMemoTest do
  @moduledoc """
  The same code is compiled once, and a remembered answer is always the one a fresh compile gives.

  Every code here carries a number of its own, so its first check is a real compile whatever other
  tests checked before, and the events counted are only the ones this test's own checks announce
  (`forward/4` reads the checking task's `$callers`): the table and the handlers are the node's.
  """
  use MishkaCmsCore.DataCase, async: true
  use ExUnitProperties

  @moduletag :unit

  alias MishkaCmsCore.Runtime.Authoring.CodeCheck

  @recalled [:mishka_cms, :runtime, :code_recalled]

  setup do
    id = "code-check-memo-#{System.unique_integer([:positive])}"
    :ok = :telemetry.attach(id, @recalled, &__MODULE__.forward/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
    :ok
  end

  @doc false
  def forward(event, _measurements, metadata, test) do
    if test == self() or test in Process.get(:"$callers", []),
      do: send(test, {event, metadata.kind, metadata.result})
  end

  defp salt, do: System.unique_integer([:positive])

  defp page(attrs), do: Map.merge(%{template: "<p>#{salt()}</p>"}, Map.new(attrs))

  defp recalled(kind) do
    assert_received {@recalled, ^kind, result}
    result
  end

  defp nothing_recalled, do: refute_received({@recalled, _kind, _result})

  describe "the same code" do
    test "a page checked twice is compiled once" do
      page = page(events: [%{name: "e", code: "{:noreply, socket}"}])

      assert CodeCheck.check(page) == :ok
      assert recalled(:page) == :miss

      assert CodeCheck.check(page) == :ok
      assert recalled(:page) == :hit
      nothing_recalled()
    end

    test "an error page checked twice is compiled once" do
      error_page = %{error_pages: [%{status: 404, template: "<p>#{salt()}</p>"}]}

      assert CodeCheck.error_page(error_page) == :ok
      assert recalled(:error_page) == :miss

      assert CodeCheck.error_page(error_page) == :ok
      assert recalled(:error_page) == :hit
    end

    test "a refused page is compiled each time, and refused the same way" do
      page = page(template: "<p>{no_such_fn_#{salt()}(1)}</p>")

      assert {:error, [%{message: message}]} = first = CodeCheck.check(page)
      assert message =~ "no_such_fn_"
      assert recalled(:page) == :miss

      assert CodeCheck.check(page) == first
      assert recalled(:page) == :miss
    end

    test "a fault a fragment shows is found without compiling the module" do
      assert {:error, _faults} =
               CodeCheck.check(page(events: [%{name: "e", code: "{:noreply, socket"}]))

      nothing_recalled()
    end

    test "a page written twice with the same code is compiled once" do
      site = create_site!()
      template = "<div>#{salt()}</div>"

      create_page!(site_id: site.id, template: template)
      assert recalled(:page) == :miss

      create_page!(site_id: site.id, template: template)
      assert recalled(:page) == :hit
    end
  end

  # What a page may hold, accepted and refused: the remembered answer of each must be the fresh one.
  @templates [
    "<p>{@title}</p>",
    "<.link navigate=\"/x\">x</.link>",
    "<p>{no_such_fn(1)}</p>",
    "<p>{helper_one()}</p>"
  ]
  @events [
    [],
    [%{name: "e", code: "{:noreply, socket}"}],
    [%{name: "e", code: "{:noreply, undefined_thing(socket)}"}],
    [%{name: "e", code: "def def def"}]
  ]
  @helpers [[], [%{name: "helper_one", args: "", code: "1"}]]

  describe "a remembered answer" do
    property "is the answer the first, fresh compile gave" do
      check all(
              template <- member_of(@templates),
              events <- member_of(@events),
              helpers <- member_of(@helpers),
              max_runs: 25
            ) do
        page = %{template: "<i>#{salt()}</i>" <> template, events: events, helpers: helpers}

        fresh = CodeCheck.check(page)
        assert CodeCheck.check(page) == fresh
      end
    end
  end

  # A KIT THE CODE USES IS PART OF THE ANSWER. The code imports a module compiled at runtime, as a
  # component kit is, and calls its `badge/1`: the same code is accepted, refused and accepted again as
  # that module changes, and refused once it is gone.
  describe "a module the code uses" do
    setup do
      kit = Module.concat(__MODULE__, "Kit#{salt()}")
      on_exit(fn -> unload(kit) end)
      {:ok, kit: kit}
    end

    defp unload(module) do
      :code.purge(module)
      :code.delete(module)
      :code.purge(module)
    end

    defp kit!(kit, body) do
      unload(kit)
      [{^kit, _binary}] = Code.compile_string("defmodule #{inspect(kit)} do\n#{body}\nend")
      :ok
    end

    defp uses(kit),
      do:
        page(
          events: [
            %{name: "e", code: "import #{inspect(kit)}\n_ = badge(1)\n{:noreply, socket}"}
          ]
        )

    test "answers again whenever that module changes", %{kit: kit} do
      page = uses(kit)

      kit!(kit, "def badge(text), do: text")
      assert CodeCheck.check(page) == :ok
      assert recalled(:page) == :miss
      assert CodeCheck.check(page) == :ok
      assert recalled(:page) == :hit

      kit!(kit, "def label(text), do: text")
      assert {:error, [%{message: message}]} = CodeCheck.check(page)
      assert message =~ "badge"
      assert recalled(:page) == :miss

      kit!(kit, "def badge(text), do: text\ndef label(text), do: text")
      assert CodeCheck.check(page) == :ok
      assert recalled(:page) == :miss

      unload(kit)
      assert {:error, [%{message: message}]} = CodeCheck.check(page)
      assert message =~ inspect(kit)
      assert recalled(:page) == :miss
    end
  end
end
