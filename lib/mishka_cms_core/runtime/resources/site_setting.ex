# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SiteSetting do
  @moduledoc """
  The settings page's work as Ash actions, so the page and an agent run the same code: read a scope's
  settings, save them, clear a stored secret, put settings back to their defaults, send a test email
  and test the captcha keys. No table of its own: each value is a `MishkaCmsCore.Runtime.Setting`
  row written through `MishkaCmsCore.Settings.put_as/4`, which carries the actor into that
  resource's own policies, and every write is announced on its `"setting:updated"` topic.

  | Action | Master twin | The page's |
  |---|---|---|
  | `:read` | `:master_read` | the fields of a tab |
  | `:put` | `:master_put` | Save |
  | `:clear_secret` | `:master_clear_secret` | Remove, under a saved key |
  | `:reset` | `:master_reset` | Reset, then Save |
  | `:send_test_email` | `:master_send_test_email` | Send test email |
  | `:test_captcha` | `:master_test_captcha` | Test, under the captcha |
  | `:languages` | `:master_languages` | the Languages fields of the General tab |
  | `:put_languages` | `:master_put_languages` | Save, on those fields |
  | `:widget_settings` | `:master_widget_settings` | a dashboard card's gear |
  | `:put_widget_settings` | `:master_put_widget_settings` | a change in that gear |
  | `:redraw_share_cards` | `:master_redraw_share_cards` | Redraw share cards, on the SEO tab |

  ## Scope

  A site action works on the call's tenant, a site user's own site
  (`MishkaCmsCore.Runtime.Resources.Validations.TenantContext`). A master's twin takes `site_id`, or
  none for the Global values. A setting's own `scope` then decides whether it is written there, as
  on the page: a `:master` setting only in Global, a `:site` one only on a site, a `:global` one is
  read on a site and written in Global alone, and a `:user` one is the actor's own preference.

  A dashboard widget's settings are always the actor's own (`MishkaCmsCore.Dashboard.Widget`), on
  any site and for a master alike: the twins of the widget actions take no `site_id`, and only the
  widgets the actor may see are listed or written.

  ## Who may

  Anyone under the request's admin surface reaches the actions; each setting is then the actor's
  only when they may write it (`MishkaCmsCore.Settings.writable?/2`), and a read lists only those,
  as the page shows only those. The test email takes the right to change the email provider, and
  the captcha test the right to change the captcha provider, and redrawing the share cards the
  right to change the site's logo, which every card shows.

  ## Strict

  A save is checked whole before anything is written: a key no definition declares, one the actor
  may not write, one read-only in the scope, a value its definition refuses (a number out of its
  bounds, a choice off its list) or a save that would shut the actor out of signing in
  (`MishkaCmsCore.Accounts.AuthGate.locks_out?/3`) refuses the save, naming each key, and writes
  nothing. A value equal to the stored one is not written again.

  ## Secrets

  A `:secret` setting is never answered. A read says only whether one is stored (`:set`,
  `:unset`, or `:unreadable` for one sealed under an older server key); an empty secret in a save
  keeps the stored one; `:clear_secret` removes it.
  """
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Runtime,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Actions.SiteSettings
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    action :read, :map do
      description "The settings of the site the actor may change, each with its key, type, value and whether it can be changed here; a secret says only whether one is stored. category narrows them to one tab of the settings page."
      argument :category, :string, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :read}
    end

    action :master_read, :map do
      description "The settings of one site (site_id) or the Global ones (no site_id) the master may change, as read does (master only)."
      argument :site_id, :uuid
      argument :category, :string, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :read}
    end

    action :put, :map do
      description "Saves settings of the site: values maps each key to its new value. The whole save is refused, and nothing written, when a key is unknown, read-only here, not the actor's to change, its value is refused by its definition, or it would shut the actor out of signing in. An empty secret keeps the stored one. Answers the keys saved and the ones left as they were."
      argument :values, :map, allow_nil?: false
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :put}
    end

    action :master_put, :map do
      description "Saves settings of one site (site_id) or the Global ones (no site_id), as put does (master only)."
      argument :site_id, :uuid
      argument :values, :map, allow_nil?: false
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :put}
    end

    action :clear_secret, :map do
      description "Removes a stored secret of the site, such as a provider's API key, so whatever used it stops until a new one is saved."
      argument :key, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 200]
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :clear_secret}
    end

    action :master_clear_secret, :map do
      description "Removes a stored secret of one site (site_id) or the Global one (no site_id), as clear_secret does (master only)."
      argument :site_id, :uuid
      argument :key, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 200]
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :clear_secret}
    end

    action :reset, :map do
      description "Puts settings of the site back to their defaults, checked as a save is. A secret is cleared with clear_secret instead."

      argument :keys, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 200, items: [min_length: 1, max_length: 200]]

      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :reset}
    end

    action :master_reset, :map do
      description "Puts settings of one site (site_id) or the Global ones (no site_id) back to their defaults, as reset does (master only)."
      argument :site_id, :uuid

      argument :keys, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 200, items: [min_length: 1, max_length: 200]]

      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :reset}
    end

    action :send_test_email, :map do
      description "Sends a test email to one address through the site's email provider and waits for the provider's answer, recorded in the email history. Answers the provider's message id."

      argument :to, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 320]

      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :send_test_email}
    end

    action :master_send_test_email, :map do
      description "Sends a test email through one site's provider (site_id) or the Global one (no site_id), as send_test_email does (master only)."
      argument :site_id, :uuid

      argument :to, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 320]

      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :send_test_email}
    end

    action :test_captcha, :map do
      description "Checks the site's captcha keys with a token solved on its captcha, the check a form makes, and answers whether the provider accepted it and what it said. The token is spent either way."
      argument :token, :string, constraints: [max_length: 4096]
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :test_captcha}
    end

    action :master_test_captcha, :map do
      description "Checks one site's captcha keys (site_id), or with no site_id the master site's, which the masters' own sign-in asks, as test_captcha does (master only)."
      argument :site_id, :uuid
      argument :token, :string, constraints: [max_length: 4096]
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :test_captcha}
    end

    action :redraw_share_cards, :map do
      description "Draws every share card of the site again over its old file, in the background, one at a time; producer (an app name, such as mishka_blog) narrows it to that producer's cards. Takes the right to change the site's logo. Answers the sites queued."
      argument :producer, :string, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :redraw_share_cards}
    end

    action :master_redraw_share_cards, :map do
      description "Draws every share card of one site (site_id), or of every active site (no site_id), again, as redraw_share_cards does (master only)."
      argument :site_id, :uuid
      argument :producer, :string, constraints: [min_length: 1, max_length: 100]
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :redraw_share_cards}
    end

    action :languages, :map do
      description "The languages the site publishes in, in its order, its first being its default, each with its name and writing direction; how its addresses name a language (url_mode: prefix_others or prefix_all); and the languages this CMS allows (empty: any) and requires on every site."
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :languages}
    end

    action :master_languages, :map do
      description "The languages one site (site_id) or the Global setting (no site_id) publishes in, as languages answers (master only)."
      argument :site_id, :uuid
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :languages}
    end

    action :put_languages, :map do
      description "Sets the languages the site publishes in, its first being its default, and, with url_mode, how its addresses name a language. Checked as a save of those settings is: a code that is not a language, or one this CMS does not allow, refuses the save; a language every site requires stays. Answers the keys saved and the ones left as they were."

      argument :languages, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 100, items: [min_length: 2, max_length: 35]]

      argument :url_mode, :atom, constraints: [one_of: [:prefix_others, :prefix_all]]
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :put_languages}
    end

    action :master_put_languages, :map do
      description "Sets the languages of one site (site_id) or the Global ones (no site_id), as put_languages does (master only)."
      argument :site_id, :uuid

      argument :languages, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 100, items: [min_length: 2, max_length: 35]]

      argument :url_mode, :atom, constraints: [one_of: [:prefix_others, :prefix_all]]
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :put_languages}
    end

    action :widget_settings, {:array, :map} do
      description "The actor's own settings of each dashboard widget they may see: the widget's id and title, and each setting's key, type, label, value, default and the options or bounds it takes. Nobody else sees or changes them."
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :widget_settings}
    end

    action :master_widget_settings, {:array, :map} do
      description "A master's own dashboard widget settings, as widget_settings answers (master only)."
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :widget_settings}
    end

    action :put_widget_settings, :map do
      description "Saves the actor's own settings of one dashboard widget (widget, its id): values maps each setting's key to its new value. The whole save is refused, and nothing written, when the widget is not one the actor may see, a key is not one it declares or a value is not one it takes. Answers the widget and the keys saved."
      argument :widget, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 200]
      argument :values, :map, allow_nil?: false
      validate {TenantContext, require_master: false}
      run {SiteSettings, step: :put_widget_settings}
    end

    action :master_put_widget_settings, :map do
      description "Saves a master's own settings of one dashboard widget, as put_widget_settings does (master only)."
      argument :widget, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 200]
      argument :values, :map, allow_nil?: false
      validate {TenantContext, require_master: true}
      run {SiteSettings, step: :put_widget_settings}
    end
  end

  policies do
    # THE PAGE'S DOOR: anyone under the request's admin surface. Which settings are theirs is each
    # setting's own permission, asked setting by setting in the action, as the page asks it.
    policy always() do
      access_type :strict
      authorize_if {AccessPermissions, under: :surface}
    end

    policy action([
             :master_read,
             :master_put,
             :master_clear_secret,
             :master_reset,
             :master_send_test_email,
             :master_test_captcha,
             :master_languages,
             :master_put_languages,
             :master_widget_settings,
             :master_put_widget_settings,
             :master_redraw_share_cards
           ]) do
      authorize_if actor_attribute_equals(:site_id, nil)
    end
  end

  multitenancy do
    strategy :context
    global? true
  end
end
