defmodule Oneiroi.Sunna.Rules.Plugins.TestFixtures do
  @moduledoc """
  Activity plugins only a test build has (`Oneiroi.Sunna.Rules.Plugins`'
  `:sources` in config/test.exs), named inside the rules' namespace so it is theirs to
  build. So the queue's rules read off a manifest are tested
  without a real plugin's code: a step whose work cannot be done twice
  (its return rule refuses a reopen, sunna/queue#32, #33), a gated step
  of its own destination with words for its drop sheet (sunna/queue#28,
  xenia#29), and one suggesting a review after it (sunna/queue#29).
  """

  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  @doc "The fixture manifests."
  @spec manifests() :: [Manifest.t()]
  def manifests do
    [
      %Manifest{
        key: "test.once",
        version: 1,
        plugin: "test",
        verbs: ["test-once"],
        artifact: :document,
        holders: [:resident, :witness],
        returns: %{reopen: {:refused, "its work cannot be done twice"}}
      },
      %Manifest{
        key: "test.deliver",
        version: 1,
        plugin: "test",
        verbs: ["test-deliver"],
        artifact: :document,
        holders: [:resident, :witness],
        external_action: %{destination: "outside", action: "send"},
        drop_words:
          "Without this review each send is no longer read before it goes; each one still needs your own approval."
      },
      %Manifest{
        key: "test.suggest",
        version: 1,
        plugin: "test",
        verbs: ["test-suggest"],
        artifact: :document,
        holders: [:resident, :witness],
        suggested_reviews: [%{after: true, name: "a review of what it wrote"}]
      }
    ]
  end
end
