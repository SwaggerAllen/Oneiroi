defmodule Oneiroi.Sunna.Rules.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_queue_invalid,
       "a queue entry is well formed: a slug of lowercase letters, digits and hyphens; a name, title or outcome in words; an assignee a member (resident:<id>, witness:<id>), a resident's Claude Code (claude-code:<id>) or unknown; layers of activities, each a verb; a reason or note at most 500 or 4,000 characters",
       remedy: "say each in words, and name assignees as the house's members list gives them"},
      {:sunna_queue_already_holder,
       "a step is assigned only to someone who does not hold it already (sunna/queue#24): nothing is recorded",
       remedy: "assign it to another member, or leave it with its holder"},
      {:sunna_queue_shape,
       "a gated activity (send, publish, spend, merge) sits only in the layer directly after a review of the same artifact naming its destination and action (§6.1), and names its artifact; a promote-to-house names its artifact, its review optional (sunna#105)",
       remedy:
         "put the review in the layer before it, with the same artifact, destination and action"},
      {:sunna_queue_import_gated,
       "an imported task carries no approvals (Scarlett's third guard): it cannot start at a layer holding a gated activity, since its review would be imported",
       remedy: "start the task one layer earlier, at the review, so the review is given afresh"},
      {:sunna_queue_builder_required,
       "the step being added or reassigned is an implement, and only a resident's Claude Code builds: a member cannot hold one, and a resident's Claude Code only once she has a Claude Code conversation on the platform (sunna#117)",
       remedy: "give that implement to a Claude Code the holder list offers, or to not known yet"},
      {:sunna_queue_holder_refused,
       "the step's activity plugin does not name that holder among its eligible holders (sunna/queue#43): the refusal names who may hold it",
       remedy: "give the step to a holder of the kind the refusal names, or to not known yet"},
      {:sunna_queue_bound_refused,
       "the step's plugin binds each of its tasks to the resident its enable act names (xenia#26): a step of hers held by another resident is refused, naming who is bound",
       remedy: "give the step to the resident the refusal names, or to not known yet"},
      {:sunna_queue_setting_refused,
       "a setting given for a step is not one its plugin lets that giver set (sunna/queue#36): one it does not declare, one out of its bound, or one it gives only to the witness",
       remedy:
         "give only the settings the step's plugin declares, within their bounds; a witness's setting is his to give"},
      {:sunna_queue_plugin_refused,
       "the step names an activity plugin no manifest has, one that does not serve its verb, or one the household has not enabled (sunna/queue#27, #34)",
       remedy:
         "name a plugin the household's activity plugins list as enabled, at a verb it serves, or leave the plugin out to open the verb's own"},
      {:sunna_queue_artifact_required,
       "an activity that acts on a document (a promote-to-house, a gated send, publish, spend or merge) names the document it acts on",
       remedy: "give it its artifact: a citation, or slot:<name> for a template's slot"},
      {:sunna_queue_question_refused,
       "a question is its own object on one step of the open layer (sunna#197): asked by that step's holder, the task's owner or a witness, naming the step, a member to answer it, the exact decision needed and a lean; answered by its answerer alone with queue (action: \"answer\"), withdrawn or superseded by its asker, the task's owner or a witness; never moved as an activity, placed in a layer or added by an edit",
       remedy:
         "ask with queue (action: \"question\", asks, answerer, decision, lean); answer with queue (action: \"answer\"); withdraw with queue (action: \"question_withdraw\") and a note, or supersede with queue (action: \"question\") and supersedes"}
    ]
  end
end
