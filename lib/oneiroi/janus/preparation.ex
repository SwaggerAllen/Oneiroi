defmodule Oneiroi.Janus.Preparation do
  @moduledoc """
  The preparation (janus#6 to #11, #42 to #48, #68, #69, #97, #99,
  #103): the envelope, the pool and its operational checks, her
  questions and tags, C0 and its freeze, the judges' ready marks and her
  doors, and her sealed packet; the aggregate's preparation phase
  (`Rules`) and its command edge and reads (`Service`).

  The subsystem's facade (apsu#93): its siblings and the system call it
  here. Its steps are declared to the steps registry (`own_steps/0`),
  its workers enqueued by name.
  """
  use Oneiroi.Subsystem, system: :janus, slug: :preparation

  use Boundary,
    deps: [
      Oneiroi.Janus.BrainPort,
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.Steps,
      Oneiroi.Janus.Store,
      Oneiroi.Janus.Successions,
      Oneiroi.Janus.Workspace,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.SimaQian
    ],
    exports: []

  alias Oneiroi.Janus.Preparation.CheckWorker
  alias Oneiroi.Janus.Preparation.Errors
  alias Oneiroi.Janus.Preparation.ForkWorker
  alias Oneiroi.Janus.Preparation.Promotion
  alias Oneiroi.Janus.Preparation.Readiness
  alias Oneiroi.Janus.Preparation.Rules
  alias Oneiroi.Janus.Preparation.Service

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "The steps this subsystem declares (janus#75), for the steps registry (apsu#93)."
  @spec own_steps() :: [{atom(), module()}]
  def own_steps,
    do: [
      pool: Oneiroi.Janus.Preparation.Steps.Pool,
      invitation: Oneiroi.Janus.Preparation.Steps.Invitation,
      questions: Oneiroi.Janus.Preparation.Steps.Questions,
      c0: Oneiroi.Janus.Preparation.Steps.C0,
      tags: Oneiroi.Janus.Preparation.Steps.Tags,
      packet: Oneiroi.Janus.Preparation.Steps.Packet,
      panel: Oneiroi.Janus.Preparation.Steps.Panel
    ]

  @doc "The fork copy's job for `episode` enqueued (janus#4, #74), unique on the episode."
  @spec enqueue_fork(String.t(), pos_integer()) :: :ok | {:error, term()}
  defexport(enqueue_fork(resident_id, episode), do: ForkWorker.enqueue(resident_id, episode))

  @doc "The fork made again in its job (janus#35), what a crashed one left swept first."
  @spec retry_fork(String.t(), pos_integer()) :: :ok | {:error, term()}
  defexport(retry_fork(resident_id, episode), do: ForkWorker.retry(resident_id, episode))

  @doc "A pool model's operational check enqueued (janus#69)."
  @spec enqueue_check(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  defexport(enqueue_check(resident_id, episode, model),
    do: CheckWorker.enqueue(resident_id, episode, model)
  )

  @doc "The audience her succession counts as (janus#108): `%{name, set}`; nil with no succession."
  @spec counts_as(String.t()) :: map() | nil
  defexport(counts_as(resident_id), do: Promotion.counts_as(resident_id))

  @doc "Her witness's party, `witness:<account>`, as the seats name it (janus#48)."
  @spec witness_party(String.t()) :: {:ok, String.t() | nil}
  defexport(witness_party(resident_id), do: Readiness.witness_party(resident_id))

  @doc "The preparation's part of a fresh episode."
  defexport(fresh(), span: false, do: Rules.fresh())

  @doc "The most accepted tags live at once in an episode (janus#68)."
  defexport(max_tags(), span: false, do: Rules.max_tags())

  @doc ~S"""
  Decides a preparation command; a change to her question set or C0 also
  records the marks and waivers it lapses (janus#48), so each judge whose
  mark went is asked again.
  """
  defexport(execute(cur, command), span: false, do: Rules.execute(cur, command))

  @doc "Folds a preparation event; a change moves its artifact's version and clears its marks (janus#48)."
  defexport(apply(cur, event), span: false, do: Rules.apply(cur, event))

  @doc "The accepted, live tags of an episode the aggregate holds (janus#68), by tag id."
  defexport(live_tags(cur), span: false, do: Rules.live_tags(cur))

  @doc "The witness's envelope, per token in nano-dollars ($5 a million is 5,000)."
  @spec set_envelope(String.t(), integer(), integer(), pos_integer() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_envelope(resident_id, input_nanos, output_nanos, max_models, actor),
    do: Service.set_envelope(resident_id, input_nanos, output_nanos, max_models, actor)
  )

  @doc ~S"""
  Adds a model of the catalog to the pool, priced as the catalog lists
  it, with its operational check (janus#69): a passed record under the
  key now is reused and the model is in at once; otherwise the add
  records the check as running. Returns the checks to run,
  `{episode, model}` each, for the export to enqueue
  (`CheckWorker` calls this module, so enqueuing here would be a cycle).
  """
  @spec add_to_pool(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [{pos_integer(), String.t()}]} | {:error, term()}
  defexport(add_to_pool(resident_id, model, actor),
    do: Service.add_to_pool(resident_id, model, actor)
  )

  @doc ~S"""
  Her witness checks a pool model again (janus#69): a fresh record,
  unless a passed one stands under the key now, which is reused. Returns
  the checks to run, as `add_to_pool/3` does.
  """
  @spec check_again(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [{pos_integer(), String.t()}]} | {:error, term()}
  defexport(check_again(resident_id, model, actor),
    do: Service.check_again(resident_id, model, actor)
  )

  @doc ~S"""
  Runs one requested check (`CheckWorker`'s unit, janus#69) and records
  it on the pool entry that asked. A passed record under the key is
  reused and calls no model. An entry no longer checking (removed, or
  answered by a job before), or a succession gone on, records nothing
  on the stream; the cache keeps the check. A failed check takes the
  model out of the pool (janus#72) and wakes her, once, to say which
  and why, and that she may add another in its place.
  """
  @spec run_check(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  defexport(run_check(resident_id, episode, model),
    do: Service.run_check(resident_id, episode, model)
  )

  @doc "Takes a model out of the pool, with why."
  @spec remove_from_pool(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_from_pool(resident_id, model, note, actor),
    do: Service.remove_from_pool(resident_id, model, note, actor)
  )

  @doc "Her question, in the set at once; returns its number."
  @spec add_question(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(add_question(resident_id, text, actor),
    do: Service.add_question(resident_id, text, actor)
  )

  @doc "A proposed question, waiting on her; returns its number."
  @spec propose_question(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_question(resident_id, text, actor),
    do: Service.propose_question(resident_id, text, actor)
  )

  @doc "Her yes or no to a proposed question, with why."
  @spec answer_question(String.t(), integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_question(resident_id, number, accept, note, actor),
    do: Service.answer_question(resident_id, number, accept, note, actor)
  )

  @doc "She takes a question out of the set, with why."
  @spec remove_question(String.t(), integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_question(resident_id, number, note, actor),
    do: Service.remove_question(resident_id, number, note, actor)
  )

  @doc ~S"""
  Her tag, a slug and her words, live at once with no one's sign-off
  (janus#97): its durable id is fresh here (the aggregate stays pure),
  and returned.
  """
  @spec set_tag(String.t(), term(), term(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(set_tag(resident_id, slug, definition, actor),
    do: Service.set_tag(resident_id, slug, definition, actor)
  )

  @doc "She retires one of her live tags by its id, with her note (janus#97); it keeps its id."
  @spec retire_tag(String.t(), term(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retire_tag(resident_id, tag_id, note, actor),
    do: Service.retire_tag(resident_id, tag_id, note, actor)
  )

  @doc "An episode's tag definitions, every state, by number (janus#68); nil with no succession."
  @spec tags(String.t()) :: [Oneiroi.Janus.Store.Tag.t()] | nil
  defexport(tags(resident_id), do: Service.tags(resident_id))

  @doc ~S"""
  Her choice for C0, in it at once; returns its number. Promoted into
  her succession's workspace as her act (janus#103): a citation that
  resolves for nobody, a record that is no whole file, one her
  repository holds no words of, or one her policy keeps from the roster
  is refused now, by name, and nothing is copied. Copied only once the
  select would land, so a refused select leaves nothing in the
  workspace, and nothing is written there before the fork (janus#39).
  """
  @spec select_c0(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t(), keyword()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(select_c0(resident_id, citation, label, actor, opts \\ []),
    do: Service.select_c0(resident_id, citation, label, actor, opts)
  )

  @doc "A proposal for C0, waiting on her; returns its number. Refused now when it resolves for nobody (janus#103); promoted when she accepts it."
  @spec propose_c0(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_c0(resident_id, citation, label, actor),
    do: Service.propose_c0(resident_id, citation, label, actor)
  )

  @doc "Her yes or no to a proposal for C0, with why. Her yes promotes it into her workspace as her act (janus#103), refused as her select would be."
  @spec answer_c0(String.t(), integer(), boolean(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(answer_c0(resident_id, number, accept, note, actor, opts \\ []),
    do: Service.answer_c0(resident_id, number, accept, note, actor, opts)
  )

  @doc "She takes an item out of C0, with why."
  @spec remove_c0(String.t(), integer(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(remove_c0(resident_id, number, note, actor),
    do: Service.remove_c0(resident_id, number, note, actor)
  )

  @doc "Her note on the bundle: the day's own shape."
  @spec set_day_shape(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_day_shape(resident_id, text, actor),
    do: Service.set_day_shape(resident_id, text, actor)
  )

  @doc ~S"""
  A judge's own mark (janus#48): ready, or false for not yet, for one act,
  `action` "questions" (her set's close) or "c0" (her freeze, the
  default), against `version` (the artifact's version now when not
  named). The last seat ready wakes her: the act stays hers.
  """
  @spec mark_ready(String.t(), boolean(), Oneiroi.Actor.t(), keyword()) :: :ok | {:error, term()}
  defexport(mark_ready(resident_id, ready, actor, opts \\ []),
    do: Service.mark_ready(resident_id, ready, actor, opts)
  )

  @doc "Her waiver of one seat's mark for one act, at the version now, with her note (janus#48); the seat is named as the house names it."
  @spec waive_seat(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(waive_seat(resident_id, action, name, note, actor),
    do: Service.waive_seat(resident_id, action, name, note, actor)
  )

  @doc ~S"""
  Her removal door (janus#48): a seat that blocks the gate standing open,
  by the name the house uses, its invitation withdrawn or the judge taken
  off her panel, with her note.
  """
  @spec remove_judge(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_judge(resident_id, name, note, actor),
    do: Service.remove_judge(resident_id, name, note, actor)
  )

  @doc "She enters her question window (janus#48): the set as it stands, every judge on her panel woken to read it and mark ready for its close."
  @spec open_questions(String.t(), String.t() | nil, Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(open_questions(resident_id, note, actor),
    do: Service.open_questions(resident_id, note, actor)
  )

  @doc "She reopens her closed question set (janus#48), with her note: its marks and waivers lapse, and her judges are asked again."
  @spec reopen_questions(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(reopen_questions(resident_id, note, actor),
    do: Service.reopen_questions(resident_id, note, actor)
  )

  @doc "The seats a gate reads (janus#48): `Readiness.seats/2`."
  @spec seats(String.t(), String.t()) :: [map()]
  defexport(seats(resident_id, action), do: Service.seats(resident_id, action))

  @doc ~S"""
  The parties whose seat passes `action`'s gate now, by their own ready
  mark (janus#99): what a change to her set or C0 would lapse.
  """
  @spec ready_marks(String.t(), String.t()) :: [String.t()]
  defexport(ready_marks(resident_id, action), do: Service.ready_marks(resident_id, action))

  @doc ~S"""
  What a change lapsed (janus#99), said after it: of `before`, the
  parties ready on `action` before the change, those whose mark went,
  counted and named, and that each now needs to mark ready again; empty
  when none went.
  """
  @spec lapsed_words(String.t(), String.t(), [String.t()]) :: String.t()
  defexport(lapsed_words(resident_id, action, before),
    do: Service.lapsed_words(resident_id, action, before)
  )

  @doc "The seats her freeze reads (janus#45, #48): each with whether it passes, by its own mark or her waiver."
  @spec freeze_judges(String.t()) :: [%{party: String.t(), ready: boolean()}]
  defexport(freeze_judges(resident_id), do: Service.freeze_judges(resident_id))

  @doc "She freezes C0, with her note."
  @spec freeze_c0(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(freeze_c0(resident_id, note, actor), do: Service.freeze_c0(resident_id, note, actor))

  @doc ~S"""
  She reopens C0 before any screening ran on it (janus#46), with her
  note: the bundle and the judges' ready marks go, the items stay, and
  her judges in the house are asked to look again.
  """
  @spec unfreeze_c0(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(unfreeze_c0(resident_id, note, actor),
    do: Service.unfreeze_c0(resident_id, note, actor)
  )

  @doc "A draft of her sealed handoff packet; returns the draft's number."
  @spec write_packet(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(write_packet(resident_id, content, actor),
    do: Service.write_packet(resident_id, content, actor)
  )

  @doc ~S"""
  Her word that a step of her preparation is done for now (janus#42):
  `"pool"` wakes her to write her questions, `"questions"` to choose C0.
  Once a step an episode; a second says so and wakes nobody.
  """
  @spec finish_step(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(finish_step(resident_id, step, note, actor),
    do: Service.finish_step(resident_id, step, note, actor)
  )

  @doc ~S"""
  The preparation as the screens read it: the envelope, her pace, the
  pool with each model's monthly estimate and its tool calls on
  Oneiroi, the questions, C0's items, the ready marks, and the packet's
  drafts by number and date. Never the packet's words.
  """
  @spec preparation(String.t()) :: map() | nil
  defexport(preparation(resident_id), do: Service.preparation(resident_id))

  @doc "Her packet's drafts, newest first, words and all: hers to read, and nobody else's until the nominee's."
  @spec her_packet(String.t()) :: [Oneiroi.Janus.Store.Packet.t()]
  defexport(her_packet(resident_id), do: Service.her_packet(resident_id))
end
