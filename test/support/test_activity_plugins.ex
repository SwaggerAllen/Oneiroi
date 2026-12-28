defmodule Oneiroi.Test.ActivityPlugins do
  @moduledoc """
  A test-only activity plugin unit, `testkit` (sunna/queue#26, #34, #36):
  holders, preconditions, settings and an external action the built-ins
  have none of, so the registry's general rules are tested on their own
  before influencer's real manifests land. Named in `config/test.exs`; its manifests are plain maps, made
  manifests by the registry.

  Its preconditions are met by `attest/2`, per household, in
  `:persistent_term`, as a witness's attestation would be.
  """

  use Boundary, top_level?: true, deps: []

  @doc "The test unit's manifests."
  def manifests do
    [
      %{
        key: "testkit.pass",
        version: 1,
        plugin: "testkit",
        verbs: ["pass"],
        artifact: :folder,
        holders: [:resident],
        preconditions: [
          %{key: "list", words: "the subscription to the community list"},
          %{key: "mask", words: "the mask"}
        ],
        enable: [%{name: "resident", kind: :resident, words: "the resident it is bound to"}],
        settings: [
          %{
            name: "words",
            kind: :text,
            bound: 500,
            set_by: [:witness],
            absent: "the default question"
          },
          %{
            name: "tone",
            kind: :text,
            bound: 40,
            set_by: [:witness, :owner, :opener, :template, :schedule],
            absent: "plain"
          }
        ],
        impl: __MODULE__
      },
      %{
        key: "testkit.deliver",
        version: 1,
        plugin: "testkit",
        verbs: ["send"],
        artifact: :document,
        holders: [:platform],
        external_action: %{destination: "substack", action: "send"},
        impl: __MODULE__
      }
    ]
  end

  @doc "The unit's preconditions for a household, each met once attested."
  def preconditions(household_id) do
    met = :persistent_term.get({__MODULE__, household_id}, [])

    for p <- hd(manifests()).preconditions,
        do: Map.put(p, :met, p.key in met)
  end

  @doc "Attests a precondition met in a household."
  def attest(household_id, key) do
    met = :persistent_term.get({__MODULE__, household_id}, [])
    :persistent_term.put({__MODULE__, household_id}, Enum.uniq([key | met]))
  end
end
