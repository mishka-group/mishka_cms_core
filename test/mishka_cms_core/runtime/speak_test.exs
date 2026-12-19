# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SpeakTest do
  @moduledoc """
  One call says which language a process reads in, for Localize and for every Gettext backend at
  once (`Languages.speak/1`, `Languages.speaking/2`), and `MishkaCmsCore.Localized` then writes in it
  with no `:locale`. Each test is its own process, so the module runs async.
  """
  use ExUnit.Case, async: true
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Test.{PtGettext, SiteGettext}

  test "speak/1 sets Localize's locale and Gettext's from one tag" do
    assert :ok = Languages.speak("de")

    assert Localize.get_locale().matched_locale_id == :de
    assert Languages.spoken() == "de"
    assert Gettext.get_locale(MishkaCmsCore.Gettext) == "de"
    assert Gettext.get_locale(SiteGettext) == "de"
    assert Localized.number(1284.5) == "1.284,5"
    assert gettext("Finishing up") == "Abschließen"
  end

  test "speak/1 refuses what is not a language and changes nothing" do
    :ok = Languages.speak("de")

    assert Languages.speak("not a language") == :error
    assert Languages.spoken() == "de"
  end

  test "the :locale option still writes in another language than the process's" do
    :ok = Languages.speak("en")

    assert Localized.number(1284.5, locale: "de") == "1.284,5"
    assert Localized.number(1284.5) == "1,284.5"
  end

  test "speaking/2 reads in a language for one call and gives the process its own back" do
    :ok = Languages.speak("en")

    assert Languages.speaking("de", fn -> {Localized.number(1284.5), gettext("Finishing up")} end) ==
             {"1.284,5", "Abschließen"}

    assert Languages.spoken() == "en"
    assert Localized.number(1284.5) == "1,284.5"
    assert Gettext.get_locale(MishkaCmsCore.Gettext) == "en"
  end

  describe "a regional language and Gettext's catalogs" do
    test "the site's catalog for the region is read when it has one" do
      :ok = Languages.speak("pt-BR")

      assert Gettext.get_locale(SiteGettext) == "pt_BR"
      assert gettext("Finishing up") == "Finalizando"
    end

    test "a backend with only the language's catalog reads that one" do
      assert Languages.gettext_locale("pt-BR", PtGettext) == "pt"
      assert Languages.gettext_locale("pt-PT", PtGettext) == "pt"
      assert Languages.gettext_locale("ar", PtGettext) == "ar"
      assert Languages.gettext_locale("pt-BR", SiteGettext) == "pt_BR"
    end
  end

  # A TASK HAS A PROCESS DICTIONARY OF ITS OWN: gervaz carries the Gettext locales into it and runs
  # it inside `Localize.with_locale/2` with the caller's locale (`LiveViewHelpers.carry_into_tasks/0`).
  test "a task started through gervaz writes in its caller's language" do
    :ok = Languages.speak("de")
    assert %Localize.LanguageTag{matched_locale_id: :de} = Localize.get_locale()

    task =
      Task.async(
        MishkaGervaz.Messages.in_caller_locale(fn ->
          {Languages.spoken(), Localized.number(1284.5), gettext("Finishing up")}
        end)
      )

    assert Task.await(task) == {"de", "1.284,5", "Abschließen"}
  end

  test "a task reads the language its caller reads in when the task is started" do
    :ok = Languages.speak("de")
    wrapped = MishkaGervaz.Messages.in_caller_locale(fn -> Languages.spoken() end)
    :ok = Languages.speak("ar")

    assert wrapped |> Task.async() |> Task.await() == "de"
    assert Languages.spoken() == "ar"
  end

  test "two processes reading in two languages do not change each other's" do
    :ok = Languages.speak("en")
    parent = self()

    reader =
      spawn_link(fn ->
        :ok = Languages.speak("ar")
        send(parent, {:spoken, Languages.spoken()})
        receive(do: (:read -> send(parent, {:still, Languages.spoken()})))
      end)

    assert_receive {:spoken, "ar"}
    assert Languages.spoken() == "en"
    send(reader, :read)
    assert_receive {:still, "ar"}
  end

  test "Localized writes every kind of value in the process's language" do
    :ok = Languages.speak("de")

    assert Localized.date(~D[2025-07-03], :MMMd) == "3. Juli"
    assert Localized.list(["a", "b", "c"]) == "a, b und c"
    assert Localized.language("fr") == "Französisch"
  end
end
