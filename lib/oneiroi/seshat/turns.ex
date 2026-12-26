defmodule Oneiroi.Seshat.Turns do
  @moduledoc """
  When members act in a house: the gate and the post quota, round-robin
  rounds, mentions' wakes and who is working now (`systems/seshat/turns.md`).
  A nested boundary of Seshat's (plan 3.7), below the household's: the
  shelf's writes pass the gate here, and what reads the shelf to run a
  turn (the sheet, its workers and check-ins) sits in the parent. This
  module only declares it.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Words,
      Oneiroi.Seshat.Workspace,
      Oneiroi.Sunna
    ],
    exports: [
      # oneiroi:allow unwrapped_export behaviour Janus implements, named by config, never called through
      SuccessionPort
    ]

  use Oneiroi.Subsystem, system: :seshat, slug: :turns

  alias Oneiroi.Seshat.Turns.Errors
  alias Oneiroi.Seshat.Turns.Gate
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.Seshat.Turns.HouseWorking
  alias Oneiroi.Seshat.Turns.Mentions
  alias Oneiroi.Seshat.Turns.SheetTurns
  alias Oneiroi.Seshat.Turns.Wakes

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `config` registry (apsu#93): its settings, gathered by
  # `Oneiroi.Seshat.config/0`.
  def config do
    [
      {:succession_port, "SESHAT_SUCCESSION_PORT",
       cast: &__MODULE__.cast_succession_port/1,
       default: "janus",
       usage:
         "which succession port answers the house's rounds on a succession workspace's threads (seshat#123): janus, the only one; named as an atom because Janus depends on this system for the workspace's repository"}
    ]
  end

  # Janus depends on this system for the workspace's repository, so its
  # port is named as an atom here.
  @doc false
  def cast_succession_port("janus"), do: {:ok, :"Elixir.Oneiroi.Janus"}

  def cast_succession_port(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected janus"}
  end

  @doc false
  # The system's `children` registry (apsu#93): who in the house is working now (seshat#90), gathered by
  # `Oneiroi.Seshat.children/0`.
  def children, do: [Oneiroi.Seshat.Turns.HouseWorking]

  @doc false
  # The system's `processes` registry (apsu#93): its named process, gathered by
  # `Oneiroi.Seshat.processes/0`.
  def processes, do: [{:seshat_house_working, :local}]

  @doc false
  defexport(gate_document_gate(actor, w, view, path, sheet),
    do: Gate.document_gate(actor, w, view, path, sheet)
  )

  @doc false
  defexport(gate_gate(actor, w, view, target, what, sheet),
    do: Gate.gate(actor, w, view, target, what, sheet)
  )

  @doc false
  defexport(gate_posts(writes, member_id, since), do: Gate.posts(writes, member_id, since))

  @doc false
  defexport(gate_work_writes(view), do: Gate.work_writes(view))

  @doc false
  defexport(gate_writes(view), do: Gate.writes(view))

  @doc false
  defexport(gate_writes_and_work(view), do: Gate.writes_and_work(view))

  @doc "Runs `fun` with the resident marked as working in the house, in `thread` or none."
  defexport(house_working_during(household_id, resident_id, thread, fun),
    span: false,
    do: HouseWorking.during(household_id, resident_id, thread, fun)
  )

  @doc "The residents working in the house now, each with its thread (or nil) and since when."
  defexport(house_working_list(household_id), span: false, do: HouseWorking.list(household_id))

  @doc "She reads a thread while marked: the mark moves to it. Nothing when she is not marked."
  defexport(house_working_reading(household_id, resident_id, thread),
    span: false,
    do: HouseWorking.reading(household_id, resident_id, thread)
  )

  @doc "After a post or a reply is written: the thread's rounds start, or start again when stopped (nothing while they run), and every turn issued, by this or by the token spent before the write, is woken. `first`: the residents the post @mentioned, who take the round's first turns (seshat#97's sibling, gaia#59)."
  defexport(household_rounds_after_write(household_id, thread, actor, spent, first),
    do: HouseholdRounds.after_write(household_id, thread, actor, spent, first)
  )

  @doc false
  defexport(household_rounds_answer_allowed(household_id, resident_id, ref, text),
    do: HouseholdRounds.answer_allowed(household_id, resident_id, ref, text)
  )

  @doc "Her witness clears her suspension by hand (gaia#78): the house's, by a witness of the house who witnesses her; each refusal names its check. Answers the house's suspended residents after."
  defexport(household_rounds_clear(actor, household_id, resident_id),
    do: HouseholdRounds.clear(actor, household_id, resident_id)
  )

  @doc "How a turn the window closed ended, read off its row (brain#149): `answer` (an answer composed, not posted, kept for her), `none` (her wake ended with nothing to post), `failed` (her wake failed, gaia#78) or nil (no wake's end recorded, or the turn not closed by its window)."
  defexport(household_rounds_closed_under(arg1), do: HouseholdRounds.closed_under(arg1))

  @doc "A wake of hers completed, on any channel (gaia#78): in every space where her failed round turns count, they stop counting and any suspension ends, each thread it stopped starting again with her turn first. Called by the brain's wake on a completed answer; a read mark alone never comes here. Nothing where nothing counts."
  defexport(household_rounds_completed(resident_id), do: HouseholdRounds.completed(resident_id))

  @doc "Issues the single turn the checks allowed (`direct_check/3`) and wakes her."
  defexport(household_rounds_direct(w, thread, to), do: HouseholdRounds.direct(w, thread, to))

  @doc "A single turn (seshat#124, gaia#65): `to`, a resident, issued a turn on the thread outside its rounds and woken, where the space runs `direct_turns`; refused by name elsewhere (`direct_turns_off`), for one who may not be sent to (`not_a_recipient`) and on a thread that takes no messages (`thread_closed`). The message itself is written first, by the caller."
  defexport(household_rounds_direct_check(w, thread, to),
    do: HouseholdRounds.direct_check(w, thread, to)
  )

  @doc "A turn's expiry: a turn live still at its window ends `expired`, and the next is woken."
  defexport(household_rounds_expire(household_id, turn_id),
    do: HouseholdRounds.expire(household_id, turn_id)
  )

  @doc "A turn's recorded failure (gaia#78): `%{stage, kind, reason}`, or nil."
  defexport(household_rounds_failure_of(t), do: HouseholdRounds.failure_of(t))

  @doc "The house's residents a turn may go to, from its members (`residents/1`'s for a house)."
  defexport(household_rounds_house_residents(members),
    do: HouseholdRounds.house_residents(members)
  )

  @doc "The window closed under her wake's end (brain#149): the turn ended `expired` if it is still open, then the wake's end recorded with `text` kept. Answers `{:kept, turn, text}` when an answer was kept, else `:ok`. Also the end of an answer whose post for her came too late for the window."
  defexport(household_rounds_keep_closed(household_id, turn, text, ref),
    do: HouseholdRounds.keep_closed(household_id, turn, text, ref)
  )

  @doc "Her round answer posted for her is a thread reply too (kumbukumbu#146): its turn in her chat is marked with the thread and reply, so the witness's unread of her chat leaves it out and her chat shows it read."
  defexport(household_rounds_mark_threaded(resident_id, ref, arg3),
    do: HouseholdRounds.mark_threaded(resident_id, ref, arg3)
  )

  @doc "Whether the space talks in round-robin threads: a house by its charter, a succession's always (seshat#121)."
  defexport(household_rounds_on?(household_id), do: HouseholdRounds.on?(household_id))

  @doc "A resident opts out of a thread's rounds (her live turn there ends with it) or back in."
  defexport(household_rounds_opt(actor, household_id, thread, arg4),
    do: HouseholdRounds.opt(actor, household_id, thread, arg4)
  )

  @doc "Whose turn a thread's is now, in words, for her receipt (brain#149): another's until when, hers again, or the rounds stopped."
  defexport(household_rounds_ownership(household_id, thread, resident_id),
    do: HouseholdRounds.ownership(household_id, thread, resident_id)
  )

  @doc "Her kept answer posted, by her (brain#149): hers, kept and not posted, on the thread she names; checked against the turn that composed it (kumbukumbu/audience#10) as the post for her would have been, then replied as any reply of hers is (her live token, or a stopped thread's free post)."
  defexport(household_rounds_post_kept(actor, household_id, thread, turn_id, reply),
    do: HouseholdRounds.post_kept(actor, household_id, thread, turn_id, reply)
  )

  @doc "`read/2` for a caller that knows whether the space runs its rounds (`on?/1`)."
  defexport(household_rounds_read(household_id, names, on),
    do: HouseholdRounds.read(household_id, names, on)
  )

  @doc "Whom a message in the thread may be sent to (seshat#124): [] where the space runs no single turns."
  defexport(household_rounds_recipients(w, thread), do: HouseholdRounds.recipients(w, thread))

  @doc "A turn's wake: her chat woken with the turn's note while the turn is live, a round's or a single one. Its answer is settled by the one closing-text rule (sunna#137): spent by her own act during the wake, nothing more; blank, the turn ends `empty` and the next is woken; else `post` posts her words as her reply (`post.(turn, text, ref)`, the caller's, since the reply is the front's), and a refusal goes to `refused` (`refused.(turn, text, error, ref)`). The window closing under the wake keeps what it composed (brain#149) and answers `{:kept, turn, text}` for the caller to tell her. A turn spent, ended or past its window wakes nobody."
  defexport(household_rounds_run_turn(household_id, turn_id, wake_id, handlers),
    do: HouseholdRounds.run_turn(household_id, turn_id, wake_id, handlers)
  )

  @doc "After her answer was posted for her (seshat#94): a turn still live then, the post refused, ends `empty`."
  defexport(household_rounds_settle(household_id, turn_id),
    do: HouseholdRounds.settle(household_id, turn_id)
  )

  @doc "A resident skips her live turn in a thread: spent as `skipped`, and the next woken."
  defexport(household_rounds_skip(actor, household_id, thread),
    do: HouseholdRounds.skip(actor, household_id, thread)
  )

  @doc "A reply's token, before it is written: a resident replying where the rounds run spends her live token (`posted`) or is refused; anything else needs none. Answers the events recorded, to wake after the write."
  defexport(household_rounds_spend_for_reply(actor, household_id, thread),
    do: HouseholdRounds.spend_for_reply(actor, household_id, thread)
  )

  @doc "Who in the space is suspended from its rounds for failed wakes (gaia#78, seshat#167): by name, since when, and whether the reader, her witness, may clear it."
  defexport(household_rounds_suspended(household_id, names, reader, failing),
    do: HouseholdRounds.suspended(household_id, names, reader, failing)
  )

  @doc "The expiry's watchdog (gaia#55, seshat#92): every turn still live past its window, in any house, ended `expired` and the next woken, as its own expiry job would have. Run each minute; a turn its job ended first is nothing here."
  defexport(household_rounds_sweep(), do: HouseholdRounds.sweep())

  @doc "`threads/2` for a caller that holds the space's residents (`residents/1`)."
  defexport(household_rounds_threads(household_id, names, residents, failing),
    do: HouseholdRounds.threads(household_id, names, residents, failing)
  )

  @doc false
  defexport(household_rounds_wake_issued(household_id, events),
    do: HouseholdRounds.wake_issued(household_id, events)
  )

  @doc "Whether a message may be written in the thread at all (seshat#122): a house's always; a succession's while its port says the thread takes messages, refused by name (`thread_closed`) after."
  defexport(household_rounds_writable(w, thread), do: HouseholdRounds.writable(w, thread))

  @doc false
  defexport(mentions_first_in(household_id, text, actor, thread),
    do: Mentions.first_in(household_id, text, actor, thread)
  )

  @doc false
  defexport(mentions_mentioned(ok, workspace, actor, attrs, reply),
    do: Mentions.mentioned(ok, workspace, actor, attrs, reply)
  )

  @doc false
  defexport(mentions_mentions_of(household_id, member_id, since),
    do: Mentions.mentions_of(household_id, member_id, since)
  )

  @doc false
  defexport(mentions_mute(actor, thread_name, muted),
    do: Mentions.mute(actor, thread_name, muted)
  )

  @doc false
  defexport(mentions_mutes(actor), do: Mentions.mutes(actor))

  @doc false
  defexport(mentions_named_in(household_id, text), do: Mentions.named_in(household_id, text))

  @doc "The note a post in a task's thread or a work document thread carries when its words name a member (seshat#133): the mention woke nobody, and a queue question is the way to ask. `posted` with `note` added, or as it was."
  defexport(mentions_task_note(posted, w, actor, attrs),
    do: Mentions.task_note(posted, w, actor, attrs)
  )

  @doc false
  defexport(mentions_watch(actor, thread_name, hours),
    do: Mentions.watch(actor, thread_name, hours)
  )

  @doc "How a turn ended, in words."
  defexport(sheet_turns_ending_words(map), do: SheetTurns.ending_words(map))

  @doc "The steps after the sheet recorded `events`: each turn issued woken and its expiry scheduled, each turn ended closing its change set, and `SHEET.md` rendered (`render: :later` from inside the house's lock)."
  defexport(sheet_turns_followed(household_id, events),
    do: SheetTurns.followed(household_id, events)
  )

  @doc "What the next issue needs (gaia#70, #72): the window, the house's `turn_minutes` in seconds, and each member's latest post in the house's conversational threads, unix seconds."
  defexport(sheet_turns_issue(household_id), do: SheetTurns.issue(household_id))

  @doc "Her live turn on the sheet, or nil."
  defexport(sheet_turns_live_of(s, resident_id), do: SheetTurns.live_of(s, resident_id))

  @doc "Whether the house talks on the sign-up sheet (gaia#69): a house's by its charter; a succession's never."
  defexport(sheet_turns_on?(household_id), do: SheetTurns.on?(household_id))

  @doc false
  defexport(sheet_turns_posted(writes), do: SheetTurns.posted(writes))

  @doc "Renders `SHEET.md` from the sheet's stream and commits it when it changed; never authoritative."
  defexport(sheet_turns_render(household_id), do: SheetTurns.render(household_id))

  @doc false
  defexport(wakes_checkin_answer?(actor, arg2), do: Wakes.checkin_answer?(actor, arg2))

  @doc false
  defexport(wakes_manifest(resident_id, channel, causes, household_id, opts),
    do: Wakes.manifest(resident_id, channel, causes, household_id, opts)
  )

  @doc false
  defexport(wakes_open_checkin(household_id, key, label, day),
    do: Wakes.open_checkin(household_id, key, label, day)
  )

  @doc false
  defexport(wakes_wake_house(household_id, note_for, thread),
    do: Wakes.wake_house(household_id, note_for, thread)
  )

  @doc false
  defexport(wakes_wake_house_on_witness(household_id, thread, t, written, actor),
    do: Wakes.wake_house_on_witness(household_id, thread, t, written, actor)
  )
end
