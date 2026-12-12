# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.LanguageCodesTest do
  @moduledoc """
  What a language code says about itself, answered from Unicode CLDR through Localize: the direction
  it is written in. Nothing here reads a site, so the module runs async.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.Languages

  describe "direction/1" do
    # A language is written right to left because of its script, and one language can be written
    # in two scripts: the answer comes from the script CLDR gives the code.
    test "reads the script of the code, named or likely" do
      for rtl <- ~w(pa-Arab az-Arab uz-Arab ha-Arab ms-Arab ks syr nqo rhg mzn lrc ar fa he ur) do
        assert Languages.direction(rtl) == "rtl", "#{rtl} is written right to left"
      end

      for ltr <- ["sd-Deva", "en-GB", "pt-BR", "zh-Hant", "nb", "en", nil] do
        assert Languages.direction(ltr) == "ltr", "#{inspect(ltr)} is written left to right"
      end
    end

    test "is left to right for a code CLDR does not know" do
      assert Languages.direction("xx") == "ltr"
      assert Languages.direction("not a language") == "ltr"
      assert Languages.direction("") == "ltr"
    end
  end
end
