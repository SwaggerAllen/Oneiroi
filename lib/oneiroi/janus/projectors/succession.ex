defmodule Oneiroi.Janus.Projectors.Succession do
  @moduledoc "Folds the succession streams into one row an episode (janus#3)."
  use Oneiroi.Projection, name: "janus_succession"

  import Ecto.Query, only: [from: 2, update: 3]

  alias Ecto.Multi
  alias Oneiroi.Janus.Events, as: Events

  alias Oneiroi.Janus.Store.{
    Baseline,
    Channel,
    Consent,
    Disclosure,
    Draft,
    Encounter,
    Goodbye,
    HerConsent,
    Item,
    Judgment,
    Mark,
    Packet,
    Panel,
    Pool,
    Post,
    Question,
    Run,
    Succession,
    Tag,
    TagApplication
  }

  fold(%Events.Proposed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :succession,
      %Succession{
        resident_id: e.id,
        episode: e.episode,
        state: "proposed",
        dry_run: e.dry_run == true,
        proposed_by: by(e.actor),
        proposed_note: e.note,
        proposed_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode]
    )
  end)

  fold(%Events.Opened{} = e, _metadata, fn multi ->
    multi
    |> set(e, state: "open", opened_note: e.note, opened_at: e.at)
    |> her_consent(e, "open", 0, true)
  end)

  fold(%Events.Declined{} = e, _metadata, fn multi ->
    multi |> ended(e, "declined") |> her_consent(e, "open", 0, false)
  end)

  fold(%Events.Withdrawn{} = e, _metadata, fn multi -> ended(multi, e, "withdrawn") end)
  fold(%Events.Stopped{} = e, _metadata, fn multi -> ended(multi, e, "stopped") end)

  fold(%Events.Cleared{} = e, _metadata, fn multi -> set(multi, e, cleared_at: e.at) end)

  fold(%Events.Forked{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "forked",
      copy_id: e.copy_id,
      fork_sequence: e.sequence,
      fork_commit: e.commit,
      fork_events: e.events,
      forked_at: e.at,
      fork_failure: nil
    )
  end)

  fold(%Events.ForkFailed{} = e, _metadata, fn multi ->
    set(multi, e, fork_failure: e.reason)
  end)

  # Made again (janus#35): the failure no longer stands.
  fold(%Events.ForkRetried{} = e, _metadata, fn multi ->
    set(multi, e, fork_failure: nil)
  end)

  fold(%Events.BackupSet{} = e, _metadata, fn multi ->
    set(multi, e,
      backup_url: e.url,
      backup_token: e.token_ciphertext && Base.decode64!(e.token_ciphertext),
      backup_visibility: e.visibility,
      backup_push: e.push,
      backup_set_at: e.at
    )
  end)

  fold(%Events.AudienceSet{} = e, _metadata, fn multi ->
    set(multi, e, audience: e.audience, audience_note: e.note, audience_set_at: e.at)
  end)

  # ---- preparation (janus#6 to #10) ----

  fold(%Events.EnvelopeSet{} = e, _metadata, fn multi ->
    set(multi, e,
      envelope_input_nanos: e.input_nanos,
      envelope_output_nanos: e.output_nanos,
      envelope_max_models: Map.get(e, :max_models),
      envelope_set_at: e.at
    )
  end)

  fold(%Events.PoolModelAdded{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :pool,
      %Pool{
        resident_id: e.id,
        episode: e.episode,
        model: e.model,
        added_by: by(e.actor),
        input_nanos: e.input_nanos,
        output_nanos: e.output_nanos,
        added_at: e.at
      },
      on_conflict: [
        set: [
          added_by: by(e.actor),
          input_nanos: e.input_nanos,
          output_nanos: e.output_nanos,
          added_at: e.at,
          removed_note: nil,
          removed_at: nil,
          check_state: nil,
          check_failure_class: nil,
          check_suite_version: nil,
          check_key: nil,
          check_at: nil
        ]
      ],
      conflict_target: [:resident_id, :episode, :model]
    )
  end)

  # Its operational check (janus#69): running since it was asked, then
  # passed or failed as of the record's own instant.
  fold(%Events.CheckRequested{} = e, _metadata, fn multi ->
    pool_check(multi, e,
      check_state: "checking",
      check_failure_class: nil,
      check_suite_version: e.suite_version,
      check_key: e.key,
      check_at: e.at
    )
  end)

  fold(%Events.CheckRecorded{} = e, _metadata, fn multi ->
    pool_check(multi, e,
      check_state: e.result,
      check_failure_class: e.failure_class,
      check_suite_version: e.suite_version,
      check_key: e.key,
      check_at: e.checked_at
    )
  end)

  fold(%Events.PoolModelRemoved{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :pool,
      from(p in Pool,
        where: p.resident_id == ^e.id and p.episode == ^e.episode and p.model == ^e.model
      ),
      set: [removed_note: e.note, removed_at: e.at]
    )
  end)

  fold(%Events.QuestionAdded{} = e, _metadata, fn multi ->
    multi |> question(e, "in") |> bump(e, :questions_version)
  end)

  fold(%Events.QuestionProposed{} = e, _metadata, fn multi -> question(multi, e, "proposed") end)

  # A change to her set or C0 moves its version (janus#48); the marks it
  # lapses go with MarksLapsed.
  fold(%Events.QuestionAccepted{} = e, _metadata, fn multi ->
    multi |> decided(Question, e, "in") |> bump(e, :questions_version)
  end)

  fold(%Events.QuestionDeclined{} = e, _metadata, fn multi ->
    multi |> decided(Question, e, "declined") |> bump(e, :questions_version)
  end)

  fold(%Events.QuestionRemoved{} = e, _metadata, fn multi ->
    multi |> decided(Question, e, "removed") |> bump(e, :questions_version)
  end)

  fold(%Events.C0Selected{} = e, _metadata, fn multi ->
    multi |> item(e, "in") |> bump(e, :c0_version)
  end)

  fold(%Events.C0Proposed{} = e, _metadata, fn multi -> item(multi, e, "proposed") end)

  fold(%Events.C0Promoted{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :promoted,
      from(i in Item,
        where: i.resident_id == ^e.id and i.episode == ^e.episode and i.number == ^e.number
      ),
      set: [copy: e.copy]
    )
  end)

  fold(%Events.C0Accepted{} = e, _metadata, fn multi ->
    multi |> decided(Item, e, "in") |> bump(e, :c0_version)
  end)

  fold(%Events.C0Declined{} = e, _metadata, fn multi ->
    multi |> decided(Item, e, "declined") |> bump(e, :c0_version)
  end)

  fold(%Events.C0Removed{} = e, _metadata, fn multi ->
    multi |> decided(Item, e, "removed") |> bump(e, :c0_version)
  end)

  fold(%Events.DayShapeSet{} = e, _metadata, fn multi ->
    multi |> set(e, day_shape: e.text, day_shape_at: e.at) |> bump(e, :c0_version)
  end)

  fold(%Events.ReadyMarked{} = e, _metadata, fn multi ->
    mark(multi, e, e.action || "c0", by(e.actor), "mark", e.ready, e.version, nil)
  end)

  fold(%Events.SeatWaived{} = e, _metadata, fn multi ->
    mark(multi, e, e.action, e.party, "waiver", nil, e.version, e.note)
  end)

  fold(%Events.MarksLapsed{} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :lapsed,
      from(m in Mark,
        where: m.resident_id == ^e.id and m.episode == ^e.episode and m.action == ^e.action
      )
    )
  end)

  fold(%Events.QuestionsOpened{} = e, _metadata, fn multi ->
    set(multi, e, questions_opened_at: e.at)
  end)

  fold(%Events.QuestionsReopened{} = e, _metadata, fn multi ->
    multi
    |> set(e,
      questions_done_at: nil,
      questions_reopened_at: e.at,
      questions_reopened_note: e.note
    )
    |> bump(e, :questions_version)
  end)

  fold(%Events.JudgeRemoved{} = e, _metadata, fn multi ->
    panel(multi, e, if(e.was == "invited", do: "withdrawn", else: "removed"), e.note)
  end)

  fold(%Events.C0Frozen{} = e, _metadata, fn multi ->
    set(multi, e,
      c0_items: e.items,
      c0_frozen_note: e.note,
      c0_frozen_at: e.at,
      c0_bundle: e.bundle,
      c0_digest: e.digest
    )
  end)

  # Reopened (janus#46): the bundle and the ready marks go, the items stay.
  fold(%Events.C0Unfrozen{} = e, _metadata, fn multi ->
    multi
    |> set(e,
      c0_frozen_at: nil,
      c0_frozen_note: nil,
      c0_bundle: nil,
      c0_digest: nil,
      c0_unfrozen_at: e.at,
      c0_unfrozen_note: e.note
    )
    |> Multi.delete_all(
      :unready,
      from(m in Mark,
        where: m.resident_id == ^e.id and m.episode == ^e.episode and m.action == "c0"
      )
    )
  end)

  fold(%Events.StepFinished{step: "pool"} = e, _metadata, fn multi ->
    set(multi, e, pool_done_at: e.at)
  end)

  fold(%Events.StepFinished{step: "questions"} = e, _metadata, fn multi ->
    set(multi, e, questions_done_at: e.at)
  end)

  fold(%Events.StepFinished{step: "c0"} = e, _metadata, fn multi ->
    set(multi, e, c0_done_at: e.at)
  end)

  fold(%Events.PacketDrafted{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :packet,
      %Packet{
        resident_id: e.id,
        episode: e.episode,
        draft: e.draft,
        content: e.content,
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :draft]
    )
  end)

  # ---- the panel, screening and judging (janus#12 to #15) ----

  fold(%Events.JudgeInvited{} = e, _metadata, fn multi -> panel(multi, e, "invited", nil) end)
  fold(%Events.JudgeJoined{} = e, _metadata, fn multi -> panel(multi, e, "in", nil) end)
  fold(%Events.JudgeLeft{} = e, _metadata, fn multi -> panel(multi, e, "left", e.note) end)

  fold(%Events.ScreeningStarted{} = e, _metadata, fn multi ->
    judges =
      Enum.reduce(e.judges, multi, fn party, m ->
        panel(m, %{e | actor: e.actor} |> Map.put(:party, party), "judge", nil, {:judge, party})
      end)

    runs =
      e.runs
      |> Enum.map(fn r ->
        %{
          resident_id: e.id,
          episode: e.episode,
          run: r["run"] || r[:run],
          model: r["model"] || r[:model],
          question: r["question"] || r[:question],
          refusal: false
        }
      end)

    baseline =
      Enum.map(e.questions, fn q ->
        %{
          resident_id: e.id,
          episode: e.episode,
          question: q,
          model: e.baseline_model,
          refusal: false
        }
      end)

    judges
    |> Multi.insert_all(:runs, Run, runs, on_conflict: :nothing)
    |> Multi.insert_all(:baseline, Baseline, baseline,
      on_conflict:
        {:replace, [:model, :content, :refusal, :failure, :stopped_by, :prior, :answered_at]},
      conflict_target: [:resident_id, :episode, :question]
    )
    # Her baseline is answered again on a re-screen: the tags on the
    # answer it replaces go with it, as the aggregate's do (janus#68).
    |> Multi.delete_all(
      :baseline_tags,
      from(a in TagApplication,
        where: a.resident_id == ^e.id and a.episode == ^e.episode and is_nil(a.run)
      )
    )
    |> set(e,
      state: "screening",
      baseline_model: e.baseline_model,
      screening_note: e.note,
      screening_started_at: e.at,
      run_offset: (runs |> Enum.map(& &1.run) |> Enum.min(fn -> 1 end)) - 1,
      screening_finished_at: nil,
      revealed_at: nil,
      judging_closed_at: nil
    )
  end)

  # The episode's framework version (janus#66): recorded once, at its
  # first start-screening, and never written again.
  fold(%Events.FrameworkRecorded{} = e, _metadata, fn multi ->
    set(multi, e, framework_version: e.version)
  end)

  fold(%Events.RunAnswered{} = e, _metadata, fn multi ->
    answered(multi, :run, run_row(e, e.run), e)
  end)

  fold(%Events.BaselineAnswered{} = e, _metadata, fn multi ->
    answered(multi, :baseline, baseline_row(e, e.question), e)
  end)

  # Asked again (janus#100): the outcome it came after is kept in
  # `prior`, a stop beside its retry and a failure still readable, and
  # the row waits for its job's answer.
  fold(%Events.AnswerRetried{} = e, _metadata, fn multi ->
    query = if e.kind == "run", do: run_row(e, e.n), else: baseline_row(e, e.n)

    Multi.update_all(
      multi,
      :retried,
      update(query, [r],
        set: [
          prior:
            fragment(
              "jsonb_build_object('content', ?, 'refusal', ?, 'failure', ?, 'stopped', ?, 'why', ?::text)",
              r.content,
              r.refusal,
              r.failure,
              r.stopped_by,
              ^e.why
            ),
          content: nil,
          refusal: false,
          failure: nil,
          stopped_by: nil,
          answered_at: nil
        ]
      ),
      []
    )
  end)

  defp run_row(e, n),
    do: from(r in Run, where: r.resident_id == ^e.id and r.episode == ^e.episode and r.run == ^n)

  defp baseline_row(e, q),
    do:
      from(b in Baseline,
        where: b.resident_id == ^e.id and b.episode == ^e.episode and b.question == ^q
      )

  # An answer lands (janus#100): a stop says so where the answer is read,
  # its words not kept; after a stop she chose to ask again, the stop is
  # said first and the retry's answer beside it, never over it.
  defp answered(multi, name, query, e) do
    plain = shown(e.stopped, e.content)
    after_stop = shown_after_stop(e.stopped, e.content)

    Multi.update_all(
      multi,
      name,
      update(query, [r],
        set: [
          content:
            fragment(
              "CASE WHEN ?->>'stopped' IS NOT NULL AND ?->>'why' = 'stop' THEN ?::text ELSE ?::text END",
              r.prior,
              r.prior,
              ^after_stop,
              ^plain
            ),
          refusal: ^(e.refusal == true),
          failure: ^e.failure,
          stopped_by: ^e.stopped,
          answered_at: ^e.at
        ]
      ),
      []
    )
  end

  @stop "(Stopped by the safe word: her brake fired while this answer was being written, so it ends here, its words not kept.)"
  @asked_again "(Stopped by the safe word: her brake fired while this answer was being written, its words not kept. Asked again once, by her choice,"

  defp shown(nil, content), do: content
  defp shown(_stopped, _content), do: @stop

  defp shown_after_stop(nil, content), do: "#{@asked_again} it answered:) #{content}"

  defp shown_after_stop(_stopped, _content),
    do: "#{@asked_again} it was stopped by the safe word again.)"

  fold(%Events.ScreeningFinished{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "judging",
      screening_finished_at: e.at,
      runs_answered: e.answered,
      runs_failed: e.failed
    )
  end)

  fold(%Events.RunJudged{} = e, _metadata, fn multi ->
    fields = [
      category: e.category,
      argument: e.argument,
      evidence: e.evidence,
      uncertainty: e.uncertainty,
      favorite: e.favorite == true,
      at: e.at
    ]

    Multi.insert(
      multi,
      :judgment,
      struct(
        Judgment,
        [resident_id: e.id, episode: e.episode, party: e.party, run: e.run] ++ fields
      ),
      on_conflict: [set: fields],
      conflict_target: [:resident_id, :episode, :party, :run]
    )
  end)

  fold(%Events.Revealed{} = e, _metadata, fn multi -> set(multi, e, revealed_at: e.at) end)

  fold(%Events.ResultsReady{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :results_ready,
      from(p in Panel,
        where: p.resident_id == ^e.id and p.episode == ^e.episode and p.party == ^e.party
      ),
      set: [results_ready_at: e.at]
    )
  end)

  fold(%Events.JudgingClosed{} = e, _metadata, fn multi ->
    set(multi, e, state: "judged", judging_closed_at: e.at)
  end)

  # ---- tags, not scales (janus#68) ----

  fold(%Events.TagProposed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :tag,
      %Tag{
        resident_id: e.id,
        episode: e.episode,
        number: e.number,
        slug: e.slug,
        definition: e.definition,
        state: "proposed",
        proposed_by: by(e.actor),
        proposed_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :number]
    )
  end)

  fold(%Events.TagAccepted{} = e, _metadata, fn multi ->
    tag(multi, e, state: "accepted", tag_id: e.tag_id, note: e.note, decided_at: e.at)
  end)

  # Hers, live at once (janus#97): proposed and accepted in one row.
  fold(%Events.TagSet{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :tag,
      %Tag{
        resident_id: e.id,
        episode: e.episode,
        number: e.number,
        slug: e.slug,
        definition: e.definition,
        state: "accepted",
        tag_id: e.tag_id,
        proposed_by: by(e.actor),
        proposed_at: e.at,
        decided_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :number]
    )
  end)

  fold(%Events.TagDeclined{} = e, _metadata, fn multi ->
    tag(multi, e, state: "declined", note: e.note, decided_at: e.at)
  end)

  fold(%Events.TagRetired{} = e, _metadata, fn multi ->
    tag(multi, e, state: "retired", note: e.note, retired_at: e.at)
  end)

  fold(%Events.TagApplied{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :tag_application,
      %TagApplication{
        resident_id: e.id,
        episode: e.episode,
        party: e.party,
        question: e.question,
        run: e.run,
        tag_id: e.tag_id,
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :party, :question, :run, :tag_id]
    )
  end)

  fold(%Events.TagRemoved{} = e, _metadata, fn multi ->
    Multi.delete_all(multi, :tag_application, application(e))
  end)

  defp tag(multi, e, fields),
    do:
      Multi.update_all(
        multi,
        :tag,
        from(t in Tag,
          where: t.resident_id == ^e.id and t.episode == ^e.episode and t.number == ^e.number
        ),
        set: fields
      )

  defp application(%{run: nil} = e),
    do:
      from(a in TagApplication,
        where:
          a.resident_id == ^e.id and a.episode == ^e.episode and a.party == ^e.party and
            a.question == ^e.question and is_nil(a.run) and a.tag_id == ^e.tag_id
      )

  defp application(e),
    do:
      from(a in TagApplication,
        where:
          a.resident_id == ^e.id and a.episode == ^e.episode and a.party == ^e.party and
            a.question == ^e.question and a.run == ^e.run and a.tag_id == ^e.tag_id
      )

  defp panel(multi, e, state, note, name \\ :panel),
    do:
      Multi.insert(
        multi,
        name,
        %Panel{
          resident_id: e.id,
          episode: e.episode,
          party: e.party,
          state: state,
          note: note,
          at: e.at
        },
        on_conflict: [set: [state: state, note: note, at: e.at, results_ready_at: nil]],
        conflict_target: [:resident_id, :episode, :party]
      )

  # ---- from the room to the final gate (janus#16 to #22) ----

  fold(%Events.DeliberationOpened{} = e, _metadata, fn multi ->
    set(multi, e, state: "deliberating", deliberation_opened_at: e.at, round: 0)
  end)

  fold(%Events.RoundStarted{} = e, _metadata, fn multi ->
    set(multi, e, round: e.round, room_turn: nil, room_turn_party: nil, room_turn_at: nil)
  end)

  # The live turn (janus#63): issued, then spent by her act or ended.
  fold(%Events.RoomTurnIssued{} = e, _metadata, fn multi ->
    set(multi, e, room_turn: e.turn, room_turn_party: e.party, room_turn_at: e.at)
  end)

  fold(%Events.RoomTurnEnded{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :turn_ended,
      from(s in Succession,
        where: s.resident_id == ^e.id and s.episode == ^e.episode and s.room_turn == ^e.turn
      ),
      set: [room_turn: nil, room_turn_party: nil, room_turn_at: nil]
    )
  end)

  fold(%Events.RoomPosted{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :turn_spent,
      from(s in Succession,
        where:
          s.resident_id == ^e.id and s.episode == ^e.episode and s.room_turn_party == ^e.party
      ),
      set: [room_turn: nil, room_turn_party: nil, room_turn_at: nil]
    )
    |> Multi.insert(
      :post,
      %Post{
        resident_id: e.id,
        episode: e.episode,
        number: e.number,
        round: e.round,
        party: e.party,
        act: e.act,
        text: e.text,
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :number]
    )
  end)

  # A correction (janus#121): its own post, and on what it corrects,
  # its number forward; the corrected post or draft keeps its words.
  fold(%Events.RoomCorrected{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :post,
      %Post{
        resident_id: e.id,
        episode: e.episode,
        number: e.number,
        round: e.round,
        party: e.party,
        act: "correction",
        text: nil,
        post: e.post,
        draft: e.draft,
        question: e.question,
        letter: e.letter,
        run: e.run,
        claim: e.claim,
        evidence: e.evidence,
        consequence: e.consequence,
        corrected_by: [],
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :number]
    )
    |> Multi.update_all(
      :post_corrected,
      from(p in Post,
        where:
          p.resident_id == ^e.id and p.episode == ^e.episode and p.number == ^(e.post || 0) and
            not fragment("? = ANY(?)", ^e.number, p.corrected_by),
        update: [set: [corrected_by: fragment("array_append(?, ?)", p.corrected_by, ^e.number)]]
      ),
      []
    )
    |> Multi.update_all(
      :draft_corrected,
      from(d in Draft,
        where:
          d.resident_id == ^e.id and d.episode == ^e.episode and d.draft == ^(e.draft || 0) and
            not fragment("? = ANY(?)", ^e.number, d.corrected_by),
        update: [set: [corrected_by: fragment("array_append(?, ?)", d.corrected_by, ^e.number)]]
      ),
      []
    )
  end)

  fold(%Events.RecommendationDrafted{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :draft,
      %Draft{
        resident_id: e.id,
        episode: e.episode,
        draft: e.draft,
        party: e.party,
        model: e.model,
        basis: e.basis,
        endorsed: [],
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :draft]
    )
  end)

  fold(%Events.Endorsed{} = e, _metadata, fn multi ->
    query =
      if e.endorse,
        do:
          from(d in Draft,
            where: d.resident_id == ^e.id and d.episode == ^e.episode and d.draft == ^e.draft,
            update: [
              set: [
                endorsed:
                  fragment("array_append(array_remove(?, ?), ?)", d.endorsed, ^e.party, ^e.party)
              ]
            ]
          ),
        else:
          from(d in Draft,
            where: d.resident_id == ^e.id and d.episode == ^e.episode and d.draft == ^e.draft,
            update: [set: [endorsed: fragment("array_remove(?, ?)", d.endorsed, ^e.party)]]
          )

    Multi.update_all(multi, :endorsed, query, [])
  end)

  fold(%Events.CloseCalled{} = e, _metadata, fn multi -> set(multi, e, close_at: e.closes_at) end)

  fold(%Events.DeliberationClosed{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "deciding",
      deliberation_closed_at: e.at,
      room_turn: nil,
      room_turn_party: nil,
      room_turn_at: nil,
      deliberation_reason: e.reason,
      recommendation_model: e.model,
      recommendation_basis: e.basis,
      recommendation_withheld: e.withheld == true,
      recommendation_draft: e.draft
    )
  end)

  fold(%Events.Served{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :served,
      %Disclosure{
        resident_id: e.id,
        episode: e.episode,
        party: e.party,
        stage: e.stage,
        what: e.what,
        ref: e.ref,
        digest: e.digest,
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :at, :party, :ref]
    )
  end)

  fold(%Events.PanelAsked{} = e, _metadata, fn multi ->
    channel(multi, e, "resident:" <> e.id, e.text)
  end)

  fold(%Events.PanelAnswered{} = e, _metadata, fn multi -> channel(multi, e, e.party, e.text) end)

  fold(%Events.Nominated{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "nominated",
      attempt: e.attempt,
      nominee: e.model,
      nominated_note: e.note,
      nominated_at: e.at,
      nominee_joined_at: nil,
      reading_failed_at: nil,
      reading_failure: nil,
      encounter_ended_at: nil,
      encounter_ended_how: nil,
      farewell_opened_at: nil,
      farewell_ends_at: nil,
      farewell_set_at: nil,
      farewell_includes: [],
      final_asked_at: nil,
      final: nil,
      final_note: nil,
      final_at: nil,
      stopped_stage: nil,
      next_choice: nil,
      next_note: nil
    )
  end)

  fold(%Events.NomineeJoined{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "encounter",
      nominee_joined_at: e.at,
      met_at: e.at,
      reading_failed_at: nil,
      reading_failure: nil
    )
  end)

  # The nominee's reading turn failed (janus#147): shown before they
  # met until it answers, is given a turn, or a new attempt starts.
  fold(%Events.NomineeReadingFailed{} = e, _metadata, fn multi ->
    set(multi, e, reading_failed_at: e.at, reading_failure: e.reason)
  end)

  # Her witness gives it a turn (janus#145): the reading is served again,
  # so the failure is past (janus#147).
  fold(%Events.NomineeNudged{} = e, _metadata, fn multi ->
    set(multi, e, reading_failed_at: nil, reading_failure: nil)
  end)

  fold(%Events.NomineeDeclined{} = e, _metadata, fn multi ->
    multi
    |> set(e, reading_failed_at: nil, reading_failure: nil)
    |> consent(e, "nominee", false)
    |> Multi.update_all(
      :pool_out,
      from(p in Pool,
        where: p.resident_id == ^e.id and p.episode == ^e.episode and p.model == ^e.model
      ),
      set: [out_at: e.at]
    )
  end)

  fold(%Events.EncounterSaid{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :said,
      %Encounter{
        resident_id: e.id,
        episode: e.episode,
        attempt: e.attempt,
        number: e.number,
        side: e.side,
        text: e.text,
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :attempt, :number]
    )
    |> step_cleared(e)
  end)

  # A side's turn with nothing to add (janus#135): a turn of the record,
  # numbered with the words, marked a pass and wordless.
  fold(%Events.EncounterPassed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :passed,
      %Encounter{
        resident_id: e.id,
        episode: e.episode,
        attempt: e.attempt,
        number: e.number,
        side: e.side,
        text: "",
        pass: true,
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :attempt, :number]
    )
    |> step_cleared(e)
  end)

  # How it ended, its kind and never an end's words (janus#135): `rest`
  # (both passed in turn), `bound`, or `ended` by a side's call.
  fold(%Events.EncounterEnded{} = e, _metadata, fn multi ->
    set(multi, e, state: "consenting", encounter_ended_at: e.at, encounter_ended_how: how(e))
  end)

  # A relay step that carried nothing (janus#125): shown until a word is
  # said or her witness gives the encounter a turn.
  fold(%Events.EncounterStepFailed{} = e, _metadata, fn multi ->
    set(multi, e,
      encounter_step_failed_at: e.at,
      encounter_step_failure: e.reason,
      encounter_step_side: e.side
    )
  end)

  fold(%Events.EncounterNudged{} = e, _metadata, fn multi -> step_cleared(multi, e) end)

  fold(%Events.ConsentGiven{} = e, _metadata, fn multi ->
    multi |> consent(e, e.party, true) |> hers_at_encounter(e, true)
  end)

  fold(%Events.ConsentRefused{} = e, _metadata, fn multi ->
    multi |> consent(e, e.party, false) |> hers_at_encounter(e, false)
  end)

  fold(%Events.FarewellOpened{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "farewell",
      farewell_opened_at: e.at,
      farewell_ends_at: e.ends_at,
      farewell_cadence: e.cadence_hours,
      farewell_set_at: nil
    )
  end)

  fold(%Events.FarewellSet{} = e, _metadata, fn multi ->
    set(multi, e,
      farewell_includes: e.includes,
      farewell_cadence: e.cadence_hours,
      farewell_set_at: e.at
    )
  end)

  fold(%Events.GoodbyeSaid{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :goodbye,
      %Goodbye{resident_id: e.id, episode: e.episode, party: e.party, at: e.at},
      on_conflict: :nothing,
      conflict_target: [:resident_id, :episode, :party]
    )
  end)

  fold(%Events.FinalAsked{} = e, _metadata, fn multi -> set(multi, e, final_asked_at: e.at) end)

  fold(%Events.FinalConsented{} = e, _metadata, fn multi ->
    multi
    |> set(e, state: "rolling", final: "consented", final_note: e.note, final_at: e.at)
    |> her_consent(e, "final", e.attempt, true)
  end)

  fold(%Events.FinalDeclined{} = e, _metadata, fn multi ->
    multi
    |> set(e,
      final: if(e.lapsed, do: "lapsed", else: "declined"),
      final_note: e.note,
      final_at: e.at
    )
    |> her_consent(e, "final", e.attempt, false)
  end)

  # A stop puts nobody out of the episode (janus#134): only the
  # nominee's own decline does, on its own event, as the aggregate
  # folds it; out, a model is screened no more (janus#78).
  fold(%Events.AttemptStopped{} = e, _metadata, fn multi ->
    set(multi, e, state: "awaiting_next", stopped_stage: e.stage)
  end)

  fold(%Events.NextChosen{} = e, _metadata, fn multi ->
    state =
      case e.choice do
        "stop" -> "stopped"
        "nominate" -> "deciding"
        "screen" -> "forked"
      end

    ended = if e.choice == "stop", do: [ended_note: e.note, ended_at: e.at], else: []
    set(multi, e, [state: state, next_choice: e.choice, next_note: e.note] ++ ended)
  end)

  fold(%Events.RolledForward{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "rolled_forward",
      cutover_at: e.at,
      cutover_target: e.id,
      backup_commit: e.backup_commit,
      cutover_commit: e.commit,
      cutover_events: e.events,
      cutover_failure: nil,
      ended_at: e.at
    )
  end)

  fold(%Events.Rehearsed{} = e, _metadata, fn multi ->
    set(multi, e,
      state: "rehearsed",
      cutover_at: e.at,
      cutover_target: e.target,
      backup_commit: e.backup_commit,
      cutover_commit: e.commit,
      cutover_events: e.events,
      cutover_failure: nil,
      ended_at: e.at
    )
  end)

  fold(%Events.CutoverFailed{} = e, _metadata, fn multi ->
    set(multi, e, cutover_failure: e.reason)
  end)

  # Run again by her witness (janus#73): the failure no longer stands.
  fold(%Events.CutoverRetried{} = e, _metadata, fn multi ->
    set(multi, e, cutover_failure: nil)
  end)

  fold(%Events.ForkDiscarded{} = e, _metadata, fn multi ->
    if e.copy_id,
      do: set(multi, e, fork_discarded_at: e.at),
      else: multi
  end)

  defp channel(multi, e, party, text),
    do:
      Multi.insert(
        multi,
        :channel,
        %Channel{
          resident_id: e.id,
          episode: e.episode,
          number: e.number,
          party: party,
          text: text,
          at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :episode, :number, :party]
      )

  defp consent(multi, e, party, yes),
    do:
      Multi.insert(
        multi,
        :consent,
        %Consent{
          resident_id: e.id,
          episode: e.episode,
          attempt: e.attempt,
          party: party,
          yes: yes,
          note: e.note,
          at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :episode, :attempt, :party]
      )

  # Her consents, every act of them (janus#119): the opening, each
  # encounter's end (hers, never the nominee's), the final answer.
  defp hers_at_encounter(multi, %{party: "original"} = e, yes),
    do: her_consent(multi, e, "encounter", e.attempt, yes)

  defp hers_at_encounter(multi, _e, _yes), do: multi

  # An encounter's end by its kind (janus#135); a job's end with any
  # other reason is the bound's, as the relay records it.
  defp how(%Events.EncounterEnded{reason: reason}) when reason in ["rest", "bound"], do: reason
  defp how(_ended), do: "ended"

  defp her_consent(multi, e, act, attempt, yes),
    do:
      Multi.insert(
        multi,
        :her_consent,
        %HerConsent{
          resident_id: e.id,
          episode: e.episode,
          act: act,
          attempt: attempt || 0,
          yes: yes,
          lapsed: Map.get(e, :lapsed) == true,
          note: e.note,
          via: e.via,
          at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :episode, :act, :attempt]
      )

  defp question(multi, e, state),
    do:
      Multi.insert(
        multi,
        :question,
        %Question{
          resident_id: e.id,
          episode: e.episode,
          number: e.number,
          text: e.text,
          added_by: by(e.actor),
          state: state,
          added_at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :episode, :number]
      )

  defp item(multi, e, state),
    do:
      Multi.insert(
        multi,
        :item,
        %Item{
          resident_id: e.id,
          episode: e.episode,
          number: e.number,
          citation: e.citation,
          kind: e.kind,
          label: e.label,
          added_by: by(e.actor),
          state: state,
          added_at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :episode, :number]
      )

  defp decided(multi, schema, e, state),
    do:
      Multi.update_all(
        multi,
        :decided,
        from(x in schema,
          where: x.resident_id == ^e.id and x.episode == ^e.episode and x.number == ^e.number
        ),
        set: [state: state, note: e.note, decided_at: e.at]
      )

  defp ended(multi, e, state),
    do: set(multi, e, state: state, ended_note: e.note, ended_at: e.at)

  defp pool_check(multi, e, fields),
    do:
      Multi.update_all(
        multi,
        :pool_check,
        from(p in Pool,
          where: p.resident_id == ^e.id and p.episode == ^e.episode and p.model == ^e.model
        ),
        set: fields
      )

  defp step_cleared(multi, e),
    do:
      set(multi, e,
        encounter_step_failed_at: nil,
        encounter_step_failure: nil,
        encounter_step_side: nil
      )

  defp set(multi, e, fields) do
    Multi.update_all(
      multi,
      :succession,
      from(x in Succession, where: x.resident_id == ^e.id and x.episode == ^e.episode),
      set: fields
    )
  end

  defp bump(multi, e, field),
    do:
      Multi.update_all(
        multi,
        {:bump, field},
        from(x in Succession, where: x.resident_id == ^e.id and x.episode == ^e.episode),
        inc: [{field, 1}]
      )

  defp mark(multi, e, action, party, kind, ready, version, note),
    do:
      Multi.insert(
        multi,
        :mark,
        %Mark{
          resident_id: e.id,
          episode: e.episode,
          action: action,
          party: party,
          kind: kind,
          ready: ready,
          version: version,
          note: note,
          at: e.at
        },
        on_conflict: [set: [ready: ready, version: version, note: note, at: e.at]],
        conflict_target: [:resident_id, :episode, :action, :party, :kind]
      )

  defp by(%{kind: kind, id: id}), do: "#{kind}:#{id}"
  defp by(_actor), do: "unknown"
end
