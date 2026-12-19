# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.RangeTest do
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.Media.Range

  test "one satisfiable range is its two ends, the last cut to the object's end" do
    assert Range.parse(["bytes=0-9"], 100) == {0, 9}
    assert Range.parse(["bytes=90-500"], 100) == {90, 99}
    assert Range.parse(["bytes=10-"], 100) == {10, 99}
    assert Range.parse(["bytes=-5"], 100) == {95, 99}
    assert Range.parse(["bytes=-500"], 100) == {0, 99}
    assert Range.parse(["bytes= 3-4 "], 100) == {3, 4}
  end

  test "a range past the end, a suffix of nothing or any range of an empty object is invalid" do
    assert Range.parse(["bytes=100-"], 100) == :invalid
    assert Range.parse(["bytes=150-200"], 100) == :invalid
    assert Range.parse(["bytes=-0"], 100) == :invalid
    assert Range.parse(["bytes=0-"], 0) == :invalid
    assert Range.parse(["bytes=-5"], 0) == :invalid
  end

  test "no range, several, a malformed one or another unit is the whole object" do
    for headers <- [
          [],
          ["bytes=0-1,3-4"],
          ["bytes=0-1", "bytes=3-4"],
          ["bytes=5-2"],
          ["bytes=abc"],
          ["bytes=1-x"],
          ["items=0-9"],
          ["bytes=" <> String.duplicate("1", 42) <> "-"]
        ] do
      assert Range.parse(headers, 100) == :all, inspect(headers)
    end
  end
end
