defmodule Oneiroi.Sunna.Rules.Plugins.Builtin do
  @moduledoc """
  The queue's own activity plugins (sunna/queue#27), enabled in every
  household and never disabled (sunna/queue#34). Each keeps all its type
  does; the parity list is sunna/queue#27's.
  """

  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  @doc "The built-in manifests."
  @spec manifests() :: [Manifest.t()]
  def manifests do
    [
      m("queue.draft", "draft", :document, [:resident, :witness]),
      m("queue.review", "review", :document, [:resident, :witness], returns: %{reopen: :allowed}),
      m("queue.promote-to-house", "promote-to-house", :document, [:platform]),
      m("queue.decision-transfer", "decision-transfer", :pr, [:coder, :resident, :witness]),
      m("queue.implement", "implement", :pr, [:coder, :resident, :witness]),
      m("queue.resolve-conflicts", "resolve-conflicts", :pr, [:coder, :resident, :witness]),
      m("queue.release", "release", :pr, [:platform]),
      m("queue.session", "session", :none, [:resident]),
      gated("queue.send", "send"),
      gated("queue.publish", "publish"),
      gated("queue.spend", "spend"),
      gated("queue.merge", "merge")
    ]
  end

  defp gated(key, verb),
    do:
      m(key, verb, :document, [:resident, :witness, :coder],
        external_action: %{destination: nil, action: verb}
      )

  defp m(key, verb, artifact, holders, extra \\ []) do
    struct!(
      Manifest,
      [key: key, version: 1, plugin: "queue", verbs: [verb], artifact: artifact, holders: holders] ++
        extra
    )
  end
end
