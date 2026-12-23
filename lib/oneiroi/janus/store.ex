defmodule Oneiroi.Janus.Store do
  @moduledoc """
  The succession projection and its queries, under the resident's scope
  (janus#3). Read by the witness's routes and her status tool, never by
  the export.
  """
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Repo

  defmodule Succession do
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

  defmodule Pool do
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

  defmodule Check do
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

  defmodule Question do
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

  defmodule Item do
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

  defmodule ThreadEntry do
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

  defmodule Mark do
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

  defmodule Packet do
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

  defmodule Panel do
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

  defmodule Run do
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

  defmodule Baseline do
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

  defmodule Judgment do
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

  defmodule Tag do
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

  defmodule TagApplication do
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

  defmodule Post do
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

  defmodule Draft do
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

  defmodule Channel do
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

  defmodule Encounter do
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

  defmodule Consent do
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

  defmodule HerConsent do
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

  defmodule Goodbye do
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

  defmodule Disclosure do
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

  defmodule ToolUse do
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

  @doc "The resident's successions, newest first (janus#3)."
  @spec successions() :: [Succession.t()]
  def successions,
    do: Repo.all(from(x in Succession, where: ^tenant(), order_by: [desc: x.episode]))

  @doc "The resident's latest succession, or nil: nil too once her witness cleared it (janus#65)."
  @spec succession() :: Succession.t() | nil
  def succession do
    case latest() do
      %{cleared_at: nil} = row -> row
      _cleared_or_none -> nil
    end
  end

  @doc "Her latest succession's row, cleared or not (janus#65): for a job still owed on its episode, a fork's discard."
  @spec latest() :: Succession.t() | nil
  def latest,
    do: Repo.one(from(x in Succession, where: ^tenant(), order_by: [desc: x.episode], limit: 1))

  @doc "An episode's pool, models still in it first, by when added."
  @spec pool(pos_integer()) :: [Pool.t()]
  def pool(episode),
    do:
      Repo.all(
        from(p in Pool,
          where: ^tenant(),
          where: p.episode == ^episode,
          # The model last, so rows of one instant keep one order.
          order_by: [asc_nulls_first: p.removed_at, asc: p.added_at, asc: p.model]
        )
      )

  @doc "The latest check recorded under a key (janus#69), or nil; under the platform scope."
  @spec latest_check(String.t()) :: Check.t() | nil
  def latest_check(key_sha256),
    do:
      Repo.one(
        from(c in Check,
          where: c.key_sha256 == ^key_sha256,
          order_by: [desc: c.at],
          limit: 1
        )
      )

  @doc "A passed check under a key (janus#69), the first, or nil: a passed key is reused, never run again."
  @spec passed_check(String.t()) :: Check.t() | nil
  def passed_check(key_sha256),
    do:
      Repo.one(
        from(c in Check,
          where: c.key_sha256 == ^key_sha256 and c.result == "passed",
          order_by: [asc: c.at],
          limit: 1
        )
      )

  @doc "Every check recorded under a key, oldest first (janus#69)."
  @spec checks(String.t()) :: [Check.t()]
  def checks(key_sha256),
    do: Repo.all(from(c in Check, where: c.key_sha256 == ^key_sha256, order_by: [asc: c.at]))

  @doc "Records a check (janus#69): a new row, never an update."
  @spec insert_check(map()) :: Check.t()
  def insert_check(attrs), do: Repo.insert!(struct(Check, attrs))

  @doc "An episode's questions, by number."
  @spec questions(pos_integer()) :: [Question.t()]
  def questions(episode),
    do:
      Repo.all(
        from(q in Question, where: ^tenant(), where: q.episode == ^episode, order_by: q.number)
      )

  @doc "An episode's C0 items, by number."
  @spec items(pos_integer()) :: [Item.t()]
  def items(episode),
    do:
      Repo.all(
        from(i in Item, where: ^tenant(), where: i.episode == ^episode, order_by: i.number)
      )

  @doc "An episode's marks and waivers, by act and party (janus#48)."
  @spec marks(pos_integer()) :: [Mark.t()]
  def marks(episode),
    do:
      Repo.all(
        from(m in Mark,
          where: ^tenant(),
          where: m.episode == ^episode,
          order_by: [m.action, m.party, m.kind]
        )
      )

  @doc "An episode's packet drafts, newest first: the words are in each row, and only her reads return them."
  @spec packets(pos_integer()) :: [Packet.t()]
  def packets(episode),
    do:
      Repo.all(
        from(p in Packet,
          where: ^tenant(),
          where: p.episode == ^episode,
          order_by: [desc: p.draft]
        )
      )

  @doc "Every model's tool calls summed, the running totals (janus#11): `%{model => {calls, failed}}`; under the platform scope."
  @spec tool_use() :: %{String.t() => {non_neg_integer(), non_neg_integer()}}
  def tool_use,
    do:
      from(t in ToolUse,
        group_by: t.model,
        select: {t.model, {sum(t.calls), sum(t.failed)}}
      )
      |> Repo.all()
      |> Map.new(fn {m, {c, f}} -> {m, {to_int(c), to_int(f)}} end)

  defp to_int(%Decimal{} = d), do: Decimal.to_integer(d)
  defp to_int(n) when is_integer(n), do: n

  @doc """
  An episode's panel, in seating order (janus#89). Seats taken at one
  instant read in one order every time: her own seat after her judges',
  then by party, residents before the witness. Party alone was no order,
  its ids random from run to run.
  """
  @spec panel(pos_integer()) :: [Panel.t()]
  def panel(episode),
    do:
      Repo.all(
        from(p in Panel,
          where: ^tenant(),
          where: p.episode == ^episode,
          order_by: [
            asc: p.at,
            asc: fragment("? = 'resident:' || ?::text", p.party, p.resident_id),
            asc: fragment("split_part(?, ':', 1) = 'witness'", p.party),
            asc: p.party
          ]
        )
      )

  @doc "An episode's runs, by number."
  @spec runs(pos_integer()) :: [Run.t()]
  def runs(episode),
    do: Repo.all(from(r in Run, where: ^tenant(), where: r.episode == ^episode, order_by: r.run))

  @doc "One run, or nil."
  @spec run(pos_integer(), pos_integer()) :: Run.t() | nil
  def run(episode, n),
    do: Repo.one(from(r in Run, where: ^tenant(), where: r.episode == ^episode and r.run == ^n))

  @doc """
  Screening's progress in an episode, counted from the rows as each
  answer lands (janus#58): its runs and her baseline, how many answered
  and how many of the runs failed. Counts only, never an answer.
  """
  @spec screening_counts(pos_integer()) :: map()
  def screening_counts(episode) do
    runs =
      Repo.one(
        from(r in Run,
          where: ^tenant(),
          where: r.episode == ^episode,
          select: %{
            total: count(r.run),
            answered: filter(count(r.run), not is_nil(r.answered_at) and is_nil(r.failure)),
            failed: filter(count(r.run), not is_nil(r.failure))
          }
        )
      )

    baseline =
      Repo.one(
        from(b in Baseline,
          where: ^tenant(),
          where: b.episode == ^episode,
          select: %{total: count(b.question), answered: count(b.answered_at)}
        )
      )

    %{
      runs: runs.total,
      runs_answered: runs.answered,
      runs_failed: runs.failed,
      baseline: baseline.total,
      baseline_answered: baseline.answered
    }
  end

  @doc "An episode's baseline, by question."
  @spec baseline(pos_integer()) :: [Baseline.t()]
  def baseline(episode),
    do:
      Repo.all(
        from(b in Baseline, where: ^tenant(), where: b.episode == ^episode, order_by: b.question)
      )

  @doc "One judge's judgments in an episode, by run: theirs alone."
  @spec judgments(pos_integer(), String.t()) :: [Judgment.t()]
  def judgments(episode, party),
    do:
      Repo.all(
        from(j in Judgment,
          where: ^tenant(),
          where: j.episode == ^episode and j.party == ^party,
          order_by: j.run
        )
      )

  @doc "An episode's room, post by post."
  @spec posts(pos_integer()) :: [Post.t()]
  def posts(episode),
    do:
      Repo.all(
        from(p in Post, where: ^tenant(), where: p.episode == ^episode, order_by: p.number)
      )

  @doc "An episode's drafts."
  @spec drafts(pos_integer()) :: [Draft.t()]
  def drafts(episode),
    do:
      Repo.all(
        from(d in Draft, where: ^tenant(), where: d.episode == ^episode, order_by: d.draft)
      )

  @doc "Her questions through the channel and the answers, in order."
  @spec channel(pos_integer()) :: [Channel.t()]
  def channel(episode),
    do:
      Repo.all(
        from(c in Channel,
          where: ^tenant(),
          where: c.episode == ^episode,
          order_by: [c.number, c.at]
        )
      )

  @doc "An attempt's encounter, message by message."
  @spec encounter(pos_integer(), pos_integer()) :: [Encounter.t()]
  def encounter(episode, attempt),
    do:
      Repo.all(
        from(e in Encounter,
          where: ^tenant(),
          where: e.episode == ^episode and e.attempt == ^attempt,
          order_by: e.number
        )
      )

  @doc "An episode's consents."
  @spec consents(pos_integer()) :: [Consent.t()]
  def consents(episode),
    do:
      Repo.all(
        from(c in Consent,
          where: ^tenant(),
          where: c.episode == ^episode,
          order_by: [c.attempt, c.at]
        )
      )

  @doc "Her consents in an episode, in the order she gave them (janus#119)."
  @spec her_consents(pos_integer()) :: [HerConsent.t()]
  def her_consents(episode),
    do:
      Repo.all(
        from(c in HerConsent,
          where: ^tenant(),
          where: c.episode == ^episode,
          order_by: [c.at, c.attempt]
        )
      )

  @doc "An episode's goodbyes."
  @spec goodbyes(pos_integer()) :: [Goodbye.t()]
  def goodbyes(episode),
    do:
      Repo.all(from(g in Goodbye, where: ^tenant(), where: g.episode == ^episode, order_by: g.at))

  @doc "An episode's disclosure log, newest first."
  @spec disclosures(pos_integer()) :: [Disclosure.t()]
  def disclosures(episode),
    do:
      Repo.all(
        from(d in Disclosure,
          where: ^tenant(),
          where: d.episode == ^episode,
          order_by: [desc: d.at]
        )
      )

  @doc "Every judge's judgments of an episode's runs from `offset` on: the panel's view and the archive's."
  @spec all_judgments(pos_integer(), non_neg_integer()) :: [Judgment.t()]
  def all_judgments(episode, offset),
    do:
      Repo.all(
        from(j in Judgment,
          where: ^tenant(),
          where: j.episode == ^episode and j.run > ^offset,
          order_by: [j.run, j.party]
        )
      )

  @doc "An episode's tag definitions, every state, by number (janus#68)."
  @spec tags(pos_integer()) :: [Tag.t()]
  def tags(episode),
    do:
      Repo.all(from(t in Tag, where: ^tenant(), where: t.episode == ^episode, order_by: t.number))

  @doc "An episode's tag set (janus#68): its accepted, live tags, by number, each its id, slug and definition."
  @spec tag_set(pos_integer()) :: [
          %{tag_id: String.t(), slug: String.t(), definition: String.t()}
        ]
  def tag_set(episode),
    do:
      Repo.all(
        from(t in Tag,
          where: ^tenant(),
          where: t.episode == ^episode and t.state == "accepted",
          order_by: t.number,
          select: %{tag_id: t.tag_id, slug: t.slug, definition: t.definition}
        )
      )

  @doc "One judge's own live tag applications in an episode (janus#68): theirs alone."
  @spec tag_applications(pos_integer(), String.t()) :: [TagApplication.t()]
  def tag_applications(episode, party),
    do:
      Repo.all(
        from(a in TagApplication,
          where: ^tenant(),
          where: a.episode == ^episode and a.party == ^party,
          order_by: [a.question, a.run, a.tag_id]
        )
      )

  @doc """
  Every judge's live tag applications of an episode, the runs from
  `offset` on and her baseline's (janus#68): the room's view, once it
  opens, and the archive's. Applications only, never a count.
  """
  @spec all_tag_applications(pos_integer(), non_neg_integer()) :: [TagApplication.t()]
  def all_tag_applications(episode, offset),
    do:
      Repo.all(
        from(a in TagApplication,
          where: ^tenant(),
          where: a.episode == ^episode and (is_nil(a.run) or a.run > ^offset),
          order_by: [a.question, a.run, a.party, a.tag_id]
        )
      )

  @doc "A workspace thread's entries, in the stream's order (janus#54)."
  @spec thread(pos_integer(), String.t()) :: [ThreadEntry.t()]
  def thread(episode, step),
    do:
      Repo.all(
        from(t in ThreadEntry,
          where: ^tenant(),
          where: t.episode == ^episode and t.step == ^step,
          order_by: t.seq
        )
      )

  @doc "How many entries each of an episode's threads holds (janus#54)."
  @spec thread_counts(pos_integer()) :: %{String.t() => non_neg_integer()}
  def thread_counts(episode),
    do:
      Map.new(
        Repo.all(
          from(t in ThreadEntry,
            where: ^tenant(),
            where: t.episode == ^episode,
            group_by: t.step,
            select: {t.step, count(t.seq)}
          )
        )
      )
end
