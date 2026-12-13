# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.SiteGettext do
  @moduledoc """
  The site's own Gettext backend in the tests: `config :mishka_cms_core, :gettext_backend` names
  it, and its German catalog in `test/support/site_gettext` translates a few of the core's words,
  so a test sees `MishkaCmsCore.Gettext` read a translation the site holds.
  """
  use Gettext.Backend,
    otp_app: :mishka_cms_core,
    priv: "test/support/site_gettext",
    interpolation: MishkaCmsCore.Gettext.Interpolation
end
