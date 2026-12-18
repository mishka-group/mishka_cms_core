# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.SiteAddressTest do
  @moduledoc """
  A Site's `host`, `frontend_domain` and `allowed_origins` are stored in ACE form, whatever spelling
  the admin typed, so `bücher.de` and `xn--bcher-kva.de` are one site, and a name that is not a valid
  international domain name is refused with one sentence under its field.

  The conversion runs before the guarded_struct check, which refuses a Unicode host: a site created
  with `bücher.de` is stored, so the order holds.
  """
  use MishkaCmsCore.DataCase, async: true

  alias MishkaCmsCore.Runtime.{Idna, Site}

  @moduletag :unit

  defp unique, do: System.unique_integer([:positive])

  defp create(input) do
    Site
    |> Ash.Changeset.for_create(
      :create,
      Map.merge(%{name: "IDN Site #{unique()}", mode: :hybrid}, input),
      authorize?: false
    )
    |> Ash.create()
  end

  defp messages({:error, %Ash.Error.Invalid{errors: errors}}, field),
    do: for(%{field: ^field} = error <- errors, do: error.message)

  describe "host" do
    test "a Unicode host is stored in ACE form and shown in Unicode" do
      written = "Bücher#{unique()}.de"
      site = create_site!(host: written)

      assert "xn--" <> _ace = site.host
      assert Idna.display(site.host) == String.downcase(written)
    end

    test "the Unicode and the ACE spelling of a host are one site" do
      site = create_site!(host: "bücher#{unique()}.de")

      assert {:error, %Ash.Error.Invalid{}} = refused = create(%{host: site.host})
      assert [_unique | _] = messages(refused, :host)
    end

    test "invalid Punycode and misplaced hyphens are refused with one sentence" do
      for host <- ["xn--zz#{unique()}.com", "ab--cd#{unique()}.com"] do
        assert [message] = host |> then(&create(%{host: &1})) |> messages(:host), host
        assert MishkaGervaz.Errors.sentence?(message), message
      end
    end

    test "a host with a port is refused with the sentence that names it" do
      refused = create(%{host: "bücher#{unique()}.de:8443"})
      assert Idna.message(:port) in messages(refused, :host)
    end

    test "an update stores the ACE form too" do
      site = create_site!()
      written = "straße#{unique()}.de"

      updated =
        site
        |> Ash.Changeset.for_update(:update, %{host: written}, authorize?: false)
        |> Ash.update!()

      assert "xn--" <> _ace = updated.host
      assert Idna.display(updated.host) == written
    end
  end

  describe "frontend_domain and allowed_origins" do
    test "keep their scheme and port and store the host in ACE form" do
      n = unique()

      site =
        create_site!(
          frontend_domain: "https://bücher#{n}.de:8443",
          allowed_origins: ["https://bücher#{n}.de", "http://localhost:3000"]
        )

      assert "https://xn--" <> _rest = site.frontend_domain
      assert String.ends_with?(site.frontend_domain, ":8443")
      assert ["https://xn--" <> _, "http://localhost:3000"] = site.allowed_origins

      with_port = create_site!(frontend_domain: "bücher#{n}.de:3000")
      assert "xn--" <> _rest = with_port.frontend_domain
      assert String.ends_with?(with_port.frontend_domain, ":3000")
    end

    test "an ASCII address with a port or a scheme still works as before" do
      site = create_site!(frontend_domain: "app#{unique()}.example.com:3000")
      assert site.frontend_domain =~ ~r/\Aapp\d+\.example\.com:3000\z/
    end

    test "an underscore in frontend_domain is refused under STD3 rules" do
      refused = create(%{host: "under#{unique()}.com", frontend_domain: "my_app.example.com"})
      assert [message] = messages(refused, :frontend_domain)
      assert MishkaGervaz.Errors.sentence?(message), message
    end

    test "an origin whose host is not a valid name is refused" do
      refused = create(%{host: "origin#{unique()}.com", allowed_origins: ["https://xn--zz.com"]})
      assert [_message] = messages(refused, :allowed_origins)
    end
  end
end
