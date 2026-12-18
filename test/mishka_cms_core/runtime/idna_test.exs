# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.IdnaTest do
  @moduledoc """
  International domain names: a host, a site address and an email domain are stored in ACE form,
  shown in Unicode only where that is safe, and a bad value is an error tuple, never a raise.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.Idna

  @moduletag :unit

  describe "host/1" do
    test "stores a Unicode name in ACE form, whatever its case, normal form or dots" do
      for written <- ["bücher.de", "BÜCHER.de", "bu\u0308cher.de", "ｂüｃｈｅｒ。ｄｅ"] do
        assert Idna.host(written) == {:ok, "xn--bcher-kva.de"}
      end
    end

    test "keeps ß, as non-transitional processing does" do
      assert Idna.host("straße.de") == {:ok, "xn--strae-oqa.de"}
    end

    test "refuses invalid Punycode and hyphens in the third and fourth places" do
      assert Idna.host("xn--zz.com") == {:error, :punycode_invalid}
      assert Idna.host("ab--cd.com") == {:error, :hyphen_violation}
      assert {:error, _} = Idna.host("-a.com")
      assert {:error, _} = Idna.host("a-.com")
    end

    test "refuses what a host name cannot hold" do
      for bad <- ["a..b", "a_b.com", "exa mple.com", String.duplicate("a", 64) <> ".com", ""] do
        assert {:error, _reason} = Idna.host(bad), bad
      end

      long = Enum.map_join(1..4, ".", fn _ -> String.duplicate("a", 63) end)
      assert {:error, :domain_too_long} = Idna.host(long)
    end

    test "takes an IP address and strips IPv6 brackets" do
      assert Idna.host("127.0.0.1") == {:ok, "127.0.0.1"}
      assert Idna.host("::1") == {:ok, "::1"}
      assert Idna.host("[::1]") == {:ok, "::1"}
      assert Idna.host("localhost") == {:ok, "localhost"}
    end

    test "refuses a port, a scheme and an IP address that is not one" do
      assert Idna.host("Bücher.de:8443") == {:error, :port}
      assert Idna.host("[::1]:4000") == {:error, :port}
      assert Idna.host("https://bücher.de") == {:error, :scheme}

      for bad <- ["1.2.3.256", "0x7f.1", "127.1"] do
        assert Idna.host(bad) == {:error, :invalid_ip_address}, bad
      end
    end

    test "drops the root's dot" do
      assert Idna.host("example.com.") == {:ok, "example.com"}
    end
  end

  describe "site_address/1" do
    test "converts only the host, keeping the scheme, the port and the path" do
      assert Idna.site_address("Bücher.de:8443") == {:ok, "xn--bcher-kva.de:8443"}
      assert Idna.site_address("bücher.de:3000") == {:ok, "xn--bcher-kva.de:3000"}
      assert Idna.site_address("https://bücher.de") == {:ok, "https://xn--bcher-kva.de"}

      assert Idna.site_address("https://bücher.de:8443/path") ==
               {:ok, "https://xn--bcher-kva.de:8443/path"}

      assert Idna.site_address("HTTPS://Bücher.de") == {:ok, "HTTPS://xn--bcher-kva.de"}
      assert Idna.site_address("[::1]:4000") == {:ok, "[::1]:4000"}

      assert Idna.site_address("https://app.example.com:8443") ==
               {:ok, "https://app.example.com:8443"}
    end

    test "refuses a bad name and a port out of range" do
      assert Idna.site_address("https://xn--zz.com") == {:error, :punycode_invalid}
      assert Idna.site_address("my_app.example.com") == {:error, :disallowed}
      assert Idna.site_address("bücher.de:99999") == {:error, :invalid_port}
    end
  end

  describe "email/1" do
    test "stores the domain in ACE form and keeps the part before @" do
      assert Idna.email("user@bücher.de") == {:ok, "user@xn--bcher-kva.de"}
      assert Idna.email("User@BÜCHER.de") == {:ok, "User@xn--bcher-kva.de"}
      assert Idna.email("user@xn--bcher-kva.de") == {:ok, "user@xn--bcher-kva.de"}
      assert Idna.email("user@[192.0.2.1]") == {:ok, "user@[192.0.2.1]"}
    end

    test "refuses a bad domain and a part before @ that is not ASCII" do
      assert Idna.email("user@xn--zz.com") == {:error, :punycode_invalid}
      assert Idna.email("user@ab--cd.com") == {:error, :hyphen_violation}
      assert Idna.email("müller@bücher.de") == {:error, :local_part}
      assert Idna.email("@bücher.de") == {:error, :local_part}
      assert Idna.email("user") == {:error, :no_at}
    end

    test "counts octets of what is sent, on the ACE form" do
      assert Idna.email(String.duplicate("a", 65) <> "@example.com") ==
               {:error, :local_part_too_long}

      label = "äöüéèêëàáâãåæçìíîïñò"
      domain = Enum.map_join(1..7, ".", fn _ -> label end) <> ".de"
      address = String.duplicate("a", 64) <> "@" <> domain

      assert String.length(address) < 254
      assert Idna.email(address) == {:error, :address_too_long}
    end
  end

  describe "display/1" do
    test "shows a safe name in Unicode" do
      assert Idna.display("xn--bcher-kva.de") == "bücher.de"
      assert Idna.display("https://xn--bcher-kva.de:8443") == "https://bücher.de:8443"
      assert Idna.display("example.com") == "example.com"
    end

    test "keeps a look-alike in its xn-- form" do
      assert Idna.display("аррӏе.com") == "xn--80ak6aa92e.com"
      assert Idna.display("xn--80ak6aa92e.com") == "xn--80ak6aa92e.com"
      assert Idna.display("аррӏе.com:443") == "xn--80ak6aa92e.com:443"
    end

    test "answers a value it cannot read as it was given" do
      assert Idna.display("xn--zz.com") == "xn--zz.com"
      assert Idna.display(nil) == nil
    end
  end

  describe "url/1" do
    test "converts a Unicode host and leaves an ASCII URL untouched" do
      assert Idna.url("https://bücher.de/x.png") == {:ok, "https://xn--bcher-kva.de/x.png"}
      assert Idna.url("https://example.com/a.png?b=1") == {:ok, "https://example.com/a.png?b=1"}
      assert Idna.url("https://127。0。0。1/x") == {:ok, "https://127.0.0.1/x"}
      assert {:error, _reason} = Idna.url("https://a_b.bücher.de/")
    end
  end

  describe "a value that is not a name" do
    test "is an error tuple, never a raise" do
      for bad <- [nil, 42, :atom, <<0xFF, 0xFE>>, ""] do
        assert {:error, _} = Idna.host(bad)
        assert {:error, _} = Idna.site_address(bad)
        assert {:error, _} = Idna.email(bad)
      end

      assert {:error, :invalid_input} = Idna.url(nil)
    end

    test "every reason reads as a sentence" do
      for reason <- [
            :punycode_invalid,
            :hyphen_violation,
            :disallowed,
            :port,
            :scheme,
            :no_at,
            :x
          ] do
        assert Idna.message(reason) =~ ~r/\A[A-Z].*\.\z/
      end
    end
  end
end
