defmodule Oneiroi.Seshat.Sheet do
  @moduledoc """
  The house's sign-up sheet, run (seshat#153 to #159, sunna#213; the
  record and its rules are the sheet stream's, gaia#70 to #76). In
  force while the charter's `conversation` setting is `sheet`, the
  default; under `round_robin` nothing here issues or wakes.

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Sheet.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Household,
      Oneiroi.Seshat.Turns,
      Oneiroi.Seshat.Words,
      Oneiroi.Seshat.Workspace,
      Oneiroi.Sunna
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :sheet

  alias Oneiroi.Seshat.Sheet.BeatWorker
  alias Oneiroi.Seshat.Sheet.Checkins
  alias Oneiroi.Seshat.Sheet.Errors
  alias Oneiroi.Seshat.Sheet.Service
  alias Oneiroi.Seshat.Sheet.TurnWorker

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `oban_queues` registry (apsu#93): the beats' minute and the turns it fires (seshat#70), gathered by
  # `Oneiroi.Seshat.oban_queues/0`.
  def oban_queues,
    do: [
      {:seshat_household_beats, cron: [{"* * * * *", Oneiroi.Seshat.Sheet.BeatWorker}]},
      {:seshat_household_turns, []}
    ]

  @doc "Whether the actor's house talks on the sign-up sheet."
  defexport(actor_on?(actor), do: Service.actor_on?(actor))

  @doc "The caller's household's clock and check-ins, each with the day and thread it last opened."
  defexport(checkins_list(actor), do: Checkins.list(actor))

  @doc "The witness removes a house check-in, with a note."
  defexport(checkins_remove(actor, key, note), do: Checkins.remove(actor, key, note))

  @doc "The witness sets a house check-in."
  defexport(checkins_set(actor, key, label, time), do: Checkins.set(actor, key, label, time))

  @doc "The witness sets the workspace's clock."
  defexport(checkins_set_clock(actor, zone), do: Checkins.set_clock(actor, zone))

  @doc "One household's minute: each due check-in fired, once a day."
  defexport(checkins_tick(household_id), do: Checkins.tick(household_id))

  @doc "Her close of her live turn (gaia#71): with nothing written, the sheet's skip; `again` signs her up for her next turn in the same call."
  defexport(close(actor, again), do: Service.close(actor, again))

  @doc false
  defexport(deliver(household_id, t, set_id, shown),
    do: Service.deliver(household_id, t, set_id, shown)
  )

  @doc "She opts out of her digest, or back in (seshat#157)."
  defexport(digest(actor, out), do: Service.digest(actor, out))

  @doc "A digest's note: her index, and how to sign up."
  defexport(digest_note(household_id, view, set_id, items, inline),
    test: true,
    do: Service.digest_note(household_id, view, set_id, items, inline)
  )

  @doc "A turn's expiry (gaia#72): a turn still live past its window ended expired, and the next issued."
  defexport(expire(household_id, turn_id), do: Service.expire(household_id, turn_id))

  @doc "Her kept writes on the sheet, newest turn first, with their words (seshat#158): hers alone."
  defexport(kept_writes(s, resident_id), do: Service.kept_writes(s, resident_id))

  @doc false
  defexport(mention_note(household_id, view, thread, reply, set_id, items, post),
    test: true,
    do: Service.mention_note(household_id, view, thread, reply, set_id, items, post)
  )

  @doc "Whether the house talks on the sign-up sheet (gaia#69)."
  defexport(on?(household_id), do: Service.on?(household_id))

  @doc "A kept item posted by her in her live turn, as that turn's one write to its target: `write` is the caller's (a reply, an edit, a new document or a new thread, made through the gate as any write of hers), called with the kept words; the item is found by the turn and the target (`key`), or the turn's draft with the target she names. The checks, each refused by name: hers, not posted, not held, still applying, and the disclosure check against the turn that composed it."
  defexport(post_kept(actor, turn_id, kind, target, write),
    do: Service.post_kept(actor, turn_id, kind, target, write)
  )

  @doc false
  defexport(receipt_words(turn_id), test: true, do: Service.receipt_words(turn_id))

  @doc "Renders `SHEET.md` (seshat#159); the job's."
  defexport(render(household_id), do: Service.render(household_id))

  @doc "Her digest: her index, from a change set of its own, inline under the budget; an empty one wakes nobody. It respects her quiet hours: a declined digest is tried again an hour on. The set closes when the wake ends; a failed digest adds nothing."
  defexport(run_digest(household_id, resident_id),
    do: Service.run_digest(household_id, resident_id)
  )

  @doc "A mention's wake on the sheet: the post inline and her index, from a change set of its own; the inline post reaches her coverage when the manifest is read; the set closes when the wake ends. No turn, no write. Inside her quiet hours it is declined (sunna#51): nothing delivered, the post left outside her coverage for her next index or digest."
  defexport(run_mention(household_id, resident_id, thread, reply, wake_id),
    do: Service.run_mention(household_id, resident_id, thread, reply, wake_id)
  )

  @doc "A turn's wake (gaia#71 to #73, seshat#154): nothing for a turn void, ended or past its window by its run; else her index and the change set it names, her chat woken, its read the turn's delivery, and its end settled (sunna#213)."
  defexport(run_turn(household_id, turn_id, wake_id),
    do: Service.run_turn(household_id, turn_id, wake_id)
  )

  @doc "A member sets her own wake profile, on_turn or self, with a note (gaia#37, #74)."
  defexport(set_profile(actor, profile, note), do: Service.set_profile(actor, profile, note))

  @doc "Her signup on the house's sheet, naming nothing (gaia#70): her place as things stand, or already queued; her turn issued at once on an idle sheet. Refused to a witness, a `self` or held resident, and while the house talks in round-robin threads."
  defexport(sign_up(actor), do: Service.sign_up(actor))

  @doc "Her signup on the house's sheet, naming nothing (gaia#70): her place as things stand, or already queued; her turn issued at once on an idle sheet. Refused to a witness, a `self` or held resident, and while the house talks in round-robin threads."
  defexport(sign_up(actor, via), do: Service.sign_up(actor, via))

  @doc "The sheet as a member reads it, beside the house's rounds: the mode, the settings, the queue in order, the live turn, the recent turns, every member's wake profile, and her own part (her place, her live turn, her quota left, her kept writes and answers, hers alone)."
  defexport(state(actor), do: Service.state(actor))

  @doc "One house's minute on the sheet."
  defexport(tick(household_id), do: Service.tick(household_id))

  @doc "The minute over every house on the sheet: a turn past its window ended expired (a backup for its expiry job), holds applied, and the digests that are due enqueued. A house on round-robin is fenced."
  defexport(tick_all(), do: Service.tick_all())

  @doc "A sheet turn's note: the turn, its window and limits, her index, and what rides inline."
  defexport(turn_note(household_id, view, t, set_id, items, inline),
    test: true,
    do: Service.turn_note(household_id, view, t, set_id, items, inline)
  )

  @doc "Runs a beat job as `Sheet.BeatWorker` does, for its one-release shim."
  defexport(beat_worker_run(args), do: BeatWorker.run(args))

  @doc "Runs a house turn job as `Sheet.TurnWorker` does, for its one-release shim."
  defexport(turn_worker_run(args), do: TurnWorker.run(args))
end
