# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.SecretShapes do
  @moduledoc """
  The shapes a secret has, so a value that looks like one is never kept in a receipt or a call
  log even when it sits under a harmless name (`title`, `text`, `note`): an agent that pastes a
  key into an argument called `title` would otherwise store a live credential, because a short key
  is also identifier-like. `MishkaCmsCore.Agent.Redactor.scalar?/1` asks `secret_shaped?/1`
  before anything else.

  ## Built in

    * a `Bearer ` or `Basic ` header value (any case);
    * a JSON Web Token (`eyJ…​.…`);
    * a lead a service puts on its keys: `sk_`, `rk_`, `pk_` and `sk-` (Stripe, and the `sk-` of
      other AI and payment services), `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_` and `github_pat_`
      (GitHub), `xapp-`, `xoxa-`, `xoxb-`, `xoxc-`, `xoxd-`, `xoxe-`, `xoxe.`, `xoxp-`, `xoxr-` and
      `xoxs-` (Slack), `whsec_` (a webhook's signing secret);
    * an access key id of AWS (`AKIA` or `ASIA` and sixteen capitals or digits, nothing after);
    * an API key of Google (`AIza` and thirty-five letters, digits, `_` or `-`);
    * the first line of a private key's PEM block (`-----BEGIN … PRIVATE KEY`).

  A value that starts with one of these is refused whole, whatever follows. The core names no
  extension's keys.

  ## The `"agent:secret_shapes"` event

  An extension that issues its own keys says what they start with, on the `"agent:secret_shapes"`
  event, so its keys are never kept either. A plugin is handed `%{leads: [String.t()]}` and adds
  its own leads, each a non-empty string a key starts with:

      defmodule MyExtension.Agent.SecretShapes do
        use MishkaInstaller.Event.Hook, event: "agent:secret_shapes", initial: %{priority: 50}

        @impl true
        def call(%{leads: leads} = data), do: {:reply, %{data | leads: leads ++ ["myext_"]}}
      end

  Supervise the plugin like any other (the core's own list is
  `MishkaCmsCore.Application.plugins/0`); stopping it takes its leads away at once. Choose a lead
  no ordinary identifier starts with: every value that starts with it is dropped from receipts
  and call logs.

  ## Cost

  `secret_shaped?/1` runs on every string a receipt or a call log would keep, so it reads no
  process and queries nothing: the leads (the built-in ones and the plugins') are one list kept in
  `:persistent_term`, with the one anchored regular expression built from them, beside a stamp of
  the plugins that built it: the module the event runs now and its plugins as the installer
  compiled them. Each call compares the stamp (two term reads) and runs that one expression, which
  fails on the value's first byte for an ordinary identifier. Nothing is compiled per call: a
  plugin started, stopped or recompiled changes the stamp, so the next call builds the list and the
  expression again, once.
  """

  alias MishkaInstaller.Event.{Hook, ModuleStateCompiler}

  @event "agent:secret_shapes"
  @kept {__MODULE__, :leads}

  @built_in ~w(sk_ rk_ pk_ sk- ghp_ gho_ ghu_ ghs_ ghr_ github_pat_ xapp- xoxa- xoxb- xoxc- xoxd- xoxe- xoxe.
              xoxp- xoxr- xoxs- whsec_)

  # A header value (`Bearer abc`, `basic abc`), a JSON Web Token (`eyJ<header>.<payload>`), an AWS
  # access key id, a Google API key, or a PEM block of a private key.
  @shapes [
            ~S/(?i:bearer|basic)\s/,
            ~S/eyJ[A-Za-z0-9_-]*\.[A-Za-z0-9_-]/,
            ~S/(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Za-z0-9])/,
            ~S/AIza[A-Za-z0-9_-]{35}/,
            ~S/-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY/
          ]
          |> Enum.join("|")

  @doc "The event a plugin adds its own key leads on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The leads in force now: the built-in ones, then those of the event's plugins."
  @spec leads() :: [String.t()]
  def leads, do: elem(kept(), 1)

  @doc """
  Whether `value` has the shape of a secret (see the moduledoc). A string that is not a binary, or
  is empty, has none.

      iex> MishkaCmsCore.Agent.SecretShapes.secret_shaped?("Bearer abc.def")
      true

      iex> MishkaCmsCore.Agent.SecretShapes.secret_shaped?("blog:blog_post:read")
      false
  """
  @spec secret_shaped?(term()) :: boolean()
  def secret_shaped?(value) when is_binary(value), do: Regex.match?(elem(kept(), 2), value)

  def secret_shaped?(_other), do: false

  @doc """
  Drops the leads kept, so the next call builds them again: for a node whose plugin was
  recompiled while it ran, or a test. A plugin started or stopped needs none of it.
  """
  @spec forget() :: :ok
  def forget do
    :persistent_term.erase(@kept)
    :ok
  end

  defp kept do
    stamp = stamp()

    case :persistent_term.get(@kept, nil) do
      {^stamp, _leads, _regex} = kept -> kept
      _stale -> built(stamp)
    end
  end

  # What the leads are built from: the module the event runs now and its plugins, as the installer
  # compiled them. `nil` before the installer has compiled the event.
  defp stamp do
    case ModuleStateCompiler.event_module(@event) do
      nil -> nil
      module -> {module, module.initialize().plugins}
    end
  end

  defp built(stamp) do
    leads = @built_in ++ plugged(stamp)
    kept = {stamp, leads, expression(leads)}
    :persistent_term.put(@kept, kept)
    kept
  end

  # One anchored expression for every lead and shape: a value that starts with none of them fails
  # on its first byte.
  defp expression(leads) do
    leads
    |> Enum.map_join("|", &Regex.escape/1)
    |> then(&Regex.compile!("\\A(?:#{&1}|#{@shapes})"))
  end

  defp plugged(nil), do: []

  defp plugged(_stamp) do
    case Hook.call(@event, %{leads: []}, cannot_run: %{leads: []}) do
      %{leads: leads} when is_list(leads) -> Enum.filter(leads, &lead?/1)
      _none -> []
    end
  end

  defp lead?(lead), do: is_binary(lead) and lead != ""
end
