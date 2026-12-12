# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.PtGettext do
  @moduledoc """
  A Gettext backend with a `pt` catalog and no regional one, so a test sees a `pt-BR` reader take
  the words of the language its region belongs to (`MishkaCmsCore.Runtime.Languages.gettext_locale/2`).
  """
  use Gettext.Backend,
    otp_app: :mishka_cms_core,
    priv: "test/support/pt_gettext",
    interpolation: MishkaCmsCore.Gettext.Interpolation
end
