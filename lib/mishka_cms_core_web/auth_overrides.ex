# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.AuthOverrides do
  @moduledoc """
  UI overrides for the AshAuthentication.Phoenix components the sign-in pages place — the token
  pages (`Confirm`, `MagicLink.SignIn`). They render inside the pages' card, so these
  overrides give each component's field/input/button/error the same Tailwind utility classes the
  hand-written forms use. Pass them as
  `overrides={[MishkaCmsCoreWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.Default]}`.

  See https://hexdocs.pm/ash_authentication_phoenix/ui-overrides.html.
  """
  use AshAuthentication.Phoenix.Overrides
  use Gettext, backend: MishkaCmsCore.Gettext

  @button "mt-[18px] flex h-12 w-full cursor-pointer items-center justify-center rounded-[13px] bg-[linear-gradient(140deg,#6d69e6,#4f4bcc)] text-[13.5px] font-bold text-white shadow-[0_6px_18px_rgba(79,75,204,0.3)] hover:opacity-95 disabled:cursor-not-allowed disabled:opacity-50"
  @field "flex flex-col gap-[7px]"

  # The defaults make each of these a full standalone PAGE — `py-12 px-4 lg:px-20 xl:px-24` around a
  # `max-w-sm lg:w-96` column. Here they are the contents of a card that already owns its width and
  # padding, so both are cleared or the form sits inset and off-centre inside it.
  override AshAuthentication.Phoenix.Components.Confirm do
    set :show_banner, false
    set :root_class, nil
    set :strategy_class, "w-full"
  end

  override AshAuthentication.Phoenix.Components.MagicLink.SignIn do
    set :show_banner, false
    set :root_class, nil
    set :strategy_class, "w-full"
  end

  override AshAuthentication.Phoenix.Components.Password.RegisterForm do
    set :show_banner, false
  end

  # The card header already carries the title, so the component's own heading is a second one.
  # Each button is disabled and says what it is doing while its submit runs, as the pages' own
  # buttons do, so a second press cannot send the token again.
  override AshAuthentication.Phoenix.Components.Confirm.Form do
    set :label_class, "hidden"
    set :form_class, @field
    set :disable_button_text, gettext_noop("Confirming…")
  end

  override AshAuthentication.Phoenix.Components.Confirm.Input do
    set :submit_class, @button
  end

  override AshAuthentication.Phoenix.Components.MagicLink.Form do
    set :label_class, "hidden"
    set :form_class, @field
    set :disable_button_text, gettext_noop("Signing in…")
  end

  override AshAuthentication.Phoenix.Components.MagicLink.Input do
    set :submit_class, @button
  end
end
