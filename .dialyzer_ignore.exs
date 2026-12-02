# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Warnings `mix dialyzer` reports that are not defects. Each one is named by file, kind and line,
# so a new warning of the same kind in the same file is still reported.
[
  # mishka_gervaz 0.0.13's `use MishkaGervaz.Form.Web.Events.SubmitHandler` expands
  # `(state.failed_saves || 0)` into this module; the counter is never nil, so the `|| 0` guard can
  # never be true. Harmless, and gone with the gervaz release that drops the `|| 0`.
  {"lib/mishka_cms_core_web/forms/component_submit.ex", :guard_fail, 35},
  # MapSet, :sets and Phoenix.LiveView.JS are opaque types: dialyzer reports a call that reads one
  # through its struct, which is what the standard library and LiveView do themselves. A helper
  # specified as answering `JS.t()` is reported too: its answer comes from `JS.push/3` and the
  # like, whose success typing is the struct, whatever the helper does.
  {"lib/mishka_cms_core/accounts/__calculations/by_master.ex", :call_without_opaque, 40},
  {"lib/mishka_cms_core/accounts/__validations/grant_within_actor_scope.ex", :call_without_opaque,
   89},
  {"lib/mishka_cms_core/accounts/_helper.ex", :call_without_opaque, 130},
  {"lib/mishka_cms_core/activity/_helpers.ex", :call_without_opaque, 311},
  {"lib/mishka_cms_core/runtime/authoring/containment.ex", :call_without_opaque, 977},
  {"lib/mishka_cms_core/runtime/authoring/containment.ex", :call_with_opaque, 1000},
  {"lib/mishka_cms_core/runtime/compilers/compiled_module_cache.ex", :call_with_opaque, 484},
  {"lib/mishka_cms_core/runtime/compilers/compiled_module_cache.ex", :call_with_opaque, 491},
  {"lib/mishka_cms_core/runtime/compilers/compiled_module_cache.ex", :call_without_opaque, 482},
  {"lib/mishka_cms_core/runtime/authoring/fields.ex", :call_with_opaque, 653},
  {"lib/mishka_cms_core/runtime/authoring/fields.ex", :call_without_opaque, 219},
  {"lib/mishka_cms_core/runtime/authoring/strict.ex", :call_without_opaque, 190},
  {"lib/mishka_cms_core_web/live/admin/dashboard/runtime/preview_helpers.ex",
   :call_without_opaque, 1747},
  {"lib/mishka_cms_core_web/live/admin/components/extension_installer_panel.ex",
   :contract_with_opaque, 628},
  {"lib/mishka_cms_core_web/live/admin/live_page.ex", :contract_with_opaque, 372},
  {"lib/mishka_cms_core_web/live/admin/windows.ex", :contract_with_opaque, 112},
  {"lib/mishka_cms_core_web/live/admin/windows.ex", :contract_with_opaque, 116},
  {"lib/mishka_cms_core_web/live/admin/windows.ex", :contract_with_opaque, 125},
  {"lib/mishka_cms_core_web/live/admin/components/head_code_modal.ex", :contract_with_opaque, 49},
  {"lib/mishka_cms_core_web/templates/_card_chrome.ex", :contract_with_opaque, 465},
  {"lib/mishka_cms_core_web/templates/_card_chrome.ex", :contract_with_opaque, 491},
  {"lib/mishka_cms_core_web/templates/_card_chrome.ex", :contract_with_opaque, 502},

  # `Strict.violation!/2` and `Strict.check!/3` are macros that compile to an unconditional `raise` in
  # :dev and :test (and to nothing in :prod), and dialyzer runs in :dev. Every function that reaches
  # one is "without a local return", and what depends on it is "never called" or "never matches".
  # The shipped (:prod) shape has none of these.
  {"lib/mishka_cms_core/builder/events.ex", :no_return, 354},
  {"lib/mishka_cms_core/builder/events.ex", :no_return, 806},
  {"lib/mishka_cms_core/runtime/authoring/strict.ex", :pattern_match, 65},
  {"lib/mishka_cms_core/runtime/authoring/strict.ex", :pattern_match, 82},
  {"lib/mishka_cms_core/runtime/authoring/strict.ex", :pattern_match, 126},

  # Code a library's `use` writes into the module, reported at the `use` line. `Gettext.Backend`
  # hands the catalog's `%Expo.PluralForms{}` to `Gettext.Plural.plural/2`, whose spec reads it
  # through its opaque type; `ExUnit.CaseTemplate`'s `using` expands to a `case` on a value the
  # template fixes when it expands.
  {"test/support/site_gettext.ex", :call_without_opaque, 5},
  {"lib/mishka_cms_core/test/page_parts_case.ex", :pattern_match, 1},

  # A last clause that matches anything, after clauses the current callers already cover. Kept on
  # purpose: it is the answer to a shape a plugin, a stored row or a later caller may send.
  {"lib/mishka_cms_core/runtime/compilers/component_compiler.ex", :pattern_match_cov, 1845},
  {"lib/mishka_cms_core/runtime/compilers/tailwind_compiler.ex", :pattern_match_cov, 1774},
  {"lib/mishka_cms_core/runtime/authoring/tree/styles.ex", :pattern_match_cov, 1252},
  {"lib/mishka_cms_core/runtime/resources/__changes/process_file_upload.ex", :pattern_match_cov,
   155},
  {"lib/mishka_cms_core/runtime/runtime_preview.ex", :pattern_match_cov, 382},

  # `ProviderStrategy` stands in for AshAuthentication's `OAuth2` strategy struct (same fields, see its
  # moduledoc), and `OAuth2.Plug` is specified for `OAuth2.t()` only.
  {"lib/mishka_cms_core/accounts/provider_strategy/plug.ex", :call, 33},
  {"lib/mishka_cms_core/accounts/provider_strategy/plug.ex", :call, 49},

  # A guard or a comparison dialyzer proves false from a type, where the value is checked on
  # purpose (a list that is a compile-time constant, a refusal map whose keys the caller holds, a
  # JWT claim that reads back as `nil` or `:null`).
  {"lib/mishka_cms_core/runtime/authoring/icons/heroicons.ex", :exact_compare, 117},
  {"lib/mishka_cms_core/runtime/authoring/page_forms/_form_placement.ex", :guard_fail, 1578},
  {"lib/mishka_cms_core/runtime/plugs/site_lookup_plug.ex", :exact_compare, 662},
  {"lib/mishka_cms_core_web/live/admin/components/translations_refusal.ex", :call, 178},
  {"lib/mishka_cms_core_web/live/admin/components/translations_refusal.ex", :call, 210}
]
