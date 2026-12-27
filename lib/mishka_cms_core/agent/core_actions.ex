# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.CoreActions do
  @moduledoc """
  The core's own actions an agent may call, on the `"agent:actions"` event
  (`MishkaCmsCore.Agent.Actions`): every action of `MishkaCmsCore.Runtime`,
  `MishkaCmsCore.Accounts`, `MishkaCmsCore.Notify`, `MishkaCmsCore.Mail` and
  `MishkaCmsCore.Activity.Domain`, less the ones below, each skipped with its reason. The
  hand-written operations of `MishkaCmsCore.Agent.Runtime` stay for their receipts; a derived map
  and an operation of the same name meet by that name.

  ## Left out

    * sign-in tokens, recovery codes and the identities a sign-in provider writes, whole;
    * the account's own sign-in, password and two-step actions, which only the person signing in
      runs, and the creates that take a new account's password (`create`, `tenant_create`): an
      agent makes an account with `invite`, and its owner sets the password from the email;
    * the paper trail's history rows, written by the trail and read through a record's
      `list_versions`;
    * the system's reads across every site (`read_any`, `get_any`), a preview link's token reads
      (`by_token`) and the stylesheet compiler's read;
    * what only the system writes: a template's registered words, a notification's delivery and an
      email's record, and their retention sweeps;
    * the raw setting rows, which an agent reads and writes through `MishkaCmsCore.Runtime.SiteSetting`
      instead, so every value is cast by its definition and a secret is never answered.

  A site's languages and a person's dashboard widget settings are `SiteSetting` actions too
  (`languages`, `put_languages`, `widget_settings`, `put_widget_settings`, each with its master
  twin), declared here like the rest. `Media`'s `upload_from_url` and `replace_from_url` ask first:
  the server downloads an address the agent names, through `MishkaCmsCore.Runtime.SafeFetch`.

  ## The installer's operations

  Installing or removing a runtime library, a plugin's lifecycle step and an extension's setup on
  a site have no resource, and no generic action is added for them: a library and a plugin change
  the code every site on the node runs, so no site's resource is theirs, and the extension's setup
  already runs one shared call (`MishkaCmsCore.Agent.Installer.install_extension/5`) that the
  dashboards and the operation both make. They stay the hand-written operations of
  `MishkaCmsCore.Agent.Installer` on `"agent:operations"`, with their receipts, and nothing here
  declares or skips them, as they are not actions of these domains.

  ## Reads

  The generic actions that only read are declared `reads`, so a reader treats them as reads: a
  site's settings (`read`, which says only whether a secret is stored, never its value or a hint
  of it), its languages and a person's widget settings, a runtime record's `status`, the UI kits
  and a kit's `plan`, a version's `preview_version`, the account's own `me`, a site's health card
  (`Site :health`), an extension's checks (`DoctorCheck :checks`, which repair nothing) and the
  activity log's totals (`ActivityEntry :counts`). A
  settings test (`test_captcha`, which spends its token at the provider) and a `compile` are not
  reads.

  ## Plain changes

  A generic action that makes a change its person makes again at any time is declared `changes`,
  so a reader runs it alone as a change, not as a permanent one that asks first: marking all of
  the caller's own notifications read (`Notification :mark_all_read`), as the bell does.

  ## Site users

  The activity log, a record's story, the grants of a site's accounts, the permissions there are
  and a site user's own site have no tenant of their own, and their reads keep a site user to their
  site; so these are open to site users too (`staff`), as the admin opens them: the log's reads,
  Skip and Bring back, `UserPermission`'s read, and `Permission`'s and `Site`'s `tenant_read` and
  `tenant_get`, and the site's health card with its job buttons.

  ## Rules

  What visitors see asks first; what they do not see yet runs alone. An agent works freely on a
  draft or on a record that is not active, and a person says yes when it goes live.

    * `:person` — what changes a person's sign-in or who is a master: removing a site for good (a
      master's alone, as the Sites page lets a master do it), removing or archiving a site,
      making a site the master, an account's removal, update (which may set its password),
      confirmation and turning off its authenticator; removing a record for good; and the captcha
      test, whose token only the widget in a person's browser hands out.
    * `:ask` while it is active — making or changing a page, layout, component, error page, JS
      hook, stylesheet or redirect: `{:ask, when: [active: [true]], on: [active: [true]]}` holds
      for a call that makes the record active, as a new one is unless the call says
      `active: false`, and for one that changes an active record.
    * `:alone` — the words of a page's, layout's or error page's draft: nothing takes such a change
      back, and nobody but who opens the draft sees it. Publishing it asks.
    * `:ask` — what puts a record back in front of visitors (`unarchive` of those and of a media
      file), a media file's own fields, which every page that shows it reads, a site's
      configuration and switching a site on, and every other destructive write: archiving a record, removing a draft, a translation
      or a notification, restoring an old version, publishing a draft, switching a site off, and
      every change of who holds a permission or of which permissions there are, making an account
      (`invite`), which emails an address and may grant permissions, skipping a failed job, which
      the log asks a reason for, deleting a site's failed compile jobs or dismissing them all, and
      redrawing every share card of a site.
  """

  alias MishkaCmsCore.Accounts.{
    Permission,
    RecoveryCode,
    Token,
    User,
    UserIdentity,
    UserPermission
  }

  alias MishkaCmsCore.Activity.{ActivityEntry, RecordEntry}
  alias MishkaCmsCore.Mail.Delivery
  alias MishkaCmsCore.Notify.Notification

  alias MishkaCmsCore.Runtime.{
    Component,
    DoctorCheck,
    ErrorPage,
    ErrorPageDraft,
    HeadCode,
    JsHook,
    Layout,
    LayoutDraft,
    Media,
    MediaCategory,
    Page,
    PageDraft,
    Redirect,
    RuntimeArtifact,
    Setting,
    Site,
    SiteSetting,
    Stylesheet,
    UiKit,
    Translation
  }

  @domains [
    MishkaCmsCore.Runtime,
    MishkaCmsCore.Accounts,
    MishkaCmsCore.Notify,
    MishkaCmsCore.Mail,
    MishkaCmsCore.Activity.Domain
  ]

  @versioned [
    Component,
    ErrorPage,
    HeadCode,
    JsHook,
    Layout,
    Media,
    MediaCategory,
    Page,
    Redirect,
    Stylesheet
  ]
  @live [Component, ErrorPage, JsHook, Layout, Page, Redirect, Stylesheet]
  @drafts [PageDraft, LayoutDraft, ErrorPageDraft]
  @site_rows @versioned ++ @drafts ++ [Setting, Translation, Site]

  @sign_in ~w(sign_in_with_password sign_in_with_token sign_in_with_second_factor
              sign_in_with_magic_link request_magic_link register_with_password
              register_with_provider claim_unconfirmed clear_unconfirmed confirm logout
              get_by_subject get_by_email log_out_everywhere)a
  @password ~w(change_password set_password request_password_reset_token reset_password_api
               reset_password_with_token)a
  @two_step ~w(verify_with_totp verify_with_recovery_code setup_with_totp confirm_setup_with_totp
               disable_totp record_totp_use generate_recovery_codes)a

  @record_rules [
    destroy: :ask,
    permanent_destroy: :person,
    restore_version: :ask,
    restore_version_api: :ask
  ]

  @skip [
          {Token, :all, "sign-in tokens are never an agent's"},
          {RecoveryCode, :all, "recovery codes are never an agent's"},
          {UserIdentity, :all, "written by the sign-in provider"},
          {User, @sign_in, "run by the person signing in, never on their behalf"},
          {User, @password, "a password is typed by its own person"},
          {User, @two_step, "two-step secrets stay with their own person"},
          {User, [:create, :tenant_create],
           "takes the new account's password, which only its own person types; an agent makes the account with invite, which emails its owner the link that sets one"},
          {Setting, :all,
           "read and written through MishkaCmsCore.Runtime.SiteSetting, which casts each value by its definition and never answers a secret"},
          {Translation, [:register], "written when a template is saved, refused to every actor"},
          {Notification, [:deliver, :restate, :withdraw, :prunable, :prune],
           "written by MishkaCmsCore.Notify.deliver/2 and swept by the retention worker"},
          {Delivery, [:record, :mark, :prunable, :prune],
           "written by MishkaCmsCore.Mail.deliver/2 and swept by the retention worker"},
          {Stylesheet, [:for_compiler], "read by the stylesheet compiler"}
        ] ++
          for(
            resource <- @versioned,
            do:
              {Module.concat(resource, Version), :all,
               "history written by the paper trail, read through the record's list_versions"}
          ) ++
          for(
            resource <- @site_rows,
            names = Enum.filter([:read_any, :get_any], &Ash.Resource.Info.action(resource, &1)),
            names != [],
            do:
              {resource, names, "the system's read across every site, for caches and the engine"}
          ) ++
          for(
            resource <- @site_rows,
            Ash.Resource.Info.action(resource, :by_token),
            do: {resource, [:by_token], "found by a preview link's token, not by a person"}
          )

  @rules for(
           resource <- @versioned,
           {action, rule} <- @record_rules,
           found =
             Enum.find([action, :"master_#{action}"], &Ash.Resource.Info.action(resource, &1)),
           found != nil,
           do: {resource, found, rule}
         ) ++
           for(
             resource <- @drafts,
             {action, rule} <- [destroy: :ask, publish: :ask],
             do: {resource, action, rule}
           ) ++
           for(resource <- @drafts, do: {resource, :update, :alone}) ++
           for(resource <- @live, do: {resource, :create, {:ask, when: [active: [true]]}}) ++
           for(
             resource <- @live,
             do: {resource, :update, {:ask, when: [active: [true]], on: [active: [true]]}}
           ) ++
           for(resource <- [Media | @live], do: {resource, :unarchive, :ask}) ++
           [
             {Site, :permanent_destroy, :person},
             {Site, :destroy, :person},
             {Site, :set_as_master, :person},
             {Site, :unset_as_master, :person},
             {Site, :update, :ask},
             {Site, :activate, :ask},
             {Site, :deactivate, :ask},
             {Translation, :destroy, :ask},
             {Translation, :purge_unused, :ask},
             {SiteSetting, :put, :ask},
             {SiteSetting, :reset, :ask},
             {SiteSetting, :clear_secret, :ask},
             {SiteSetting, :send_test_email, :ask},
             {SiteSetting, :put_languages, :ask},
             {SiteSetting, :redraw_share_cards, :ask},
             {SiteSetting, :test_captcha, :person},
             {UiKit, :upgrade, :ask},
             {Media, :update, :ask},
             {Media, :upload_from_url, :ask},
             {Media, :replace_from_url, :ask},
             {Notification, :destroy, :ask},
             {User, :destroy, :person},
             {User, :tenant_destroy, :person},
             {User, :table_destroy, :person},
             {User, :update, :person},
             {User, :tenant_update, :person},
             {User, :master_form_update, :person},
             {User, :confirm_by_admin, :person},
             {User, :confirm_pending, :person},
             {User, :turn_off_totp, :person},
             {User, :assign_permissions, :ask},
             {User, :add_permission, :ask},
             {User, :remove_permission, :ask},
             {User, :invite, :ask},
             {ActivityEntry, :skip_job, :ask},
             {Site, :delete_job, :ask},
             {Site, :dismiss_failures, :ask},
             {UserPermission, :create, :ask},
             {UserPermission, :assign, :ask},
             {UserPermission, :destroy, :ask},
             {Permission, :create, :ask},
             {Permission, :update, :ask},
             {Permission, :destroy, :ask}
           ]

  @reads [
           {SiteSetting, [:read, :languages, :widget_settings]},
           {Site, [:health]},
           {DoctorCheck, [:checks]},
           {ActivityEntry, [:counts]},
           {RuntimeArtifact, [:status]},
           {UiKit, [:kits, :plan]},
           {User, [:me]}
         ] ++
           for(
             resource <- @versioned -- [HeadCode, Redirect, Stylesheet],
             do: {resource, [:preview_version]}
           )

  @staff [
    {ActivityEntry, [:read, :counts, :skip_job, :bring_back_job]},
    {RecordEntry, [:read]},
    {UserPermission, [:read]},
    {Permission, [:tenant_read, :tenant_get]},
    {Site,
     [:tenant_read, :tenant_get, :health, :retry_job, :cancel_job, :delete_job, :dismiss_failures]}
  ]

  use MishkaCmsCore.Agent.Actions,
    domains: @domains,
    skip: @skip,
    rules: @rules,
    reads: @reads,
    changes: [{Notification, [:mark_all_read]}],
    staff: @staff
end
