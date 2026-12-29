defmodule Oneiroi.Sunna.Rules.Plugins.Builtin do
  @moduledoc """
  The queue's own activity plugins (sunna/queue#27), enabled in every
  household and never disabled (sunna/queue#34). Each keeps all its type
  does; the parity list is sunna/queue#27's.

  Each manifest is what the code did by the type before dispatch read it
  (sunna/queue#27's parity list), and nothing more:

  - *holders*: an implement and a resolve-conflicts only a resident's
    attached coder (sunna#117, #198); every other step any member or a
    coder, a coder only once attached; nobody yet (`unknown`) always;
  - *close*: `:decision` a review's, decided and never finished
    (sunna#170); `:platform` a release's, settled by the platform alone
    (sunna#161); `:promotion` a promote-to-house's, finished only by the
    promotion (sunna#105); `:approved_pin` a gated step's, finished only
    on the pin its review approved (sunna#82); `:finish` every other's;
  - *guidance*: the prompts its runs may take, by where it stands
    (`Oneiroi.Sunna.Work.QueueGuidance`, sunna#151 to #158, #198, #202);
  - *slot_class*: a coder's step of it counted as code or docs (sunna#215).
  """

  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  @members [:resident, :witness, :coder]

  # The drop sheet's words for a review that is the merge (sunna#118,
  # sunna/queue#30): the platform merges only a live merge's review.
  @merge_drop_words "This review is the pull request's merge. Dropping it means the platform " <>
                      "will not merge this pull request, and nothing on the task waits for it " <>
                      "to merge: the witness merges it himself on GitHub. A release step after " <>
                      "it still waits for main to contain that merge."

  @doc "The built-in manifests."
  @spec manifests() :: [Manifest.t()]
  def manifests do
    [
      m("queue.draft", "draft", :document, @members,
        guidance: ["queue_behavior_proposal"],
        slot_class: :code
      ),
      m("queue.review", "review", :document, @members,
        close: :decision,
        guidance: ["queue_transfer_review", "queue_as_built", "queue_range_diff"],
        returns: %{reopen: :allowed, retry: :decide_again},
        merge_drop_words: @merge_drop_words,
        slot_class: :code
      ),
      m("queue.promote-to-house", "promote-to-house", :document, @members,
        close: :promotion,
        slot_class: :code
      ),
      m("queue.decision-transfer", "decision-transfer", :pr, @members,
        guidance: ["queue_decision_transfer"],
        slot_class: :docs
      ),
      m("queue.implement", "implement", :pr, [:coder],
        guidance: ["queue_implement_docs"],
        slot_class: :code
      ),
      m("queue.resolve-conflicts", "resolve-conflicts", :pr, [:coder],
        guidance: ["queue_resolve_conflicts"],
        slot_class: :code
      ),
      m("queue.release", "release", :pr, @members,
        close: :platform,
        slot_class: :code
      ),
      m("queue.session", "session", :none, @members,
        guidance: ["queue_session"],
        slot_class: :code
      ),
      gated("queue.send", "send"),
      gated("queue.publish", "publish"),
      gated("queue.spend", "spend"),
      gated("queue.merge", "merge")
    ]
  end

  defp gated(key, verb),
    do:
      m(key, verb, :document, @members,
        close: :approved_pin,
        external_action: %{destination: nil, action: verb},
        slot_class: :code
      )

  defp m(key, verb, artifact, holders, extra) do
    struct!(
      Manifest,
      [key: key, version: 1, plugin: "queue", verbs: [verb], artifact: artifact, holders: holders] ++
        extra
    )
  end
end
