defmodule Oneiroi.Fixtures.LegacyDocToPr do
  @moduledoc """
  The six-layer doc-to-pr the platform shipped before sunna#150, written
  whole as a house template: a design, its witness review in front of
  its promotion, a peer review, the build and the PR review. The tests
  of the queue's general rules (the gated promote, keep private, the
  build's handoff, the merge) run on it; the nine-layer starter has its
  own (`Oneiroi.Sunna.BehaviorFlowTest`).
  """

  @doc "Its definition's attrs, for `define_template/4`."
  def attrs, do: %{title: "A design, reviewed, built", layers: layers()}

  @doc "Its layers, roles unresolved."
  def layers do
    [
      [%{name: "Draft the design", type: "draft", role: "author", artifact: "design"}],
      [
        %{
          name: "Witness review",
          type: "review",
          role: "witness",
          artifact: "design",
          destination: "house",
          action: "promote-to-house",
          throwback: "1.1"
        }
      ],
      [
        %{
          name: "Share with the house",
          type: "promote-to-house",
          role: "author",
          artifact: "design",
          destination: "house",
          optional: true
        }
      ],
      [
        %{name: "Peer review", type: "review", role: "peer", artifact: "design", throwback: "1.1"}
      ],
      [%{name: "Build it", type: "implement", role: "builder", artifact: "design"}],
      [
        %{
          name: "PR review",
          type: "review",
          role: "witness",
          artifact: "pr",
          destination: "main",
          action: "merge",
          throwback: "5.1"
        }
      ]
    ]
  end
end
