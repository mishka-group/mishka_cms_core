# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.AgentActions.Article do
  @moduledoc "A site's article: tenant actions, their master twins and a paper trail."
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Test.AgentActions.Shop,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshPaperTrail.Resource]

  paper_trail do
    change_tracking_mode :snapshot
    attributes_as_attributes [:site_id]
  end

  actions do
    defaults [:read, create: [:title], update: [:title]]

    read :master_read, description: "Reads every site's articles at once, for a master"
    read :engine_read, description: "Reads every article for the worker"
    create :master_create, accept: [:title, :site_id]
    update :master_update, accept: [:title]
    update :publish, description: "Publishes an article"
    update :master_publish, description: "Publishes an article on any site"
    destroy :permanent_destroy
    destroy :master_permanent_destroy

    action :master_purge, :boolean do
      description "Removes every article of a site"
      run fn _input, _context -> {:ok, true} end
    end

    action :tally, :integer do
      description "Counts the site's articles, or every site's for a master"
      run fn _input, _context -> {:ok, 0} end
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_primary_key :id
    attribute :title, :string, public?: true
    attribute :site_id, :uuid, public?: true
  end
end

defmodule MishkaCmsCore.Test.AgentActions.Shelf do
  @moduledoc "A shelf every site shares: a resource with no tenant."
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Test.AgentActions.Shop,
    data_layer: Ash.DataLayer.Ets

  actions do
    defaults [:read, create: [:name]]
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end
end

defmodule MishkaCmsCore.Test.AgentActions.ViewCount do
  @moduledoc "Views counted by the page, never by a person: skipped whole."
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Test.AgentActions.Shop,
    data_layer: Ash.DataLayer.Ets

  actions do
    defaults [:read, :create]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
  end
end

defmodule MishkaCmsCore.Test.AgentActions.Shop do
  @moduledoc """
  A small Ash domain for `MishkaCmsCore.Agent.Actions`: a tenant resource with master twins and a
  paper trail, a resource with no tenant, and a tenant resource its plugin skips whole.
  """
  use Ash.Domain,
    otp_app: :mishka_cms_core,
    validate_config_inclusion?: false,
    extensions: [AshPaperTrail.Domain]

  paper_trail do
    include_versions? true
  end

  resources do
    resource MishkaCmsCore.Test.AgentActions.Article
    resource MishkaCmsCore.Test.AgentActions.Shelf
    resource MishkaCmsCore.Test.AgentActions.ViewCount
  end
end

defmodule MishkaCmsCore.Test.Plugins.AgentActions do
  @moduledoc "The `MishkaCmsCore.Agent.Actions` plugin of the test shop."
  use MishkaCmsCore.Agent.Actions,
    domains: [MishkaCmsCore.Test.AgentActions.Shop],
    group: "content",
    skip: [
      {MishkaCmsCore.Test.AgentActions.ViewCount, :all, "counted by the page, not by a person"},
      {MishkaCmsCore.Test.AgentActions.Article, [:engine_read], "read only by the worker"},
      {MishkaCmsCore.Test.AgentActions.Article.Version, [:create], "written by the paper trail"}
    ],
    rules: [{MishkaCmsCore.Test.AgentActions.Article, :permanent_destroy, :person}]
end
