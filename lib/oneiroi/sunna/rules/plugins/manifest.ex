defmodule Oneiroi.Sunna.Rules.Plugins.Manifest do
  @moduledoc """
  An activity plugin's manifest (sunna/queue#43): what the queue does for
  one kind of activity, as data. Every field describes the activity and
  none where it is used: no field names a schedule, an occurrence or an
  expiry, and none adds, drops or alters a gate.

  Runtime callbacks (an opening, the nothing-to-do check, a settlement)
  are named by `impl`, a module given as an atom so the pure rules name
  no module above them (`Oneiroi.Sunna.Plugin` is the behaviour).
  """

  @enforce_keys [:key, :version, :plugin, :verbs]
  defstruct [
    # "queue.send"
    :key,
    # 1
    :version,
    # the household-enable unit: "queue", "checkin", "influencer"
    :plugin,
    # the activity types it serves, as the queue's grammar spells them
    verbs: [],
    # :document | :pr | :thread | :folder | :none
    artifact: :none,
    # eligible holders: :resident | :coder | :witness | :platform | :reader
    holders: [],
    # [%{name, kind, bound, set_by: [:witness | :owner | :opener | :template | :schedule], absent}]
    settings: [],
    # the prompt name its runs receive, or nil (sunna/queue#38)
    guidance: nil,
    # [%{name, source, budget, absent}] (sunna/queue#38)
    variables: [],
    # what a finish requires, an atom the queue reads
    close: :finish,
    # nil, or %{destination: d, action: a} (sunna/queue#28)
    external_action: nil,
    # the key of the review plugin that alone guards it (sunna/queue#28,
    # xenia#29), or nil, any review of its artifact, destination and
    # action; where named, another review guards nothing there
    guarded_by: nil,
    # %{reopen: :allowed | {:refused, words}, retry: atom}; a refusal is
    # of a done step, and of each status `reopen_refused_from` names
    # (["done", "skipped"]) where it names one (sunna/queue#47)
    returns: %{reopen: :allowed},
    # advice only (sunna/queue#29): [%{after: true, name: words}]
    suggested_reviews: [],
    # added by the gates part (xenia#29): plain words the drop sheet shows
    # before Save when a review guarding this activity is dropped, or nil
    drop_words: nil,
    # added by the merge-drop part (sunna/queue#30): plain words the drop
    # sheet shows before Save when this review is itself the merge (its
    # action merge, no gated activity after it, sunna#118) and is dropped,
    # or nil
    merge_drop_words: nil,
    # [%{key, words}] (sunna/queue#34)
    preconditions: [],
    # [%{name, scope: :root | :task, fields, initial, opening_fields}] (sunna/queue#39)
    state_files: [],
    # whether it has an opening (sunna/work#10)
    opening: false,
    # whether its runs write a run folder (sunna/queue#40)
    run_folder: false,
    # %{turns_to: :line | :main_chat | :platform, turn_bound: n, owes_finish: bool, unwakeable: :wait | :skip}
    run: %{turns_to: :line, turn_bound: 1, owes_finish: true, unwakeable: :wait},
    # whether it declares the nothing-to-do check (sunna/queue#35)
    nothing_to_do: false,
    # whether it declares a settlement (sunna/queue#37)
    settlement: false,
    # the module implementing its callbacks, as an atom, or nil
    impl: nil,
    # Added by the registry part: the coder slot class a coder's step of
    # it counts against (sunna#215), :code | :docs, or nil for none.
    slot_class: nil,
    # Added by the registry part: what its enable asks besides the act
    # itself (sunna/queue#34), [%{name, kind, words}]; influencer's names
    # its bound resident (xenia#26). An ask of kind :resident binds the
    # unit's tasks to the resident it names; with `required: true` (added
    # by the holders part) the enable is refused without her.
    enable: []
  ]

  @type t :: %__MODULE__{}
end
