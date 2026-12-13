# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.LocalizedNoDataGlobalStateTest do
  @moduledoc """
  A language CLDR knows but whose data the host has not got, with downloads off, writes in English
  without raising and without a log above debug. Turning downloads off is application env, so the
  module is not async.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Languages

  @moduletag :global_state

  setup do
    allowed = Application.get_env(:localize, :allow_runtime_locale_download)
    Application.put_env(:localize, :allow_runtime_locale_download, false)
    on_exit(fn -> Application.put_env(:localize, :allow_runtime_locale_download, allowed) end)
  end

  # Icelandic is one no other test reads, so its data is not in the cache this suite downloads to.
  test "a language with no data writes in English, quietly" do
    log =
      capture_log([level: :info], fn ->
        assert :ok = Languages.speak("is")
        assert Localized.number(1284.5) == "1,284.5"
        assert Localized.date(~D[2025-07-03]) == "Jul 3, 2025"
      end)

    assert log == ""
  end
end
