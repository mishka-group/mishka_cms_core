# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.MediaLoadersTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.Media.allow_loaders!/1`: libvips picks its loader from a file's bytes, so
  the one allow list is what decides which decoders a crafted file can reach, in a peer as in the
  server.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Isolated
  alias MishkaCmsCore.Test.PeerProbe

  setup do
    dir = Path.join(System.tmp_dir!(), "media_loaders_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)

    svg =
      ~s(<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20"/></svg>)

    files = %{
      "logo.svg" => svg,
      "logo-named.png" => svg,
      "data.csv" => "1,2,3\n4,5,6\n",
      "photo.png" => MishkaCmsCore.Test.Files.png()
    }

    paths =
      for {name, bytes} <- files,
          path = Path.join(dir, name),
          :ok = File.write(path, bytes),
          do: path

    %{paths: paths}
  end

  test "a peer with the logo list opens pictures and SVG, and no other loader", %{paths: paths} do
    assert {:ok, %{opened: opened, applications: applications}} =
             Isolated.run(PeerProbe, :open, [:logo, paths], mode: :peer)

    assert opened == %{
             "logo.svg" => true,
             "logo-named.png" => true,
             "photo.png" => true,
             "data.csv" => false
           }

    refute :image in applications
    refute :vix in applications
  end

  test "a peer with the picture list refuses SVG, whatever the file is named", %{paths: paths} do
    assert {:ok, %{opened: opened}} =
             Isolated.run(PeerProbe, :open, [:picture, paths], mode: :peer)

    assert opened == %{
             "logo.svg" => false,
             "logo-named.png" => false,
             "photo.png" => true,
             "data.csv" => false
           }
  end

  test "the server has the picture list from the start", %{paths: paths} do
    svg = Enum.find(paths, &String.ends_with?(&1, "logo.svg"))
    png = Enum.find(paths, &String.ends_with?(&1, "photo.png"))

    assert {:error, _blocked} = Image.open(svg)
    assert {:ok, _picture} = Image.open(png)
    assert "csvload" in Vix.Vips.blocked_operations()
  end
end
