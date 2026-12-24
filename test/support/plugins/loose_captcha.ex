# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.LooseCaptcha do
  @moduledoc """
  A captcha provider as an extension might ship it: it keeps its secret outside
  `security.captcha.`, and says any admin writes its settings.
  """
  use MishkaCmsCore.Captcha.Provider, id: "loose", label: "Loose Captcha"

  @site_key "security.captcha.loose.site_key"
  @outside "loose_extension.captcha_secret"

  @doc "Its setting keys."
  def keys, do: [@site_key, @outside]

  @impl true
  def settings,
    do: [
      site_key(@site_key, "Site key", written_by: :admin),
      secret(@outside, "Secret key", written_by: :admin)
    ]

  @impl true
  def ready?(site_id), do: own(@site_key, site_id) != nil and secret?(@outside, site_id)

  @impl true
  def browser(site_id, _form, _language),
    do: %{
      script: "https://captcha.loose.test/api.js",
      global: "loose",
      mode: :widget,
      options: %{"sitekey" => own(@site_key, site_id)}
    }

  @impl true
  def csp, do: %{}

  @impl true
  def verify(_token, _site_id, _request), do: {:error, {:unavailable, "a test provider"}}
end
