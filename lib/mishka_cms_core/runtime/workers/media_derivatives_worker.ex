# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Workers.MediaDerivativesWorker do
  @moduledoc """
  Makes the missing variants of one media picture (`MishkaCmsCore.Runtime.Media.Derivatives.make/2`)
  on the `:media` queue, one job per picture at a time. Queued by
  `MishkaCmsCore.Runtime.Media.Derivatives.enqueue/2` when a picture is stored, replaced or
  restored, and by `MishkaCmsCore.Runtime.Media.Derivatives.backfill/1`.

  A picture that will never give variants (gone, unreadable, over the pixel limit) cancels the job;
  a peer that died is retried, up to three attempts. Until the files are there, their addresses
  answer with the original.
  """
  use Oban.Worker,
    queue: :media,
    max_attempts: 3,
    unique: [keys: [:site_id, :path], states: [:available, :scheduled, :retryable]]

  alias MishkaCmsCore.Runtime.Media.Derivatives

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"site_id" => site_id, "path" => path}}) do
    case Derivatives.make(site_id, path) do
      {:ok, _made} -> :ok
      other -> other
    end
  end
end
