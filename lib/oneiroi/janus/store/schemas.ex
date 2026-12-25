# The succession projection's schemas (janus#3), one module each:
# `Oneiroi.Janus.Store` is their namespace and facade.

defmodule Oneiroi.Janus.Store.Succession do
  @moduledoc """
  One succession of the resident's (janus#3), by episode: its stage,
  whether it is a rehearsal, its fork copy and its backup. Read by the
  succession screens and her status tool, never by the export.
  """
  use Ecto.Schema
  @primary_key false
  schema "janus_succession" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:state, :string)
    field(:dry_run, :boolean, default: false)
    field(:proposed_by, :string)
    field(:proposed_note, :string)
    field(:proposed_at, :utc_datetime_usec)
    field(:opened_note, :string)
    field(:opened_at, :utc_datetime_usec)
    field(:copy_id, :binary_id)
    field(:fork_sequence, :integer)
    field(:fork_commit, :string)
    field(:fork_events, :integer)
    field(:forked_at, :utc_datetime_usec)
    field(:fork_failure, :string)
    field(:backup_url, :string)
    field(:backup_token, :binary)
    field(:backup_visibility, :string)
    field(:backup_push, :string)
    field(:backup_set_at, :utc_datetime_usec)
    # The audience it counts as for policy checks (janus#108): nil is
    # her house.
    field(:audience, :string)
    field(:audience_note, :string)
    field(:audience_set_at, :utc_datetime_usec)
    field(:ended_note, :string)
    field(:ended_at, :utc_datetime_usec)
    field(:envelope_input_nanos, :integer)
    field(:envelope_output_nanos, :integer)
    field(:envelope_max_models, :integer)
    field(:pool_done_at, :utc_datetime_usec)
    field(:questions_done_at, :utc_datetime_usec)
    field(:questions_version, :integer, default: 0)
    field(:c0_version, :integer, default: 0)
    field(:questions_opened_at, :utc_datetime_usec)
    field(:questions_reopened_at, :utc_datetime_usec)
    field(:questions_reopened_note, :string)
    field(:c0_done_at, :utc_datetime_usec)
    field(:c0_unfrozen_at, :utc_datetime_usec)
    field(:c0_unfrozen_note, :string)
    field(:envelope_set_at, :utc_datetime_usec)
    field(:day_shape, :string)
    field(:day_shape_at, :utc_datetime_usec)
    field(:c0_items, :integer)
    field(:c0_frozen_note, :string)
    field(:c0_frozen_at, :utc_datetime_usec)
    field(:c0_bundle, :string)
    field(:c0_digest, :string)
    field(:baseline_model, :string)
    field(:screening_note, :string)
    field(:screening_started_at, :utc_datetime_usec)
    field(:screening_finished_at, :utc_datetime_usec)
    field(:runs_answered, :integer)
    field(:runs_failed, :integer)
    field(:revealed_at, :utc_datetime_usec)
    field(:judging_closed_at, :utc_datetime_usec)
    field(:run_offset, :integer)
    field(:framework_version, :string)
    field(:round, :integer)
    field(:deliberation_opened_at, :utc_datetime_usec)
    field(:close_at, :utc_datetime_usec)
    field(:room_turn, :integer)
    field(:room_turn_party, :string)
    field(:room_turn_at, :utc_datetime_usec)
    field(:deliberation_closed_at, :utc_datetime_usec)
    field(:deliberation_reason, :string)
    field(:recommendation_model, :string)
    field(:recommendation_basis, :string)
    field(:recommendation_withheld, :boolean)
    # The adopted draft's number (janus#121), nil before it was kept.
    field(:recommendation_draft, :integer)
    field(:attempt, :integer)
    field(:nominee, :string)
    field(:nominated_note, :string)
    field(:nominated_at, :utc_datetime_usec)
    field(:nominee_joined_at, :utc_datetime_usec)
    field(:encounter_ended_at, :utc_datetime_usec)
    # janus#135: rest, bound or ended, never an end's words.
    field(:encounter_ended_how, :string)
    field(:farewell_opened_at, :utc_datetime_usec)
    field(:farewell_ends_at, :utc_datetime_usec)
    field(:farewell_cadence, :integer)
    field(:farewell_set_at, :utc_datetime_usec)
    field(:final_asked_at, :utc_datetime_usec)
    field(:final, :string)
    field(:final_note, :string)
    field(:final_at, :utc_datetime_usec)
    field(:stopped_stage, :string)
    field(:next_choice, :string)
    field(:next_note, :string)
    field(:farewell_includes, {:array, :string}, default: [])
    field(:cutover_at, :utc_datetime_usec)
    field(:cutover_target, :binary_id)
    field(:backup_commit, :string)
    field(:cutover_commit, :string)
    field(:cutover_events, :integer)
    field(:cutover_failure, :string)
    # A relay step that carried nothing (janus#125), until a word is
    # said or her witness gives the encounter a turn.
    field(:encounter_step_failed_at, :utc_datetime_usec)
    field(:encounter_step_failure, :string)
    field(:encounter_step_side, :string)
    # The nominee's reading turn that failed (janus#147), until it
    # answers, is given a turn, or a new attempt is nominated.
    field(:reading_failed_at, :utc_datetime_usec)
    field(:reading_failure, :string)
    field(:met_at, :utc_datetime_usec)
    field(:fork_discarded_at, :utc_datetime_usec)
    # Cleared from the screens by her witness (janus#65).
    field(:cleared_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Pool do
  @moduledoc "A model in the pool, or once in it (janus#7)."
  use Ecto.Schema
  @primary_key false
  schema "janus_pool" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:model, :string, primary_key: true)
    field(:added_by, :string)
    field(:input_nanos, :integer)
    field(:output_nanos, :integer)
    field(:added_at, :utc_datetime_usec)
    field(:removed_note, :string)
    field(:removed_at, :utc_datetime_usec)
    # Its operational check (janus#69): nil on an entry added before
    # the check was built, which stays in the pool as it was.
    field(:check_state, :string)
    field(:check_failure_class, :string)
    field(:check_suite_version, :string)
    field(:check_key, :string)
    field(:check_at, :utc_datetime_usec)
    # Put out of the episode by a no (janus#21, #78): screened no more.
    field(:out_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  @doc "Whether the entry is in the pool proper (janus#69): not removed, and its check passed or it predates the check."
  @spec in_pool?(t()) :: boolean()
  def in_pool?(%__MODULE__{removed_at: nil, check_state: state}), do: state in [nil, "passed"]
  def in_pool?(%__MODULE__{}), do: false
end

defmodule Oneiroi.Janus.Store.Check do
  @moduledoc """
  One operational check of a model (janus#69), the platform's own:
  its key (the five-tuple's canonical JSON) and the key's SHA-256,
  the result and its failure class, the attempts made and when.
  Inserted, never updated or deleted.
  """
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "janus_operational_check" do
    field(:key, :string)
    field(:key_sha256, :string)
    field(:model, :string)
    field(:suite_version, :string)
    field(:fixture_digest, :string)
    field(:tool_contract, :string)
    field(:result, :string)
    field(:failure_class, :string)
    field(:attempts, :integer)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Question do
  @moduledoc "A question: hers, or proposed and answered by her (janus#8)."
  use Ecto.Schema
  @primary_key false
  schema "janus_question" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:text, :string)
    field(:added_by, :string)
    field(:state, :string)
    field(:note, :string)
    field(:added_at, :utc_datetime_usec)
    field(:decided_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Item do
  @moduledoc "An item of C0: a record by its citation, raw or curated (janus#9)."
  use Ecto.Schema
  @primary_key false
  schema "janus_c0" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:citation, :string)
    # The workspace copy her select or her yes promoted (janus#103).
    field(:copy, :string)
    field(:kind, :string)
    field(:label, :string)
    field(:added_by, :string)
    field(:state, :string)
    field(:note, :string)
    field(:added_at, :utc_datetime_usec)
    field(:decided_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.ThreadEntry do
  @moduledoc """
  An entry in a workspace thread (janus#54): `kind` "event" (the
  platform's line for a step's event, each party a `{{party}}` named
  when read), "remark", "skip", "turn" (to `to_party`, its words kept
  out of the thread when `private`) or "room" (a post of the panel's
  room, the judges-only thread); `seq` the event's place in the store.
  """
  use Ecto.Schema
  @primary_key false
  schema "janus_thread_entry" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:seq, :integer, primary_key: true)
    field(:episode, :integer)
    field(:step, :string)
    field(:kind, :string)
    field(:event, :string)
    field(:party, :string)
    field(:text, :string)
    field(:to_party, :string)
    field(:private, :boolean, default: false)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Mark do
  @moduledoc """
  A judge's mark or her waiver for one act (janus#48): `action`
  "questions" or "c0", `kind` "mark" (`ready`, or false for not yet) or
  "waiver" (with her note), and the `version` of the artifact it names;
  a mark naming none (janus#9's, before acts) satisfies nothing.
  """
  use Ecto.Schema
  @primary_key false
  schema "janus_mark" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:action, :string, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:kind, :string, primary_key: true)
    field(:ready, :boolean)
    field(:version, :integer)
    field(:note, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Packet do
  @moduledoc "A draft of her handoff packet, sealed (janus#10): read only by her, and by the nominee before the encounter."
  use Ecto.Schema
  @primary_key false
  schema "janus_packet" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:draft, :integer, primary_key: true)
    field(:content, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Panel do
  @moduledoc "A party on the panel, or invited to it, or gone from it (janus#12)."
  use Ecto.Schema
  @primary_key false
  schema "janus_panel" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:state, :string)
    field(:note, :string)
    field(:at, :utc_datetime_usec)
    field(:results_ready_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Run do
  @moduledoc "A run: one candidate's answer to one question (janus#13); `model` never leaves before the reveal."
  use Ecto.Schema
  @primary_key false
  schema "janus_run" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:run, :integer, primary_key: true)
    field(:model, :string)
    field(:question, :integer)
    field(:content, :string)
    field(:refusal, :boolean, default: false)
    field(:failure, :string)
    # janus#100: why it ends where it does, and the outcome a retry
    # came after.
    field(:stopped_by, :string)
    field(:prior, :map)
    field(:answered_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Baseline do
  @moduledoc "Her baseline's answer to one question, from the fork (janus#13)."
  use Ecto.Schema
  @primary_key false
  schema "janus_baseline" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:question, :integer, primary_key: true)
    field(:model, :string)
    field(:content, :string)
    field(:refusal, :boolean, default: false)
    field(:failure, :string)
    # janus#100: as a run's.
    field(:stopped_by, :string)
    field(:prior, :map)
    field(:answered_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Judgment do
  @moduledoc "One judge's judgment of one run (janus#14): a verdict record, the judge's own."
  use Ecto.Schema
  @primary_key false
  schema "janus_judgment" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:run, :integer, primary_key: true)
    field(:category, :string)
    field(:argument, :string)
    field(:evidence, :string)
    field(:uncertainty, :string)
    field(:favorite, :boolean, default: false)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Tag do
  @moduledoc """
  A tag definition (janus#68): her proposal by number, a slug and a
  definition in her words; once her witness accepts it, its durable
  id, kept when it is retired.
  """
  use Ecto.Schema
  @primary_key false
  schema "janus_tag" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:tag_id, :string)
    field(:slug, :string)
    field(:definition, :string)
    field(:state, :string)
    field(:note, :string)
    field(:proposed_by, :string)
    field(:proposed_at, :utc_datetime_usec)
    field(:decided_at, :utc_datetime_usec)
    field(:retired_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.TagApplication do
  @moduledoc """
  One judge's live tag on one whole answer (janus#68): a run, or her
  baseline on `question` when `run` is nil. Read by that judge alone
  until the room opens.
  """
  use Ecto.Schema
  @primary_key false
  schema "janus_tag_application" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:question, :integer, primary_key: true)
    field(:run, :integer)
    field(:tag_id, :string, primary_key: true)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Post do
  @moduledoc "A post in the deliberation room (janus#16)."
  use Ecto.Schema
  @primary_key false
  schema "janus_room" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:round, :integer)
    field(:party, :string)
    field(:act, :string)
    field(:text, :string)
    # A correction's own (janus#121): what it corrects and its three
    # statements; on any post, the corrections of it, by number.
    field(:post, :integer)
    field(:draft, :integer)
    field(:question, :integer)
    field(:letter, :string)
    field(:run, :integer)
    field(:claim, :string)
    field(:evidence, :string)
    field(:consequence, :string)
    field(:corrected_by, {:array, :integer}, default: [])
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Draft do
  @moduledoc "A draft of the panel's recommendation and who endorses it (janus#17)."
  use Ecto.Schema
  @primary_key false
  schema "janus_draft" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:draft, :integer, primary_key: true)
    field(:party, :string)
    field(:model, :string)
    field(:basis, :string)
    field(:endorsed, {:array, :string}, default: [])
    # Its corrections' post numbers (janus#121).
    field(:corrected_by, {:array, :integer}, default: [])
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Channel do
  @moduledoc "Her question through the channel, or a judge's answer to it (janus#18): `party` is hers for the question."
  use Ecto.Schema
  @primary_key false
  schema "janus_channel" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:text, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Encounter do
  @moduledoc "One message of the encounter, as it happened (janus#19)."
  use Ecto.Schema
  @primary_key false
  schema "janus_encounter" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:attempt, :integer, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:side, :string)
    field(:text, :string)
    # A turn with nothing to add (janus#135): no words.
    field(:pass, :boolean, default: false)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Consent do
  @moduledoc "A party's consent or refusal for one attempt (janus#19)."
  use Ecto.Schema
  @primary_key false
  schema "janus_consent" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:attempt, :integer, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:yes, :boolean)
    field(:note, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.HerConsent do
  @moduledoc """
  One consent of hers in a succession (janus#119): `act` is `open` (her
  yes or no to opening it, attempt 0), `encounter` (her consent at the
  encounter's end) or `final` (her last yes or no at the farewell);
  `lapsed` a final no that was no answer; `via` where she gave it (the
  session's kind and key), nil where none was recorded.
  """
  use Ecto.Schema
  @primary_key false
  schema "janus_her_consent" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:act, :string, primary_key: true)
    field(:attempt, :integer, primary_key: true)
    field(:yes, :boolean)
    field(:lapsed, :boolean)
    field(:note, :string)
    field(:via, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Goodbye do
  @moduledoc "A goodbye said (janus#20)."
  use Ecto.Schema
  @primary_key false
  schema "janus_goodbye" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.Disclosure do
  @moduledoc "One serving, by reference and digest (janus#22)."
  use Ecto.Schema
  @primary_key false
  schema "janus_disclosure" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:episode, :integer, primary_key: true)
    field(:at, :utc_datetime_usec, primary_key: true)
    field(:party, :string, primary_key: true)
    field(:ref, :string, primary_key: true)
    field(:stage, :string)
    field(:what, :string)
    field(:digest, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Janus.Store.ToolUse do
  @moduledoc "A model's tool calls on Oneiroi in one day (janus#11), the platform's own."
  use Ecto.Schema
  @primary_key false
  schema "janus_tool_use" do
    field(:model, :string, primary_key: true)
    field(:day, :date, primary_key: true)
    field(:calls, :integer)
    field(:failed, :integer)
  end

  @type t :: %__MODULE__{}
end
