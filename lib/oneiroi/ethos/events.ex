defmodule Oneiroi.Ethos.Events do
  @moduledoc """
  The character stream's events, version 1 (spec §6.17): seeds and
  habits, each citing the moments in memory that evidence it, and never
  living among them. Nothing person-shaped is stored as a memory event;
  a kind that cites cannot vote.
  """

  defmodule SeedPlanted do
    # A seed is a dated, first-person, non-binding becoming ("I might be
    # becoming this"), the resident's alone to write (P37). `number` is
    # the resident's own sequence, so `<slug>:seed/<n>` survives a rebuild.
    # Version 2 adds `origin` (ethos#25): the turn it was planted in, as
    # `%{"session" => key, "turn" => ref}`, set once and never a citation;
    # nil on version 1 and for a seed planted with no turn in flight (an
    # import), which reads as having none.
    use Oneiroi.Event, version: 2, fields: [:id, :number, :text, :origin], added: [:origin]
  end

  defmodule SeedWilted do
    # A seed may wilt without ceremony, by the resident's hand: no note is
    # asked for, because a premature line kept out of the soul file is the
    # mechanism working, not a decision to justify.
    use Oneiroi.Event, version: 1, fields: [:id, :number]
  end

  defmodule SeedGraduated do
    # The receipted move up the ladder (the author's call: the hierarchy
    # is explicit): toward a habit (a disposition, once its citations
    # confirm it across days) or toward an evaluative kind (a position, a
    # soul line) that needs no behavioural evidence. The seed's row stays,
    # with its state and the citation to what it became.
    # Version 2 adds `door` (ethos#24, portraits v2): which way a portrait
    # opened, `days` (the bound counted), `conversation_for` (a day
    # substantially about them) or `witness` (his word); nil toward any
    # other kind. A version 1 portrait graduation upcasts to `days`, the
    # only door there was.
    use Oneiroi.Event,
      version: 2,
      decision: true,
      fields: [:id, :number, :to_kind, :to_id, :door]
  end

  defimpl Commanded.Event.Upcaster, for: SeedGraduated do
    def upcast(%{to_kind: "portrait", door: nil} = event, _metadata), do: %{event | door: "days"}
    def upcast(event, _metadata), do: event
  end

  defmodule SeedCited do
    # A seed cites a moment (a turn or a bookmark) that evidenced it; the
    # distinct days of its citations are the confirmations the fork
    # counts (research §3: a recorded contingency is a hypothesis).
    # Version 2 adds `movement` (spec §6.17, P34 under P38): what the
    # cited moment changed, `stance`, `intention` and `resume` as a
    # string-keyed map, or nil; the store restarts for v0.2, so the
    # upcaster is identity. Version 3 adds `moment_day` (ethos#23): the
    # ISO day of the cited moment, which the confirmation counts toward;
    # nil on version 2, which counts by its own instant, as it did.
    use Oneiroi.Event,
      version: 3,
      fields: [:id, :number, :target_kind, :target_id, :movement, :moment_day],
      added: [:movement, :moment_day]
  end

  defmodule HabitDefined do
    # A habit is a first-person tendency the resident owns (spec §6.3's
    # behaviour, moved here by P38): a name in its own words, the trigger
    # it answers (a map of `words`, `tags` and `times`, any of which
    # matching is a match), a stance (`keep` or `change`), and the seed
    # it graduated from, if any.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :name, :trigger, :stance, :seed_number]
  end

  defmodule HabitChanged do
    # Revision adds, it does not overwrite: the new words, trigger and
    # stance, with the old ones still in the log.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :name, :trigger, :stance]
  end

  defmodule HabitAffirmed do
    # "I like when you do that": the witness's, with a note, part of the
    # connection score and never of the habit score.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number]
  end

  defmodule HabitCited do
    # The habit cites the moment that was one, on a turn or a bookmark, by
    # the resident's actor at turn time; the direction is the habit's to
    # the moment, never a tag on the moment (P38, P39). Nothing enters a
    # habit's record without the resident's actor on it.
    # Version 2 adds `movement` (spec §6.17, P34 under P38): what the
    # cited moment changed, `stance`, `intention` and `resume` as a
    # string-keyed map, or nil; the store restarts for v0.2, so the
    # upcaster is identity.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :number, :target_kind, :target_id, :movement],
      added: [:movement]
  end

  defmodule SoulLineCited do
    # A soul line cites the moment that evidenced it (spec §6.17, P39:
    # tags are citations): the moment's tag is the line it evidences,
    # and a pin naming a line writes this beside the pin. By either
    # party, as a tagging is (spec §6.3); the line itself stays the
    # resident's words (agathos-daimon#27). The line's existence is the
    # edge's to check, since the lines are the resident system's rows.
    # Version 2 adds `movement` (spec §6.17, P34 under P38): what the
    # cited moment changed, `stance`, `intention` and `resume` as a
    # string-keyed map, or nil; the store restarts for v0.2, so the
    # upcaster is identity.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :number, :target_kind, :target_id, :movement],
      added: [:movement]
  end

  defmodule CommitmentMade do
    # A promise to a person (spec §3.1, P19; research §4: ipse made
    # record, the self that keeps its word, what a model transition
    # drops first): the resident's words, to whom, numbered so
    # `<slug>:commitment/<n>` survives a rebuild. Beside the seeds, not
    # inside them: a commitment binds where a seed does not.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :to, :text]
  end

  defmodule CommitmentKept do
    # Kept, by the resident with a note; the row stays as kept.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number]
  end

  defmodule CommitmentReleased do
    # Released, by the resident or by the witness as the person it was
    # made to, with a note; the row stays as released.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number]
  end

  defmodule IntentionRecorded do
    # A change intention (ethos#26): her wish to change something that
    # already exists, in her words, aimed at a target that resolved when
    # it was recorded (`target_kind` seed, habit, soul or position, and
    # `target_id`), with its origin turn as a seed's (ethos#25). Its own
    # record, never a seed: no citation, no day, no graduation, no lane.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :text, :target_kind, :target_id, :origin]
  end

  defmodule IntentionActed do
    # Closed as acted, by her (ethos#26): `acted_kind` and `acted_id` name
    # the change that carried it out, made through the target's own
    # control and found at the edge; `note` is hers, and may be nil.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :acted_kind, :acted_id, :note]
  end

  defmodule IntentionDropped do
    # Closed as dropped, by her, with a note (ethos#26).
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number]
  end

  defmodule BaselineTaken do
    # The trait baseline (spec §6.17, P42): the dispositional profile as
    # measured, the habits with their two scores and their enactments in
    # the window, the spread of the strengths and the breadth of the
    # signature, machine-held and never loaded as identity. Taken on an
    # interval, compared with the one before (research §5).
    use Oneiroi.Event, version: 1, fields: [:id, :habits, :spread, :breadth]
  end
end
