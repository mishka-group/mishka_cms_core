# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Warnings `mix dialyzer` reports that are not defects. Each one is named by file and kind, with no
# line, so an edit above it does not move it out of its filter; a warning of another kind in the
# same file is still reported.
[
  # MapSet and :sets are opaque types: dialyzer reports a call that reads one through its struct,
  # or that hands on a set two branches built, which is what the standard library does itself.
  {"lib/mishka_cms_core/accounts/__calculations/by_master.ex", :call_without_opaque},
  {"lib/mishka_cms_core/accounts/__validations/grant_within_actor_scope.ex",
   :call_without_opaque},
  {"lib/mishka_cms_core/accounts/_helper.ex", :call_without_opaque},
  {"lib/mishka_cms_core/activity/_helpers.ex", :call_without_opaque},
  {"lib/mishka_cms_core/runtime/authoring/containment.ex", :call_without_opaque},
  {"lib/mishka_cms_core/runtime/authoring/containment.ex", :call_with_opaque},
  {"lib/mishka_cms_core/runtime/compilers/compiled_module_cache.ex", :call_with_opaque},
  {"lib/mishka_cms_core/runtime/compilers/compiled_module_cache.ex", :call_without_opaque},
  {"lib/mishka_cms_core/runtime/authoring/fields.ex", :call_with_opaque},
  {"lib/mishka_cms_core/runtime/authoring/fields.ex", :call_without_opaque},
  {"lib/mishka_cms_core/runtime/authoring/strict.ex", :call_without_opaque},
  {"lib/mishka_cms_core_web/live/admin/dashboard/runtime/preview_helpers.ex",
   :call_without_opaque},

  # `Phoenix.LiveView.JS.t()` is a struct with an opaque `ops`, and `JS.push/3` and the rest carry no
  # `@spec`, so their success typing is the plain struct. A helper specified as answering `JS.t()` is
  # reported whatever it does; `%JS{}` in the spec instead is refused by credo's `SpecWithStruct`.
  {"lib/mishka_cms_core_web/live/admin/components/extension_installer_panel.ex",
   :contract_with_opaque},
  {"lib/mishka_cms_core_web/live/admin/components/head_code_modal.ex", :contract_with_opaque},
  {"lib/mishka_cms_core_web/live/admin/live_page.ex", :contract_with_opaque},
  {"lib/mishka_cms_core_web/live/admin/windows.ex", :contract_with_opaque},
  {"lib/mishka_cms_core_web/templates/_card_chrome.ex", :contract_with_opaque},

  # `Strict.violation!/2` and `Strict.check!/3` are macros that compile to an unconditional `raise` in
  # :dev and :test (and to nothing in :prod), and dialyzer runs in :test. Every function that reaches
  # one is "without a local return", and what depends on it is "never called" or "never matches".
  # The shipped (:prod) shape has none of these.
  {"lib/mishka_cms_core/builder/events.ex", :no_return},
  {"lib/mishka_cms_core/runtime/authoring/strict.ex", :pattern_match},

  # Code a library's `use` writes into the module, reported at the `use` line.
  # `ExUnit.CaseTemplate`'s `using` expands to a `case` on a value the template fixes when it
  # expands. `MishkaGervaz.Form.Web.Events.SubmitHandler` reads `state.errors || %{}` where its
  # `State.t()` says `errors` is always a map.
  {"lib/mishka_cms_core/test/page_parts_case.ex", :pattern_match},
  {"lib/mishka_cms_core_web/forms/component_submit.ex", :guard_fail},

  # A last clause that matches anything, after clauses the current callers already cover. Kept on
  # purpose: it is the answer to a shape a plugin, a stored row or a later caller may send.
  {"lib/mishka_cms_core/runtime/compilers/tailwind_compiler.ex", :pattern_match_cov},
  {"lib/mishka_cms_core/runtime/authoring/tree/styles.ex", :pattern_match_cov},
  {"lib/mishka_cms_core/runtime/runtime_preview.ex", :pattern_match_cov},

  # `ProviderStrategy` stands in for AshAuthentication's `OAuth2` strategy struct (same fields, see its
  # moduledoc), and `OAuth2.Plug` is specified for `OAuth2.t()` only.
  {"lib/mishka_cms_core/accounts/provider_strategy/plug.ex", :call},

  # A guard or a comparison dialyzer proves false from a type, where the value is checked on
  # purpose (a list that is a compile-time constant, a JWT claim that reads back as `nil` or
  # `:null`).
  {"lib/mishka_cms_core/runtime/authoring/icons/heroicons.ex", :exact_compare},
  {"lib/mishka_cms_core/runtime/authoring/page_forms/_form_placement.ex", :guard_fail},
  {"lib/mishka_cms_core/runtime/plugs/site_lookup_plug.ex", :exact_compare}
]
