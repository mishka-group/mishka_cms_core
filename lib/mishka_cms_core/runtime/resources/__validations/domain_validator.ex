# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Validations.DomainValidator do
  @moduledoc """
  Validates the addresses of a Site: its `host`, its `frontend_domain` and its `allowed_origins`.

    * `host` is a host name (`mishka.tools`) or an IP address (`127.0.0.1`, `::1`), with no scheme.
    * `frontend_domain` is any form `MishkaCmsCore.Runtime.OriginValidator.site_origins/1` reads:
      a domain, `domain:port` or a bare origin (`MishkaCmsCore.Runtime.OriginValidator.domain_origin?/1`).
    * each of `allowed_origins` is an `http` or `https` address with a host.

  Each refusal is a whole sentence that does not name its field, so the admin form shows it under
  the field's label as written (`MishkaGervaz.Errors.sentence?/1`).

  The values arrive in ACE form (`MishkaCmsCore.Runtime.Resources.Changes.SiteAddresses`), and a
  host is read by `MishkaCmsCore.Runtime.Idna.host/1`'s rules. A field that change already refused
  is not checked again, so it carries one sentence.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.{Idna, OriginValidator}

  @impl true
  def init(opts) do
    {:ok, opts}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    with :ok <- validate_host(changeset),
         :ok <- validate_frontend_domain(changeset) do
      validate_allowed_origins(changeset)
    end
  end

  defp validate_host(changeset) do
    case checked(changeset, :host) do
      nil ->
        :ok

      host ->
        if valid_host?(host) do
          :ok
        else
          msg =
            dgettext_noop(
              "errors",
              "Use a host name such as mishka.tools or an address such as 127.0.0.1, without http:// or https://."
            )

          {:error, field: :host, message: msg}
        end
    end
  end

  defp validate_frontend_domain(changeset) do
    case checked(changeset, :frontend_domain) do
      nil ->
        :ok

      "" ->
        :ok

      domain ->
        if OriginValidator.domain_origin?(domain) do
          :ok
        else
          msg =
            dgettext_noop(
              "errors",
              "Use a domain such as app.example.com, app.example.com:3000 or https://app.example.com."
            )

          {:error, field: :frontend_domain, message: msg}
        end
    end
  end

  defp validate_allowed_origins(changeset) do
    case checked(changeset, :allowed_origins) do
      nil ->
        :ok

      [] ->
        :ok

      origins ->
        invalid_origins = Enum.reject(origins, &valid_origin?/1)

        if Enum.empty?(invalid_origins) do
          :ok
        else
          msg =
            dgettext(
              "errors",
              "These origins are not valid: %{origins}. Each one starts with http:// or https://.",
              origins: Enum.join(invalid_origins, ", ")
            )

          {:error, field: :allowed_origins, message: msg}
        end
    end
  end

  defp checked(changeset, field) do
    case Enum.any?(changeset.errors, &match?(%{field: ^field}, &1)) do
      true -> nil
      false -> Ash.Changeset.get_attribute(changeset, field)
    end
  end

  defp valid_host?(host), do: String.trim(host) == host and match?({:ok, _ace}, Idna.host(host))

  # The scheme is mandatory: an `Origin` header always carries one, and the Site guardedstruct
  # already rejects scheme-less entries on write, so accepting them here only disagreed with the
  # resource without ever admitting a value. The host is read with `URI.new/1`, and a port that is
  # not a number, a user name before the host or a line break anywhere is not an origin.
  defp valid_origin?(origin) when is_binary(origin) do
    with true <- String.starts_with?(origin, ["http://", "https://"]),
         false <- String.contains?(origin, [" ", "\t", "\n", "\r"]),
         {:ok, %URI{scheme: scheme, host: host, userinfo: nil}} when scheme in ["http", "https"] <-
           URI.new(origin) do
      valid_host?(host)
    else
      _not_an_origin -> false
    end
  end

  defp valid_origin?(_), do: false

  @impl true
  def atomic(_changeset, _opts, _context) do
    :ok
  end

  @impl true
  def describe(_opts) do
    [
      message: "Validates domain formats for host, frontend_domain, and allowed_origins",
      vars: []
    ]
  end
end
