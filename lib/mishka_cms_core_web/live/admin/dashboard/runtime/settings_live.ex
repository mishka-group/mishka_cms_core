# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.SettingsLive do
  @moduledoc """
  The CMS settings admin page: a left rail of category tabs and a content panel whose fields are
  rendered dynamically from `MishkaCmsCore.Settings` definitions, one input per setting by its
  `type`. The markup lives in the co-located `settings_live.html.heex`.

  Settings are multitenant (see `MishkaCmsCore.Runtime.Setting`). A **master** admin picks a scope —
  "Global" (the value for every site) or a specific site — from the header, and opens on the site
  they picked in the top bar (`MishkaCmsCore.Accounts.AdminSite`), else on Global; a **tenant**
  admin is locked to their own site. The scope is in the address too (`?site=<id>`, `?site=global`)
  where it is not the one the page opened on, so Back returns to the list a site was opened from; the
  parameter is read for a master alone and only names a site there is.

  In Global a master also sees what every site has: under the form for every site, the settings a
  site may hold itself are a list with one row a site
  (`MishkaCmsCoreWeb.Live.Admin.Components.SiteRows`), one section of the tab at a time, read from the
  definitions (`MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.SettingsSites`), so an extension's
  settings are in it unchanged. A row's Change opens the tab for that site; its Reset takes the
  site's own value away and touches neither the value for every site nor another site. A tab whose
  settings all live on a site has the list alone.

  Each setting declares a `scope`: `:global` settings are editable only in
  the Global view (shown read-only to a site), `:master` settings are Global-only and hidden from a
  site entirely, `:site` settings only in a site view, and `:both` (a global default a site may
  override) in either, and one declared `editable?: false` is read-only to everyone. On the master
  site a setting declared `written_by: :master_on_master_site` is a master's to change
  (`MishkaCmsCore.Settings.master_writes?/2`): its admins see it read-only. A setting is
  shown to whoever may write it (`MishkaCmsCore.Settings.writable?/2`): its declared `permission`, or
  `admin:dashboard:setting` when it declares none. A tab left with nothing to show is not drawn, so a
  dashboard admin without the setting area sees their own Preferences alone.

  Saving goes through `Settings.put_as/4`, which carries the admin as the Ash actor so
  `MishkaCmsCore.Runtime.Setting`'s own policies decide which site's row they may write. Scope is
  encoded as `nil` for the Global view and a site uuid for a specific site's view, and `write_scope/1`
  clamps a tenant to their own site — but that clamp is a convenience, not the boundary: a submitted
  scope that is not theirs is refused by the resource whether or not the page catches it first.

  A save only writes what actually changed, and only fields the browser sent (an unticked checkbox
  being the one thing whose absence is meaningful), so editing one input on a crowded tab costs one
  write and one broadcast instead of one per field on the tab.

  The page is live for everyone watching it: `MishkaCmsCore.Runtime.Setting` publishes every write to
  `"setting:updated"`, which the page subscribes to. A master acts on all of it; a tenant discards
  the writes belonging to sites other than its own (`reaches?/2`), so a neighbour's save never moves
  their page. A broadcast is also ignored while the viewer is mid-edit (`dirty?`), so someone else's
  save never clobbers unsaved input.

  Settings are drawn in the order they are declared. A named `:group` is one section, where its first
  setting stands; settings with no group form runs between the named groups, which have no heading.
  A group whose settings declare `collapsed: true` (`MishkaCmsCore.Settings.define/3`) is drawn as a
  closed accordion titled by the group, whatever its settings hold. It opens by itself only when a
  setting in it was refused by the last save (`open_group?/2`), so the message under the field is
  in view, and once drawn it stays as the admin left it, through every later change of the page. A
  refused value is said under its field, whatever the tab.

  A setting that differs from what it would be without it has a Reset of its own beside its name
  (`changed?/3`). On a site it takes the site's own value away at once, as the tab's Reset does for
  every setting, and keeps what is typed in the other fields; in Global it fills the default in for
  Save. A secret has Remove instead, and one declared `reset: false` has neither.

  A `:secret` setting (a provider's API key) is never drawn back: its field is empty, says the
  last four characters of what is stored, and a save that leaves it empty keeps the stored one. The
  Email tab adds a test email to any address, through the site's provider, and the email history
  (`MishkaCmsCore.Mail.Delivery`), whose rows come in and change as emails go out and providers
  answer (the table's `realtime`, handed on by `MishkaGervaz.Table.Realtime.attach/1`). A site that
  can send no email says so above its settings, with the reason (`MishkaCmsCore.Mail.not_sending/1`)
  and whose sign-in links are not sent, and its tab is flagged. Masters' emails go out with the
  master site's settings (`MishkaCmsCore.Mail`), and the tab says so: to a master there and in
  Global, which has none of its own, and to the master site's admins, who see why they may read the
  settings and not change them, with no key, no Save and no test. The Security tab says the same of
  what else the masters' sign-in reads there: its providers, its two-step rule and its captcha.

  The SEO tab adds the Redraw share cards buttons (`MishkaCmsCoreWeb.Live.Admin.Components.ShareCardRedraw`)
  for whoever may change the site's logo: every share card of the scope — every active site in
  Global — and each producer's own, one row for each producer that answers
  `MishkaCmsCore.Runtime.ShareCard.targets_event/0`.

  See `MishkaCmsCore.Settings` and `MishkaCmsCore.Runtime.Setting`.
  """
  use MishkaCmsCore.ExtensionLiveView

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Captcha
  alias MishkaCmsCore.Captcha.Widget
  alias MishkaCmsCore.Mail
  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.{Idna, Languages, ShareCard}
  alias MishkaCmsCore.Runtime.Resources.Actions.SiteSettings
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  alias MishkaCmsCoreWeb.Live.Admin.Components.{
    MediaField,
    SearchPicker,
    SecurityCards,
    SettingsPanels,
    ShareCardRedraw,
    SiteRows
  }

  alias MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.SettingsSites

  alias Phoenix.LiveView.JS

  @site_rows "settings-sites"

  @input_class "w-full rounded-xl border border-[#ecebe6] bg-[#faf9f6] text-[13.5px] font-medium text-[#1b1a18] outline-none transition focus:border-[#c3c1f0] focus:bg-white focus:shadow-[0_0_0_3px_rgba(91,87,214,0.1)] disabled:cursor-not-allowed disabled:bg-[#f2f1ec] disabled:text-[#9a978f]"

  @category_meta %{
    "general" =>
      {gettext_noop("General"), gettext_noop("Basic system settings and preferences"),
       "hero-shield-check"},
    "security" =>
      {gettext_noop("Security"),
       gettext_noop("Sign-in limits, closing sign-in or registration, and who still gets in"),
       "hero-lock-closed"},
    "notifications" =>
      {gettext_noop("Notifications"), gettext_noop("Alert preferences and channels"), "hero-bell"},
    "email" =>
      {gettext_noop("Email"), gettext_noop("Provider, sender, test email and history"),
       "hero-envelope"},
    "media" =>
      {gettext_noop("Media"),
       gettext_noop("What uploaded pictures keep of their metadata, and where files are stored"),
       "hero-photo"},
    "seo" =>
      {gettext_noop("SEO"), gettext_noop("Search engines, robots.txt and the sitemap"),
       "hero-magnifying-glass"},
    "data_backup" =>
      {gettext_noop("Data & Backup"), gettext_noop("Data management and backups"),
       "hero-circle-stack"},
    "blog" =>
      {gettext_noop("Blog"), gettext_noop("Blog extension settings"), "hero-document-text"},
    "document" =>
      {gettext_noop("Documents"), gettext_noop("Document extension settings"), "hero-folder"},
    "sidebar" =>
      {gettext_noop("Sidebar"), gettext_noop("Order and hide the admin navigation"),
       "hero-bars-3"},
    "preferences" =>
      {gettext_noop("Preferences"), gettext_noop("Your personal settings — only you see these"),
       "hero-user-circle"}
  }

  @impl true
  def mount(_params, _session, socket) do
    # Re-aggregate definitions: an extension's `settings:register` plugin may finish registering
    # AFTER the boot-time load ran, so refresh here (rare, admin-only page) to surface it reliably.
    Settings.load_definitions()
    user = socket.assigns[:current_user]
    master? = master?(user)
    categories = categories(user)

    new_socket =
      socket
      |> assign(page_title: gettext("Settings"))
      |> assign(master?: master?, categories: categories, active_tab: nil, active_panel: nil)
      |> assign(panels: SettingsPanels.collect(user, categories))
      |> assign(security_cards: SecurityCards.collect())
      |> assign(opening_scope: first_scope(master?, user), site_section: nil)
      |> follow_top_bar(user)
      |> assign(can_redraw_cards?: can_redraw_cards?(user))
      |> subscribe_settings()
      |> MishkaGervaz.Table.Realtime.attach()

    {:ok, new_socket}
  end

  # A master opens on the site they picked in the top bar (`AdminSite`), else on Global, and may
  # switch scope from there; a tenant is on its own site for good.
  defp first_scope(true, user) do
    case AdminSite.chosen(user) do
      "all" -> nil
      site_id -> site_id
    end
  end

  defp first_scope(false, user), do: user.site_id

  # The top bar's switcher hands its pick to a page that says which site it shows, so a site named in
  # this page's address gives way to the pick.
  defp follow_top_bar(%{assigns: %{master?: true}} = socket, user),
    do: assign(socket, :admin_site, AdminSite.chosen(user))

  defp follow_top_bar(socket, _tenant), do: socket

  # `"setting:updated"` carries EVERY write — global rows and all sites' — so one subscription is the
  # whole feed and `reaches?/2` decides what this viewer may act on, and `"setting:destroyed"` every
  # site value a reset took away. The resource's per-site topics are strict subsets of these, so
  # subscribing to them as well would only deliver a tenant's own writes twice.
  defp subscribe_settings(socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "setting:updated")
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "setting:destroyed")
    end

    socket
  end

  # Personal "Preferences" always sits last; a tab whose every setting is permission-gated away or
  # out of scope never renders at all.
  defp categories(user) do
    {prefs, others} =
      Settings.definitions()
      |> Enum.filter(&(permitted?(&1, user) and in_reach?(&1, user)))
      |> Enum.map(& &1.category)
      |> Enum.uniq()
      |> Enum.split_with(&(&1 == "preferences"))

    others ++ prefs
  end

  defp permitted?(definition, user), do: Settings.writable?(definition, user)

  # A tenant's scope is its own site for good, so what no site sees is out of its reach; a master
  # (`site_id` nil) may switch to any scope; anybody else reaches nothing.
  defp in_reach?(definition, %{site_id: site_id} = user) when is_binary(site_id),
    do: SiteSettings.reach(definition, site_id, user) != :hidden

  defp in_reach?(_definition, %{site_id: nil}), do: true
  defp in_reach?(_definition, _nobody), do: false

  # The active tab lives in the URL (`?tab=<category>`) so a tab is linkable/bookmarkable and the
  # back button works. An unknown/absent tab falls back to the first category.
  @impl true
  def handle_params(params, _uri, socket) do
    tabs = socket.assigns.categories ++ Enum.map(socket.assigns.panels, & &1.id)
    tab = if params["tab"] in tabs, do: params["tab"], else: List.first(tabs)

    new_socket =
      socket
      |> assign(:active_scope, asked_scope(params["site"], socket.assigns))
      |> select_tab(tab)

    {:noreply, new_socket}
  end

  # THE ADDRESS NAMES A SCOPE FOR A MASTER ALONE, and only one there is: a site's admin stays on
  # their own site whatever it says.
  defp asked_scope("global", %{master?: true}), do: nil

  defp asked_scope(site_id, %{master?: true, opening_scope: opening}) when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{id: id}} -> id
      {:error, :not_found} -> opening
    end
  end

  defp asked_scope(_site, %{opening_scope: opening}), do: opening

  # Where a tab is for `scope`, which the address leaves out while it is the one the page opens on.
  defp settings_path(opening, tab, opening), do: address(tab: tab)
  defp settings_path(_opening, tab, nil), do: address(tab: tab, site: "global")
  defp settings_path(_opening, tab, site_id), do: address(tab: tab, site: site_id)

  defp address(params), do: "/admin/dashboard/settings?" <> URI.encode_query(params)

  @impl true
  def handle_event("switch_scope", %{"scope" => scope}, %{assigns: %{master?: true}} = socket) do
    asked = if scope == "", do: "global", else: scope
    %{opening_scope: opening, active_tab: tab} = socket.assigns
    path = settings_path(opening, tab, asked_scope(asked, socket.assigns))
    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("switch_scope", _params, socket), do: {:noreply, socket}

  def handle_event(
        "site_section",
        %{"section" => id},
        %{assigns: %{site_sections: sections}} = socket
      ) do
    chosen = Enum.find(sections, socket.assigns.site_section, &(&1.id == id))
    {:noreply, assign(socket, :site_section, chosen)}
  end

  # A number typed outside its setting's bounds shows its error as it is typed, not first on save.
  def handle_event("validate", %{"settings" => params}, socket) do
    merged = Map.merge(socket.assigns.form.params, params)

    errors =
      socket.assigns.field_errors
      |> Map.drop(Map.keys(params))
      |> Map.merge(out_of_bounds(params, socket.assigns.fields))

    {:noreply,
     assign(socket, dirty?: true, field_errors: errors, form: to_form(merged, as: :settings))}
  end

  # A choice of a searched list reaches the form as the field's own change does.
  def handle_event("pick:" <> key, %{"value" => value}, socket),
    do: handle_event("validate", %{"settings" => %{key => value}}, socket)

  # A save that would shut the admin making it out — sign them out, or leave them unable to sign in
  # again — is refused whole by the save action, judged on the tab as it will stand, before anything
  # is written.
  def handle_event("save", %{"settings" => params}, socket),
    do: save(params, socket, write_scope(socket))

  def handle_event("clear_secret", %{"key" => key}, socket) do
    case clear_secret(socket, write_scope(socket), key) do
      {:ok, _cleared} ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The key was removed."))
         |> select_tab(socket.assigns.active_tab)}

      {:error, _refused} ->
        {:noreply, put_flash(socket, :error, gettext("The key could not be removed."))}
    end
  end

  def handle_event("send_test_email", %{"to" => to}, socket) do
    case send_test_email(socket, write_scope(socket), to) do
      {:ok, _sent} ->
        {:noreply, put_flash(socket, :success, gettext("Test email sent to {$to}.", to: to))}

      {:error, %Ash.Error.Forbidden{}} ->
        {:noreply, socket}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, gettext("Not sent: {$why}", why: why(error)))}
    end
  end

  # A TEST SPENDS ITS TOKEN, passed or not, so the box asks for a fresh check either way.
  def handle_event("test_captcha", params, socket) do
    token = get_in(params, ["captcha", "captcha_token"])
    socket = push_event(socket, "mishka:captcha:reset", %{})

    case test_captcha(socket, write_scope(socket), token) do
      {:ok, %{passed: true, message: text}} -> {:noreply, put_flash(socket, :success, text)}
      {:ok, %{passed: false, message: text}} -> {:noreply, put_flash(socket, :error, text)}
      {:error, _refused} -> {:noreply, socket}
    end
  end

  # ON A SITE, RESET TAKES THE SITE'S OWN VALUES AWAY at once, so the tab reads the Global values
  # again rather than keeping the defaults as the site's own; in Global it fills the defaults in for
  # Save. Neither touches a secret or a setting declared `reset: false`.
  def handle_event("reset", _params, socket) do
    case write_scope(socket) do
      site_id when is_binary(site_id) -> reset_site(socket, site_id)
      _global -> {:noreply, fill_defaults(socket)}
    end
  end

  def handle_event("reset_setting", %{"key" => key}, socket) do
    with %{} = definition <- resettable(socket, key),
         site_id when is_binary(site_id) <- write_scope(socket) do
      reset_one(socket, site_id, definition)
    else
      :not_here -> {:noreply, socket}
      nil -> {:noreply, fill_default(socket, key)}
    end
  end

  @doc """
  A setting changed somewhere. The global `setting:updated` topic carries EVERY site's writes, so a
  tenant drops the ones outside its reach (`reaches?/2`) rather than re-reading for a site it cannot
  see. A refresh is also skipped mid-edit so a broadcast never clobbers unsaved input.
  """
  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{topic: "setting:" <> _} = broadcast, socket) do
    if socket.assigns.site_section, do: SiteRows.refresh(@site_rows)

    if socket.assigns.dirty? or !reaches?(socket, broadcast),
      do: {:noreply, socket},
      else: {:noreply, select_tab(socket, socket.assigns.active_tab)}
  end

  # A security card changed what the others show — two-step turned on, say, so recovery codes can be
  # made now. See `SecurityCards`.
  def handle_info(:account_security_changed, socket) do
    SecurityCards.refresh(socket.assigns.security_cards)
    {:noreply, socket}
  end

  def handle_info({:admin_site_chosen, _chosen}, %{assigns: %{active_tab: tab}} = socket),
    do: {:noreply, push_navigate(socket, to: address(tab: tab), replace: true)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # A master reaches every site; a tenant reaches the global rows (`site_id` nil) and its own only.
  # A payload without a resolvable site (a hand-sent broadcast, a plugin ping) is always let through.
  defp reaches?(%{assigns: %{master?: true}}, _broadcast), do: true

  defp reaches?(socket, %{payload: %{data: %{site_id: site_id}}}) when not is_nil(site_id),
    do: site_id == socket.assigns.current_user.site_id

  defp reaches?(_socket, _broadcast), do: true

  defp select_tab(socket, nil) do
    assign(socket,
      active_tab: nil,
      active_panel: nil,
      fields: [],
      site_sections: [],
      site_section: nil,
      own: nil,
      form: to_form(%{}, as: :settings),
      field_errors: %{},
      secret_hints: %{},
      dirty?: false,
      attention: %{},
      captcha_test_id: nil,
      captcha_none: nil,
      mail_none: nil,
      note: nil,
      share_card_producers: []
    )
  end

  defp select_tab(socket, tab) do
    fields = visible_fields(socket, tab)

    values =
      Map.new(fields, fn {definition, _editable} ->
        {definition.key, read_value(socket, definition)}
      end)

    sections = site_sections(socket, tab)

    assign(socket,
      active_tab: tab,
      active_panel: Enum.find(socket.assigns.panels, &(&1.id == tab)),
      fields: fields,
      site_sections: sections,
      site_section: kept_section(socket.assigns.site_section, sections),
      field_groups: group_fields(fields),
      own: own_keys(socket.assigns.active_scope, fields),
      form: to_form(values, as: :settings),
      field_errors: %{},
      secret_hints: secret_hints(socket, fields),
      dirty?: false,
      attention: attention_map(socket),
      captcha_test_id: captcha_test_id(socket, tab),
      captcha_none: captcha_none(socket, tab),
      mail_none: mail_none(socket, tab),
      note: note(socket, tab),
      share_card_producers: share_card_producers(socket, tab)
    )
  end

  # The list of every site is a master's in Global alone.
  defp site_sections(%{assigns: %{master?: true, active_scope: nil, current_user: user}}, tab),
    do: SettingsSites.sections(tab, user)

  defp site_sections(_socket, _tab), do: []

  defp kept_section(%{id: id}, [first | _more] = sections),
    do: Enum.find(sections, first, &(&1.id == id))

  defp kept_section(_none, sections), do: List.first(sections)

  defp site_rows(%{definitions: listed}, sections, user, change) do
    tab = Enum.flat_map(sections, & &1.definitions)
    &SettingsSites.rows(&1, listed, tab: tab, user: user, change: change)
  end

  # The reset of a row: the master's own action on the site the row was drawn for, which says again
  # who may.
  defp reset_row(user) do
    fn site_id, key ->
      case Runtime.master_reset_site_settings(site_id, [key], actor: user) do
        {:ok, _reset} -> :ok
        {:error, _refused} -> {:error, gettext("This setting could not be reset.")}
      end
    end
  end

  # The producers whose cards the SEO tab may redraw one by one: whoever answers the targets event.
  defp share_card_producers(socket, "seo") do
    if socket.assigns.can_redraw_cards?,
      do: ShareCard.producers(socket.assigns.active_scope),
      else: []
  end

  defp share_card_producers(_socket, _tab), do: []

  # THE TEST BOX IS DRAWN AFRESH for each scope and each change of its provider or keys: the hook
  # owns the box (`phx-update="ignore"`), so another configuration needs another element.
  defp captcha_test_id(%{assigns: %{active_scope: nil}}, _tab), do: nil

  defp captcha_test_id(socket, "security") do
    case Captcha.browser(socket.assigns.active_scope, :test, Languages.spoken()) do
      nil -> nil
      browser -> "captcha-test-#{:erlang.phash2({socket.assigns.active_scope, browser})}"
    end
  end

  defp captcha_test_id(_socket, _tab), do: nil

  # WHY THE TEST BOX DRAWS NO CHECK: no provider chosen, a key missing, a provider gone.
  defp captcha_none(%{assigns: %{active_scope: site_id}}, "security") when is_binary(site_id),
    do: Captcha.not_asked(site_id)

  defp captcha_none(_socket, _tab), do: nil

  # WHY THE SITE CAN SEND NO EMAIL, as saved: no provider chosen, one that is gone, a key missing.
  defp mail_none(%{assigns: %{active_scope: site_id}}, "email") when is_binary(site_id),
    do: Mail.not_sending(site_id)

  defp mail_none(_socket, _tab), do: nil

  # WHOSE SETTINGS THE MASTERS' OWN SIGN-IN AND EMAILS USE, where the admin would wonder, as the
  # tab's name and `:per_site` in Global, `:masters_too` for a master on the master site,
  # `:master_only` for that site's admins.
  defp note(%{assigns: %{active_scope: nil}}, "email"), do: {:mail, :per_site}
  defp note(socket, "email"), do: masters_note(socket, :mail, "mailer.provider")
  defp note(socket, "security"), do: masters_note(socket, :security, "security.captcha.provider")
  defp note(_socket, _tab), do: nil

  defp masters_note(%{assigns: %{active_scope: site_id, master?: master?}}, tab, key) do
    case {Settings.master_writes?(key, site_id), master?} do
      {true, true} -> {tab, :masters_too}
      {true, false} -> {tab, :master_only}
      {false, _master?} -> nil
    end
  end

  # What the page may say about a stored secret: its last four characters, never more — or that it
  # can no longer be read (`MishkaCmsCore.Settings.secret_hint/2`). Whoever may not change it is
  # told only that there is one.
  defp secret_hints(socket, fields) do
    for {%{type: :secret} = definition, editable} <- fields,
        into: %{},
        do: {definition.key, secret_hint(definition.key, socket.assigns.active_scope, editable)}
  end

  defp secret_hint(key, scope, true), do: Settings.secret_hint(key, scope)
  defp secret_hint(key, scope, false), do: Settings.secret_hint(key, scope) && :kept

  # Redrawing the share cards is the card settings' own: whoever may change the site's logo may.
  defp can_redraw_cards?(user) do
    case Settings.definition("site.logo") do
      nil -> false
      definition -> Settings.writable?(definition, user)
    end
  end

  # What a producer is called: its application's description, else its name.
  defp producer_label(producer) do
    Enum.find_value(Application.loaded_applications(), producer, fn {app, description, _vsn} ->
      Atom.to_string(app) == producer and description != [] and List.to_string(description)
    end)
  end

  # A tab is flagged while any setting it shows still holds a placeholder default the admin is
  # expected to replace (`attention_on_default` — see `MishkaCmsCore.Settings.define/3`), or a key
  # the server can no longer read, and Email while the site can send none. A setting the admin may
  # only read flags nothing: it is not theirs to put right.
  defp attention_map(socket) do
    Map.new(socket.assigns.categories, &{&1, attention?(socket, &1)})
  end

  # A KEY THE SERVER CAN NO LONGER READ flags its tab too: whatever used it has stopped.
  defp attention?(socket, category) do
    is_binary(mail_none(socket, category)) or
      socket |> visible_fields(category) |> Enum.any?(&flagged?(socket, &1))
  end

  defp flagged?(_socket, {_definition, false}), do: false

  defp flagged?(socket, {definition, true}) do
    (definition.attention_on_default and read_value(socket, definition) == definition.default) or
      (definition.type == :secret and
         Settings.secret_hint(definition.key, socket.assigns.active_scope) == :unreadable)
  end

  defp secret_placeholder(last) when is_binary(last),
    do: gettext("Saved, ends in {$last} — type a new one to replace it", last: last)

  defp secret_placeholder(:unreadable),
    do: gettext("Saved with an older server key — type it again")

  defp secret_placeholder(:kept), do: gettext("Saved")
  defp secret_placeholder(nil), do: gettext("Not set")

  # The value the scope in view holds, as the save action compares it (`SiteSettings.current/3`): the
  # user's own for a `:user` setting, `""` for a stored secret, which never goes into the form.
  defp read_value(socket, definition),
    do: SiteSettings.current(definition, socket.assigns.active_scope, socket.assigns.current_user)

  defp own_keys(site_id, fields) when is_binary(site_id) do
    for {%{key: key}, true} <- fields,
        Settings.get_own(key, :__none__, site_id) != :__none__,
        into: MapSet.new(),
        do: key
  end

  defp own_keys(nil, _fields), do: nil

  # Whether the global value holds an OR-ed setting on for the site in view, whatever the site set.
  defp held_globally?(%{resolve: :any} = definition, site_id) when is_binary(site_id),
    do: Settings.get(definition.key, definition.default) == true

  defp held_globally?(_definition, _scope), do: false

  # Split the visible fields into `{section, fields}` in the order they are declared. A section is
  # `{:group, name}` for a named group — one section, where its first field stands, however far
  # apart its fields are declared — or `{:ungrouped, n}` for a run of fields with no group, which
  # a named group's field ends: a tab that declares title, logo, a group, then more ungrouped
  # fields draws two runs around the group, numbered from 1 in the order they are drawn.
  defp group_fields(fields) do
    fields
    |> Enum.reduce([], &place_field/2)
    |> Enum.map(fn {section, fields} -> {section, Enum.reverse(fields)} end)
    |> Enum.reverse()
  end

  defp place_field({%{group: nil}, _} = field, [{{:ungrouped, _} = run, fields} | sections]),
    do: [{run, [field | fields]} | sections]

  defp place_field({%{group: nil}, _} = field, sections),
    do: [{{:ungrouped, Enum.count(sections, &run?/1) + 1}, [field]} | sections]

  defp place_field({%{group: group}, _} = field, sections) do
    section = {:group, group}

    if List.keymember?(sections, section, 0) do
      Enum.map(sections, fn
        {^section, fields} -> {section, [field | fields]}
        other -> other
      end)
    else
      [{section, [field]} | sections]
    end
  end

  defp run?({{:ungrouped, _}, _fields}), do: true
  defp run?({{:group, _}, _fields}), do: false

  # The sections and fields shown beside the tab's values as they stand on screen — a provider's
  # fields while it is the one chosen (`MishkaCmsCore.Settings.visible?/2`); a section left empty
  # goes too.
  defp shown_groups(field_groups, values) do
    for {section, fields} <- field_groups,
        shown =
          Enum.filter(fields, fn {definition, _editable} ->
            Settings.visible?(definition, values)
          end),
        shown != [],
        do: {section, shown}
  end

  # A named group is an accordion while any setting shown in it declares `collapsed: true`; a run
  # of ungrouped settings is never one.
  defp collapsible?({:group, _group}, fields),
    do: Enum.any?(fields, fn {definition, _editable} -> definition.collapsed == true end)

  defp collapsible?({:ungrouped, _n}, _fields), do: false

  # A group drawn as one table, a row per switch, while any setting shown in it declares
  # `layout: :table` and every row is a switch. A setting `:under` a switch is no row of its own: it
  # is drawn in that switch's row, below its description (`under/2`).
  defp table?(fields),
    do:
      Enum.any?(fields, fn {definition, _editable} -> definition.layout == :table end) and
        Enum.all?(rows(fields), fn {definition, _editable} -> definition.type == :boolean end)

  defp rows(fields),
    do: Enum.filter(fields, fn {definition, _editable} -> is_nil(definition.under) end)

  defp under(fields, key),
    do: Enum.filter(fields, fn {definition, _editable} -> definition.under == key end)

  # Whether an accordion is drawn open: the last save refused one of its settings, so the message
  # under the field is not hidden. It is the first draw only; the browser keeps what the admin did.
  defp open_group?(fields, errors),
    do: Enum.any?(fields, fn {definition, _editable} -> Map.has_key?(errors, definition.key) end)

  defp section_title({:group, group}), do: Settings.text(group)
  defp section_title({:ungrouped, _n}), do: nil

  # A section's id names the scope as well, so another site's view draws its own closed or open
  # rather than keeping the one the admin left in the last. The first run of ungrouped settings
  # is `settings-ungrouped`, the next `settings-ungrouped-2`.
  defp group_id({:ungrouped, 1}, _scope), do: "settings-ungrouped"
  defp group_id({:ungrouped, n}, _scope), do: "settings-ungrouped-#{n}"

  defp group_id({:group, group}, scope) do
    slug =
      group
      |> group_name()
      |> String.downcase()
      |> then(&Regex.replace(~r/[^\p{L}\p{N}]+/u, &1, "-"))
      |> String.trim("-")

    "settings-group-#{slug}-#{scope || "global"}"
  end

  defp group_name({msgid, _bindings}), do: msgid
  defp group_name(msgid), do: msgid

  # What this viewer may see in `tab`: whether they may write the setting gates it entirely, then the
  # active scope and the viewer decide editable vs read-only vs gone (`SiteSettings.reach/3`).
  defp visible_fields(socket, tab) do
    tab
    |> Settings.definitions()
    |> Enum.filter(&permitted?(&1, socket.assigns.current_user))
    |> Enum.flat_map(fn definition ->
      case SiteSettings.reach(
             definition,
             socket.assigns.active_scope,
             socket.assigns.current_user
           ) do
        :hidden -> []
        reach -> [{definition, reach == :editable}]
      end
    end)
  end

  # A per-field badge telling the admin the reach of each setting: only them, this site, or everyone.
  # THE SCOPE A SAVE HERE WRITES, which is what the badge says — read from the scope in view, not
  # from the scopes a setting allows: everything edited in the Global view is Global's, and in a
  # site's view only the settings a site may hold are "This site".
  defp reach(%{scope: :user}, _active), do: :user
  defp reach(_definition, nil), do: :global
  defp reach(%{scope: scope}, _site) when scope in [:global, :master], do: :global
  defp reach(_definition, _site), do: :site

  defp reach_label(:user), do: gettext("Just for you")
  defp reach_label(:global), do: gettext("Global")
  defp reach_label(:site), do: gettext("This site")
  defp reach_label(:by_master), do: gettext("Set by a master")

  defp reach_class(:user), do: "border-[#cdeadb] bg-[#e6f6ee] text-[#177a53]"
  defp reach_class(:global), do: "border-[#eceae4] bg-[#f2f1ec] text-[#8a877f]"
  defp reach_class(:site), do: "border-[#f0e2c4] bg-[#fbf1df] text-[#a5691a]"
  defp reach_class(:by_master), do: "border-[#eceae4] bg-[#f2f1ec] text-[#5c5a54]"

  # A setting its site's admin may only read, because the masters' sign-in reads it, says who sets it.
  defp shown_reach(definition, active, false) do
    case Settings.master_writes?(definition, active) do
      true -> :by_master
      false -> reach(definition, active)
    end
  end

  defp shown_reach(definition, active, true), do: reach(definition, active)

  # A FIELD NOT SHOWN IS NOT SAVED: the form sends nothing for it, and a missing switch would read as
  # off. A provider's keys stay as they were while another provider is chosen. What is sent goes to
  # the save action whole, which writes only what changed or nothing at all.
  defp save(params, socket, scope) do
    values = Map.merge(socket.assigns.form.params, params)

    submitted =
      for {definition, true} <- socket.assigns.fields,
          Settings.visible?(definition, values),
          {:ok, raw} <- [raw(params, definition)],
          into: %{},
          do: {definition.key, raw}

    case put_settings(socket, scope, submitted) do
      {:ok, _saved} ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("Settings saved."))
         |> select_tab(socket.assigns.active_tab)}

      {:error, error} ->
        {:noreply, socket |> refused(error) |> assign(form: to_form(values, as: :settings))}
    end
  end

  defp refused(socket, %Ash.Error.Invalid{errors: errors}) do
    case Enum.any?(errors, &(Map.get(&1, :message) == SiteSettings.locks_out())) do
      true ->
        put_flash(
          socket,
          :error,
          gettext(
            "This would shut you out too. Add your permission or email to Still allowed first."
          )
        )

      false ->
        socket
        |> put_flash(:error, gettext("Some settings could not be saved."))
        |> assign(
          field_errors: for(%{path: [key | _]} = error <- errors, into: %{}, do: said(key, error))
        )
    end
  end

  defp refused(socket, _error),
    do: put_flash(socket, :error, gettext("Some settings could not be saved."))

  # A refusal its setting's `:validate` said in a sentence keeps it for under the field; any other
  # shows the page's general words.
  defp said(key, %{message: message}) when is_binary(message) do
    case MishkaGervaz.Errors.sentence?(message) do
      true -> {key, message}
      false -> {key, true}
    end
  end

  defp said(key, _error), do: {key, true}

  defp field_error(message) when is_binary(message),
    do: Gettext.dgettext(MishkaCmsCore.Gettext, "errors", message)

  defp field_error(_refused),
    do: gettext("This value is not accepted. See the description below.")

  defp editable_any?(fields), do: Enum.any?(fields, fn {_definition, editable} -> editable end)

  defp raw(params, %{type: :boolean, key: key}), do: {:ok, Map.get(params, key)}
  defp raw(params, %{key: key}), do: Map.fetch(params, key)

  defp out_of_bounds(params, fields) do
    for {definition, true} <- fields,
        {:ok, raw} <- [Map.fetch(params, definition.key)],
        not SiteSettings.in_bounds?(definition, raw),
        into: %{},
        do: {definition.key, true}
  end

  # The page's writes and tests are `MishkaCmsCore.Runtime.SiteSetting`'s actions, the ones an agent
  # runs: a master's twin on the scope in view, a site admin's on their own site.
  defp reset_site(socket, site_id) do
    keys =
      for {definition, true} <- socket.assigns.fields, resets?(definition), do: definition.key

    case reset_settings(socket, site_id, keys) do
      {:ok, _reset} ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("This site's settings on this tab were reset."))
         |> select_tab(socket.assigns.active_tab)}

      {:error, error} ->
        {:noreply, refused(socket, error)}
    end
  end

  defp fill_defaults(socket) do
    values =
      Map.new(socket.assigns.fields, fn {definition, _editable} ->
        case resets?(definition) do
          true -> {definition.key, definition.default}
          false -> {definition.key, socket.assigns.form.params[definition.key]}
        end
      end)

    assign(socket, dirty?: true, form: to_form(values, as: :settings))
  end

  defp resettable(socket, key) do
    Enum.find_value(socket.assigns.fields, :not_here, fn {definition, editable} ->
      definition.key == key and editable and resets?(definition) and definition
    end)
  end

  defp reset_one(socket, site_id, %{key: key} = definition) do
    case reset_settings(socket, site_id, [key]) do
      {:ok, _reset} ->
        new_socket =
          socket
          |> put_flash(
            :success,
            gettext("“{$setting}” was reset.", setting: field_label(definition, site_id))
          )
          |> select_tab(socket.assigns.active_tab)
          |> keep_typed(socket.assigns, key)

        {:noreply, new_socket}

      {:error, error} ->
        {:noreply, refused(socket, error)}
    end
  end

  defp keep_typed(socket, %{dirty?: false}, _key), do: socket

  defp keep_typed(socket, before, key) do
    values = Map.merge(socket.assigns.form.params, Map.delete(before.form.params, key))

    assign(socket,
      dirty?: true,
      field_errors: Map.delete(before.field_errors, key),
      form: to_form(values, as: :settings)
    )
  end

  defp fill_default(%{assigns: assigns} = socket, key) do
    values = Map.put(assigns.form.params, key, Settings.definition(key).default)

    assign(socket,
      dirty?: true,
      field_errors: Map.delete(assigns.field_errors, key),
      form: to_form(values, as: :settings)
    )
  end

  defp changed?(%{scope: :user, default: default}, value, _own), do: differs?(value, default)
  defp changed?(%{default: default}, value, nil), do: differs?(value, default)
  defp changed?(%{key: key}, _value, own), do: MapSet.member?(own, key)

  defp differs?(value, default),
    do: to_string(input_value(value)) != to_string(input_value(default))

  defp resets?(%{type: :secret}), do: false
  defp resets?(definition), do: Map.get(definition, :reset, true)

  defp reset_settings(%{assigns: %{master?: true, current_user: user}}, scope, keys),
    do: Runtime.master_reset_site_settings(scope, keys, actor: user)

  defp reset_settings(%{assigns: %{current_user: user}}, scope, keys),
    do: Runtime.reset_site_settings(keys, actor: user, tenant: scope)

  defp put_settings(%{assigns: %{master?: true, current_user: user}}, scope, values),
    do: Runtime.master_put_site_settings(scope, values, actor: user)

  defp put_settings(%{assigns: %{current_user: user}}, scope, values),
    do: Runtime.put_site_settings(values, actor: user, tenant: scope)

  defp clear_secret(%{assigns: %{master?: true, current_user: user}}, scope, key),
    do: Runtime.master_clear_site_secret(scope, key, actor: user)

  defp clear_secret(%{assigns: %{current_user: user}}, scope, key),
    do: Runtime.clear_site_secret(key, actor: user, tenant: scope)

  defp send_test_email(%{assigns: %{master?: true, current_user: user}}, scope, to),
    do: Runtime.master_send_test_email(scope, to, actor: user)

  defp send_test_email(%{assigns: %{current_user: user}}, scope, to),
    do: Runtime.send_test_email(to, actor: user, tenant: scope)

  defp test_captcha(%{assigns: %{master?: true, current_user: user}}, scope, token),
    do: Runtime.master_test_captcha(scope, token, actor: user)

  defp test_captcha(%{assigns: %{current_user: user}}, scope, token),
    do: Runtime.test_captcha(token, actor: user, tenant: scope)

  # What the provider, or the address check, said about a test email that was not sent.
  defp why(%Ash.Error.Invalid{errors: [%{message: message} | _]}), do: message
  defp why(error), do: Exception.message(error)

  defp write_scope(%{assigns: %{master?: true, active_scope: scope}}), do: scope
  defp write_scope(%{assigns: %{current_user: %{site_id: site_id}}}), do: site_id

  # A page of the sites the master's scope picker offers, by name, whose name or host holds `search`:
  # every site, a switched-off one included and marked so, as its settings are still the master's
  # to manage. Read from `SiteState`, so it runs no query; Global stands above them, pinned.
  defp scope_sites(search, offset, limit) do
    %{sort: :name}
    |> SiteState.stream()
    |> Enum.map(&%{id: &1.id, label: site_label(&1), sub: Idna.display(&1.host)})
    |> SearchPicker.from_list(search, offset, limit)
  end

  defp site_label(%{name: name, active: false}), do: gettext("{$name} (inactive)", name: name)
  defp site_label(%{name: name}), do: name

  defp global_scope, do: [%{id: "global", label: gettext("Global")}]

  defp scope_label(nil), do: gettext("Global")

  defp scope_label(site_id) do
    case SiteState.get(site_id) do
      {:ok, site} -> site_label(site)
      {:error, :not_found} -> gettext("this site")
    end
  end

  defp master?(%{site_id: nil}), do: true
  defp master?(_), do: false

  defp field_name(definition), do: "settings[#{definition.key}]"

  # A picture chosen in Media Manager, or cleared, reaches the form as the field's own change does.
  defp pick(key), do: &JS.push("validate", value: %{"settings" => %{key => &1}})

  defp dom_id(key), do: String.replace(key, ".", "-")

  defp field_label(%{global_label: label}, nil) when not is_nil(label), do: Settings.text(label)
  defp field_label(definition, _scope), do: Settings.text(definition.label) || definition.key

  defp option_value({_label, value}), do: value
  defp option_value(value), do: value

  defp option_label({label, _value}), do: Settings.text(label)
  defp option_label(value) when is_binary(value), do: Settings.text(value)
  defp option_label(value), do: value

  # A searched list is a button; one nobody here may change is text.
  defp labelled(%{options: options} = definition, true) when is_function(options),
    do: "set-#{dom_id(definition.key)}-button"

  defp labelled(definition, _editable), do: "set-#{dom_id(definition.key)}"

  # A value the list does not hold any more is shown as it is stored.
  defp picked(definition, value) do
    Enum.find(definition.options.(), %{id: value, label: value}, &(&1.id == value))
  end

  defp html_input_type(:integer), do: "number"
  defp html_input_type(_), do: "text"

  # A `:list` is typed as the comma-separated text `Settings.cast/2` splits again. Handed to the
  # attribute as a list, HEEx would join it with spaces, and the save would read one entry.
  defp input_value(value) when is_list(value), do: Enum.join(value, ", ")
  defp input_value(value), do: value

  attr :definition, :map, required: true
  attr :editable, :boolean, required: true
  attr :form, :any, required: true
  attr :active_scope, :any, required: true
  attr :secret_hints, :map, required: true
  attr :field_errors, :map, required: true
  attr :current_user, :any, required: true
  attr :own, :any, required: true

  # One setting that is not a switch: its label, its input by type, a refused value's note and its
  # description — on its own, or under the table row of the switch it belongs to (`:under`).
  defp field(assigns) do
    ~H"""
    <div class="mb-2 flex flex-wrap items-center gap-[9px]">
      <label
        for={labelled(@definition, @editable)}
        class="flex flex-wrap items-center gap-[9px] text-[13px] font-semibold text-[#3a382f]"
      >
        {field_label(@definition, @active_scope)}
        <.scope_badge definition={@definition} active_scope={@active_scope} editable={@editable} />
      </label>
      <.reset_button
        definition={@definition}
        editable={@editable}
        active_scope={@active_scope}
        value={@form[@definition.key].value}
        own={@own}
      />
    </div>

    <%= cond do %>
      <% is_function(@definition.options, 0) -> %>
        <% option = picked(@definition, @form[@definition.key].value) %>
        <input type="hidden" name={field_name(@definition)} value={option.id} disabled={!@editable} />
        <.live_component
          :if={@editable}
          module={SearchPicker}
          id={"set-#{dom_id(@definition.key)}"}
          read={&SearchPicker.from_list(@definition.options.(), &1, &2, &3)}
          value={option.id}
          label={option.label}
          aria_label={field_label(@definition, @active_scope)}
          event={"pick:" <> @definition.key}
          param="value"
          class="h-[46px] rounded-xl px-[15px] text-[13px]"
        />
        <div
          :if={!@editable}
          id={"set-#{dom_id(@definition.key)}"}
          class={[input_class(), "flex h-[46px] items-center px-[15px] opacity-70"]}
        >
          {option.label}
        </div>
        <p
          :if={option[:sub]}
          id={"picked-#{dom_id(@definition.key)}"}
          dir="ltr"
          class="mt-2 text-start text-[12px] font-semibold text-[#6d6a63]"
        >
          {option.sub}
        </p>
      <% @definition.type == :select -> %>
        <div class="relative">
          <select
            id={"set-#{dom_id(@definition.key)}"}
            name={field_name(@definition)}
            disabled={!@editable}
            class={[
              input_class(),
              "h-[46px] appearance-none ps-[15px] pe-[34px]"
            ]}
          >
            <option
              :for={option <- @definition.options}
              value={option_value(option)}
              selected={
                to_string(@form[@definition.key].value) ==
                  to_string(option_value(option))
              }
            >
              {option_label(option)}
            </option>
          </select>
          <.icon
            name="hero-chevron-down"
            class="pointer-events-none absolute end-3 top-1/2 size-[14px] -translate-y-1/2 text-[#a8a5a0]"
          />
        </div>
      <% @definition.type == :secret -> %>
        <%!-- A stored secret is never drawn back: the field starts empty and
            says how the stored one ends; empty on save keeps it. What it holds
            is only what is being typed now, which the save then clears. --%>
        <div class="flex items-center gap-2.5">
          <input
            type="password"
            id={"set-#{dom_id(@definition.key)}"}
            name={field_name(@definition)}
            value={@form[@definition.key].value}
            autocomplete="new-password"
            disabled={!@editable}
            placeholder={secret_placeholder(@secret_hints[@definition.key])}
            class={[input_class(), "h-[46px] min-w-0 flex-1 px-[15px]"]}
          />
          <button
            :if={@editable && @secret_hints[@definition.key]}
            type="button"
            id={"clear-#{dom_id(@definition.key)}"}
            phx-click="clear_secret"
            phx-value-key={@definition.key}
            data-confirm={
              gettext("Remove “{$key}”? What uses it stops until a new one is saved.",
                key: field_label(@definition, @active_scope)
              )
            }
            class="h-[46px] shrink-0 rounded-xl border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-semibold text-[#c0473d] hover:bg-[#fdf3f1]"
          >
            {gettext("Remove")}
          </button>
        </div>
        <p
          :if={@secret_hints[@definition.key] == :unreadable}
          id={"unreadable-#{dom_id(@definition.key)}"}
          class="mt-2 text-[12px] font-semibold text-[#a5352c]"
        >
          {gettext(
            "This key was saved under an older server key (SECRET_KEY_BASE) and can no longer be read, so nothing uses it. Type it again and save."
          )}
        </p>
      <% @definition.type == :image -> %>
        <%!-- A picture: the address, and Media Manager to pick or upload one
              for the site in view. The Global view has no site's files to
              offer, so it takes an address alone. --%>
        <.live_component
          module={MediaField}
          id={"media-#{dom_id(@definition.key)}"}
          input_id={"set-#{dom_id(@definition.key)}"}
          name={field_name(@definition)}
          value={@form[@definition.key].value}
          field={@definition.key}
          form={nil}
          site_id={@active_scope}
          current_user={@current_user}
          accepts={:images}
          folder="site"
          placeholder="/uploads/…"
          disabled={!@editable}
          debounce="300"
          class={[input_class(), "h-[46px] px-[15px]"]}
          opened={nil}
          library={is_binary(@active_scope)}
          select={pick(@definition.key)}
        />
      <% @definition.type == :text -> %>
        <textarea
          id={"set-#{dom_id(@definition.key)}"}
          name={field_name(@definition)}
          rows="3"
          disabled={!@editable}
          class={[input_class(), "resize-y px-[15px] py-3.5 leading-relaxed"]}
        >{@form[@definition.key].value}</textarea>
      <% true -> %>
        <input
          type={html_input_type(@definition.type)}
          id={"set-#{dom_id(@definition.key)}"}
          name={field_name(@definition)}
          value={input_value(@form[@definition.key].value)}
          min={Map.get(@definition, :min)}
          max={Map.get(@definition, :max)}
          disabled={!@editable}
          class={[input_class(), "h-[46px] px-[15px]"]}
        />
    <% end %>

    <p
      :if={@field_errors[@definition.key]}
      id={"error-#{dom_id(@definition.key)}"}
      data-role="field-error"
      class="mt-2 text-[12px] font-semibold text-[#a5352c]"
    >
      {field_error(@field_errors[@definition.key])}
    </p>

    <p
      :if={@definition.description}
      class="mt-2 text-[12px] font-medium text-[#9a978f]"
    >
      {Settings.text(@definition.description)}
    </p>
    """
  end

  attr :definition, :map, required: true
  attr :editable, :boolean, required: true
  attr :active_scope, :any, required: true

  defp scope_badge(assigns) do
    assigns =
      assign(assigns,
        reach: shown_reach(assigns.definition, assigns.active_scope, assigns.editable)
      )

    ~H"""
    <span class={[
      "rounded-md border px-[7px] py-0.5 text-[9px] font-bold uppercase tracking-[0.08em]",
      reach_class(@reach)
    ]}>
      {reach_label(@reach)}
    </span>
    """
  end

  attr :definition, :map, required: true
  attr :editable, :boolean, required: true
  attr :active_scope, :any, required: true
  attr :value, :any, required: true
  attr :own, :any, required: true, doc: "the keys the site in view holds itself; `nil` in Global"

  defp reset_button(assigns) do
    ~H"""
    <button
      :if={@editable and resets?(@definition) and changed?(@definition, @value, @own)}
      type="button"
      id={"reset-#{dom_id(@definition.key)}"}
      phx-click="reset_setting"
      phx-value-key={@definition.key}
      data-confirm={reset_question(@definition, @active_scope)}
      aria-label={gettext("Reset {$setting}", setting: field_label(@definition, @active_scope))}
      class="inline-flex items-center gap-1 rounded-md px-1.5 py-0.5 text-[11.5px] font-semibold text-[#5b57d6] hover:bg-[#f2f1fc] pointer-coarse:min-h-11"
    >
      <.icon name="hero-arrow-path" class="size-[12px]" /> {gettext("Reset")}
    </button>
    """
  end

  defp reset_question(_definition, nil), do: nil
  defp reset_question(%{scope: :user}, _site_id), do: nil

  defp reset_question(%{scope: :both, resolve: resolve} = definition, site_id)
       when resolve != :own,
       do:
         gettext("Reset “{$setting}”? This site then uses the Global value.",
           setting: field_label(definition, site_id)
         )

  defp reset_question(definition, site_id),
    do:
      gettext("Reset “{$setting}” to its default on this site?",
        setting: field_label(definition, site_id)
      )

  attr :definition, :map, required: true
  attr :editable, :boolean, required: true
  attr :value, :any, default: nil

  # A boolean setting's switch. An `inverted` one is on while the stored value is false, so the
  # hidden field sends the value the switch means when it is off, and the box the one when on.
  defp switch(assigns) do
    assigns =
      assign(assigns,
        on: if(assigns.definition.inverted, do: "false", else: "true"),
        off: if(assigns.definition.inverted, do: "true", else: "false"),
        checked?: truthy?(assigns.value) != assigns.definition.inverted
      )

    ~H"""
    <label class={["relative inline-flex shrink-0", @editable && "cursor-pointer"]}>
      <input type="hidden" name={field_name(@definition)} value={@off} disabled={!@editable} />
      <input
        type="checkbox"
        id={"set-#{dom_id(@definition.key)}"}
        name={field_name(@definition)}
        value={@on}
        checked={@checked?}
        disabled={!@editable}
        class="peer sr-only"
      />
      <span class="flex h-[29px] w-[50px] items-center rounded-[20px] bg-[#d9d7d0] p-[3px] transition-colors after:size-[23px] after:rounded-full after:bg-white after:shadow-[0_1px_3px_rgba(0,0,0,0.25)] after:transition-transform peer-checked:bg-[#5b57d6] peer-checked:after:translate-x-[21px] rtl:peer-checked:after:-translate-x-[21px]"></span>
    </label>
    """
  end

  attr :note, :any, required: true

  # What the Email and Security tabs say at their top about the masters (`note/2`): a reason, in the
  # page's amber, to somebody it keeps from changing the settings; a line to a master.
  defp note_box(%{note: {tab, :master_only}} = assigns) do
    assigns = assign(assigns, tab: tab)

    ~H"""
    <div
      id={"#{@tab}-master-only"}
      role="note"
      class="rounded-[15px] border border-[#f3e3c3] bg-[#fdf8ee] px-[18px] py-[14px]"
    >
      <p class="m-0 flex items-center gap-2 text-[13.5px] font-bold text-[#8a5514]">
        <.icon name="hero-lock-closed" class="size-[16px] shrink-0" />
        {master_only_title(@tab)}
      </p>
      <p class="mb-0 mt-1 text-[12.5px] font-medium text-[#8a5a12]">
        {master_only_text(@tab)}
      </p>
    </div>
    """
  end

  defp note_box(%{note: {tab, _to_a_master}} = assigns) do
    assigns = assign(assigns, tab: tab)

    ~H"""
    <p
      id={"#{@tab}-note"}
      role="note"
      class="m-0 flex items-start gap-2 rounded-[15px] border border-[#dcdbf5] bg-[#f2f1fc] px-[18px] py-[14px] text-[12.5px] font-medium text-[#4f4bcc]"
    >
      <.icon name="hero-information-circle" class="mt-px size-[16px] shrink-0" />
      <span>{note_text(@note)}</span>
    </p>
    """
  end

  defp master_only_title(:mail), do: gettext("Only a master can change these settings")

  defp master_only_title(:security),
    do: gettext("Only a master can change some of these settings")

  defp master_only_text(:mail),
    do:
      gettext(
        "This site also sends the masters' sign-in emails, so only a master can change its email settings."
      )

  defp master_only_text(:security),
    do:
      gettext(
        "Masters sign in on this site too, so only a master can change its sign-in providers, its two-step sign-in and its captcha. They are marked Set by a master."
      )

  defp note_text({:security, :masters_too}),
    do:
      gettext(
        "Masters sign in with this site's providers, two-step sign-in and captcha too. Only a master can change them here."
      )

  defp note_text({:mail, :masters_too}),
    do:
      gettext(
        "Masters' sign-in and password reset emails go out with these settings too. Only a master can change them here."
      )

  defp note_text({:mail, :per_site}) do
    case SiteState.get_by_master!() do
      nil ->
        gettext("Each site sends email with its own settings, listed below.")

      site ->
        gettext(
          "Each site sends email with its own settings, listed below. Masters' own emails go out with the settings of {$site}.",
          site: site_label(site)
        )
    end
  end

  attr :id, :string, required: true
  attr :title, :string, default: nil
  attr :collapsible?, :boolean, default: false
  attr :open?, :boolean, default: false
  slot :inner_block, required: true

  # A group of fields under its heading; an accordion when `collapsible?`. The browser owns
  # `<details open>` after the first draw (`JS.ignore_attributes/1`), so a re-render of the form
  # never shuts what the admin opened.
  defp group_section(%{collapsible?: true} = assigns) do
    ~H"""
    <details
      id={@id}
      data-role="settings-group"
      open={@open?}
      phx-mounted={JS.ignore_attributes(["open"])}
      class="group rounded-[13px] border border-[#f0efea] bg-[#faf9f6]"
    >
      <summary class="flex cursor-pointer list-none items-center justify-between gap-3 rounded-[13px] px-[18px] py-4 outline-none focus-visible:shadow-[0_0_0_3px_rgba(91,87,214,0.18)] [&::-webkit-details-marker]:hidden">
        <span class="text-[10.5px] font-bold uppercase tracking-[0.13em] text-[#8a877f]">
          {@title}
        </span>
        <.icon
          name="hero-chevron-down"
          class="size-[14px] shrink-0 text-[#a8a5a0] transition-transform group-open:rotate-180"
        />
      </summary>
      <div class="border-t border-[#f0efea] bg-white p-[18px] rounded-b-[13px]">
        {render_slot(@inner_block)}
      </div>
    </details>
    """
  end

  defp group_section(assigns) do
    ~H"""
    <div id={@id} data-role="settings-section">
      <h3
        :if={@title}
        class="m-0 mb-[15px] text-[10.5px] font-bold uppercase tracking-[0.13em] text-[#a8a5a0]"
      >
        {@title}
      </h3>
      {render_slot(@inner_block)}
    </div>
    """
  end

  defp input_class, do: @input_class

  defp truthy?(value), do: value in [true, "true", "on"]

  defp category_icon(category), do: elem(meta(category), 2)
  defp category_label(category), do: category |> meta() |> elem(0) |> Settings.text()
  defp category_description(category), do: category |> meta() |> elem(1) |> Settings.text()

  defp meta(nil), do: {gettext_noop("Settings"), nil, "hero-cog-6-tooth"}

  defp meta(category) do
    Map.get(
      @category_meta,
      category,
      {Phoenix.Naming.humanize(category),
       {gettext_noop("{$category} settings"), category: Phoenix.Naming.humanize(category)},
       "hero-squares-2x2"}
    )
  end
end
