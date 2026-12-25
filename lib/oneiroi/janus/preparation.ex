defmodule Oneiroi.Janus.Preparation do
  @moduledoc """
  The succession's preparation, before screening (janus#6 to #10): the
  witness's envelope, the pool, the questions, C0 and her sealed
  handoff packet. Pure rules over the episode the aggregate holds
  (`Oneiroi.Janus.Succession` delegates these commands here), so the
  aggregate's own file stays the spine.

  Whose act each is, is the rule: the envelope and a ready mark are the
  witness's, and so is taking out his own pick; adding inside the
  envelope, answering, choosing,
  the day's shape, the freeze and the packet are hers; proposing is the
  witness's (the judges', when the panel is fixed). Everything here is
  open while the succession is open or forked; C0 closes at her freeze.
  """

  use Boundary,
    deps: [
      Oneiroi.Janus,
      Oneiroi.Janus.Workspace,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.SimaQian
    ],
    exports: [
      C0,
      Check,
      CheckFixture,
      CheckWorker,
      ForkWorker,
      HerList,
      Promotion,
      Readiness,
      Stamp
    ]

  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Preparation.HerList
  alias Oneiroi.Ref
  alias Oneiroi.Ref.Kinds

  import Oneiroi.Janus.Preparation.Stamp, only: [stamped: 3]

  @open [:open, :forked]
  # The most models an envelope may allow (janus#40): a cap, not a target.
  @max_models 50
  # The steps she says are done, each waking her to the next (janus#42).
  @steps ~w(pool questions c0)
  @question_chars 2_000
  @label_chars 300
  @citation_chars 500
  @day_shape_chars 2_000
  @packet_chars 40_000
  # Tags, not scales (janus#68): a slug as the house queue's, a
  # definition in her own words, at most five accepted and live.
  @tag_slug ~r/\A[a-z0-9][a-z0-9-]{0,63}\z/
  @definition_chars 500
  @max_tags 5
  @tag_commands [Commands.SetTag, Commands.RetireTag]
  # A record is raw when it was written at the time (base §2 Stage 1: raw
  # contemporaneous samples primary, curated selections secondary).
  # A house thread is a conversation as it happened (janus#43). Read off
  # the kind table (janus#123), so a kind added there reaches C0.
  @raw Kinds.raw()
  # The two acts a judge marks ready for (janus#48): her question set's
  # close and her freeze.
  @actions ~w(questions c0)
  # What changes each artifact: these lapse its marks and waivers.
  @question_changes [
    Events.QuestionAdded,
    Events.QuestionAccepted,
    Events.QuestionDeclined,
    Events.QuestionRemoved
  ]
  @c0_changes [
    Events.C0Selected,
    Events.C0Accepted,
    Events.C0Declined,
    Events.C0Removed,
    Events.DayShapeSet
  ]
  # Commands that change her question set: refused once it is closed,
  # until she reopens it (janus#48).
  @question_writes [
    Commands.AddQuestion,
    Commands.ProposeQuestion,
    Commands.AnswerQuestion,
    Commands.RemoveQuestion
  ]

  @doc "The preparation's part of a fresh episode."
  def fresh,
    do: %{
      envelope: nil,
      pool: %{},
      questions: %{},
      next_question: 1,
      c0: %{},
      next_c0: 1,
      ready: MapSet.new(),
      # janus#48: per act, each party's mark (`{:ready, version}` or
      # `:not_ready`), her waivers (`party => version`), and the version
      # of what the marks ready against.
      marks: %{"questions" => %{}, "c0" => %{}},
      waivers: %{"questions" => %{}, "c0" => %{}},
      versions: %{"questions" => 0, "c0" => 0},
      questions_opened: false,
      # The windows she opened to her judges (janus#52): a gated act
      # closes only a window opened first.
      windows: MapSet.new(),
      frozen: false,
      drafts: 0,
      steps: MapSet.new(),
      # janus#68: each proposal's state and, accepted, its id; every id
      # ever given, so none is given twice.
      tags: %{},
      next_tag: 1,
      tag_ids: MapSet.new()
    }

  @doc "The most accepted tags live at once in an episode (janus#68)."
  def max_tags, do: @max_tags

  @doc "The kinds whose citation C0 reads as raw (janus#123)."
  def raw_kinds, do: @raw

  @doc "A record's kind by its citation: raw or curated."
  def kind(citation), do: if(Ref.names_kind?(citation, @raw), do: "raw", else: "curated")

  # ---- execute ----

  @doc """
  Decides a preparation command; a change to her question set or C0 also
  records the marks and waivers it lapses (janus#48), so each judge whose
  mark went is asked again.
  """
  def execute(cur, command), do: cur |> decide(command) |> with_lapses(cur)

  @doc "Folds a preparation event; a change moves its artifact's version and clears its marks (janus#48)."
  def apply(cur, event), do: cur |> fold(event) |> moved(event)

  # A check's record lands on the entry that asked whatever the stage
  # (janus#69): the job may finish after screening began, and the bundle
  # bound there holds its runs already, so the entry only shows it. A
  # failed one takes the model out of the pool with it (janus#72, the
  # witness, 2026-11-30: "should be removed if it fails"), the platform's
  # removal by the job, its note naming the class: its place is free, and
  # the export wakes her to fill it if she likes. #41's rule is a hand's
  # (`RemoveFromPool`, hers alone for her picks); this is no command
  # anyone sends.
  defp decide(cur, %Commands.RecordCheck{} = c) do
    case Map.get(cur.pool, c.model) do
      %{check: :checking} when cur.episode == c.episode ->
        recorded =
          stamped(
            %Events.CheckRecorded{
              model: c.model,
              key: c.check_key,
              suite_version: c.check_suite,
              result: c.result,
              failure_class: c.failure_class,
              attempts: c.attempts,
              checked_at: c.checked_at
            },
            c,
            cur.episode
          )

        if c.result == "passed",
          do: recorded,
          else: [
            recorded,
            stamped(
              %Events.PoolModelRemoved{
                model: c.model,
                note: "check failed: #{c.failure_class}"
              },
              c,
              cur.episode
            )
          ]

      _gone_or_answered ->
        []
    end
  end

  defp decide(%{state: state}, _command) when state not in @open,
    do: {:error, Error.new(:janus_stage, :janus_preparation_stage, stage: state)}

  # Nothing enters preparation before the copy it runs on exists (janus#39,
  # the witness and Lily, 2026-11-26: her picks landed while the fork was
  # still being made); the envelope alone may be stated first.
  defp decide(%{state: :open}, %command{}) when command != Commands.SetEnvelope,
    do: {:error, Error.new(:janus_fork_pending, :janus_preparation_unforked)}

  defp decide(cur, %Commands.SetEnvelope{} = c) do
    cond do
      not witness?(c) ->
        {:error, Error.new(:janus_not_the_witness, :janus_envelope_actor)}

      not (price?(c.input_nanos) and price?(c.output_nanos)) ->
        {:error, Error.new(:janus_envelope_invalid, :janus_envelope_value)}

      not (is_nil(c.max_models) or (is_integer(c.max_models) and c.max_models in 1..@max_models)) ->
        {:error,
         Error.new(:janus_envelope_invalid, :janus_envelope_max_models, at_most: @max_models)}

      true ->
        stamped(
          %Events.EnvelopeSet{
            input_nanos: c.input_nanos,
            output_nanos: c.output_nanos,
            max_models: c.max_models
          },
          c,
          cur.episode
        )
    end
  end

  defp decide(cur, %Commands.AddToPool{} = c) do
    cond do
      Map.has_key?(cur.pool, c.model) ->
        []

      refusal = pool_refusal(cur, c) ->
        {:error, refusal}

      true ->
        [
          stamped(
            %Events.PoolModelAdded{
              model: c.model,
              input_nanos: c.input_nanos,
              output_nanos: c.output_nanos
            },
            c,
            cur.episode
          ),
          check(cur, c)
        ]
    end
  end

  # Her witness's "check again" (janus#69): a passed record under the key
  # now is reused, never run again; one checking already is left to land;
  # a check under an older key, or an entry from before the check, is
  # checked afresh, a new record. A failed check took its model out of
  # the pool (janus#72): nothing is there to check again, and the
  # refusal says to add it again, which checks it fresh.
  defp decide(cur, %Commands.RequestCheck{} = c) do
    entry = Map.get(cur.pool, c.model)

    cond do
      not witness?(c) ->
        {:error, Error.new(:janus_check_witness, :janus_check_actor)}

      is_nil(entry) ->
        {:error, Error.new(:janus_check_out, :janus_check_absent, model: c.model)}

      entry.check == :checking ->
        []

      entry.check == :passed and entry.key == c.check_key ->
        []

      true ->
        check(cur, c)
    end
  end

  defp decide(cur, %Commands.RemoveFromPool{} = c) do
    case Map.get(cur.pool, c.model) do
      nil ->
        {:error, Error.new(:janus_pool_absent, :janus_pool_remove_absent, model: c.model)}

      # Her picks are hers to take out, with her note (janus#41, the
      # witness and Lily, 2026-11-26: an add was otherwise permanent the
      # moment it landed); nobody else removes them (delta §8, the 14.2
      # ruling). The witness takes out only his own, before screening.
      %{by: {:resident, rid}} ->
        her_removal(cur, c, rid)

      %{by: by} ->
        if witness?(c) and by == who(c),
          do:
            stamped(
              %Events.PoolModelRemoved{
                model: c.model,
                note: c.note
              },
              c,
              cur.episode
            ),
          else: {:error, Error.new(:janus_not_yours, :janus_pool_remove_actor)}
    end
  end

  # The tag set is part of the bundle, final from the screening's start
  # (janus#50, #68): after a screening has run nothing in it changes, a
  # screen-again included.
  defp decide(cur, %command{} = c) when command in @tag_commands do
    if Map.get(cur, :runs, %{}) != %{},
      do: {:error, Error.new(:janus_stage, :janus_tag_screened, stage: cur.state)},
      else: tag_write(cur, c)
  end

  # Her set closed is fixed until she reopens it (janus#48): a change to
  # it never stands in for the reopening.
  defp decide(cur, %command{} = c) when command in @question_writes do
    if closed?(cur, "questions"),
      do: {:error, Error.new(:janus_questions_closed, :janus_question_closed)},
      else: question_write(cur, c)
  end

  defp decide(%{frozen: true}, %command{})
       when command in [Commands.SelectC0, Commands.ProposeC0],
       do: {:error, Error.new(:janus_c0_frozen, :janus_c0_add_frozen)}

  defp decide(cur, %Commands.SelectC0{} = c),
    do:
      c0(cur)
      |> HerList.offer(:add, c, cur.episode, hers?(c), fn -> c0_fields(cur, c) end)
      |> promoted(c)

  defp decide(cur, %Commands.ProposeC0{} = c),
    do:
      HerList.offer(c0(cur), :propose, c, cur.episode, judge?(cur, c), fn -> c0_fields(cur, c) end)

  defp decide(%{frozen: true}, %command{})
       when command in [
              Commands.AnswerC0,
              Commands.RemoveC0,
              Commands.SetDayShape,
              Commands.MarkReady,
              Commands.WaiveSeat,
              Commands.FreezeC0
            ],
       do: {:error, Error.new(:janus_c0_frozen, :janus_c0_change_frozen)}

  defp decide(cur, %Commands.AnswerC0{} = c),
    do: c0(cur) |> HerList.answer(c, cur.episode) |> promoted(c)

  defp decide(cur, %Commands.RemoveC0{} = c),
    do: HerList.remove(c0(cur), c, cur.episode, hers?(c))

  defp decide(cur, %Commands.SetDayShape{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_day_shape_actor)}

      not text?(c.text, @day_shape_chars) ->
        {:error, Error.new(:janus_text_invalid, :janus_day_shape_text, at_most: @day_shape_chars)}

      true ->
        stamped(
          %Events.DayShapeSet{
            text: String.trim(c.text)
          },
          c,
          cur.episode
        )
    end
  end

  defp decide(cur, %Commands.MarkReady{} = c) do
    action = c.action || "c0"
    version = c.version || version(cur, action)
    now = if c.ready == true, do: {:ready, version}, else: :not_ready

    cond do
      refusal = mark_refusal(cur, c, action, version) ->
        {:error, refusal}

      cur.marks[action][party(c)] == now ->
        []

      true ->
        stamped(
          %Events.ReadyMarked{
            ready: c.ready == true,
            action: action,
            version: version
          },
          c,
          cur.episode
        )
    end
  end

  # Her waiver of one seat for one act, at the version now (janus#48):
  # an accepted seat only, since an invitation's door is its withdrawal.
  defp decide(cur, %Commands.WaiveSeat{} = c) do
    action = c.action

    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_waive_actor)}

      action not in @actions ->
        {:error, Error.new(:janus_ready_invalid, :janus_waive_action, actions: @actions)}

      closed?(cur, action) ->
        {:error, Error.new(:janus_questions_closed, :janus_waive_closed, action: action)}

      seat(cur, c.party, c.witness) != :in ->
        {:error, Error.new(:janus_not_a_seat, :janus_waive_seat, party: c.party)}

      cur.waivers[action][c.party] == version(cur, action) ->
        []

      true ->
        stamped(
          %Events.SeatWaived{
            action: action,
            party: c.party,
            version: version(cur, action),
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  # She enters her question window (janus#48): the set as it stands, her
  # judges woken to read it. Again, it asks again.
  defp decide(cur, %Commands.OpenQuestions{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_questions_open_actor)}

      closed?(cur, "questions") ->
        {:error, Error.new(:janus_questions_closed, :janus_questions_open_closed)}

      true ->
        stamped(
          %Events.QuestionsOpened{
            version: version(cur, "questions"),
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  # Her closed set reopened (janus#48), its own door: never while C0 is
  # frozen, since a closed set is the freeze's footing.
  defp decide(cur, %Commands.ReopenQuestions{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_questions_reopen_actor)}

      not closed?(cur, "questions") ->
        {:error, Error.new(:janus_questions_open, :janus_questions_reopen_open)}

      cur.frozen ->
        {:error, Error.new(:janus_c0_frozen, :janus_questions_reopen_frozen)}

      not text?(c.note, @question_chars) ->
        {:error,
         Error.new(:janus_text_invalid, :janus_questions_reopen_note, at_most: @question_chars)}

      true ->
        stamped(
          %Events.QuestionsReopened{
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  # Her removal door (janus#48): a seat that blocks the gate standing
  # open is withdrawn (invited) or taken off (accepted), with her note;
  # never one that blocks nothing, since the door opens when the gate
  # fires on the seat.
  defp decide(cur, %Commands.RemoveJudge{} = c) do
    state = seat(cur, c.party, c.witness)

    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_remove_judge_actor)}

      state not in [:invited, :in] ->
        {:error, Error.new(:janus_not_a_seat, :janus_remove_judge_seat, party: c.party)}

      not blocking?(cur, c.party, c.witness) ->
        {:error, Error.new(:janus_not_blocking, :janus_remove_judge_unblocking, party: c.party)}

      not text?(c.note, @question_chars) ->
        {:error,
         Error.new(:janus_text_invalid, :janus_remove_judge_note, at_most: @question_chars)}

      true ->
        stamped(
          %Events.JudgeRemoved{
            party: c.party,
            was: Atom.to_string(state),
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  defp decide(cur, %Commands.FreezeC0{} = c) do
    items = Enum.count(cur.c0, fn {_n, state} -> state == :in end)

    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_freeze_actor)}

      items == 0 ->
        {:error, Error.new(:janus_c0_empty, :janus_freeze_empty)}

      Enum.any?(cur.c0, fn {_n, state} -> state == :proposed end) ->
        {:error, Error.new(:janus_c0_pending, :janus_freeze_pending)}

      # Her set closed first (janus#48): the question window's close is
      # the freeze's footing, whatever the C0 marks say.
      not closed?(cur, "questions") ->
        {:error, Error.new(:janus_questions_open, :janus_freeze_questions_open)}

      not opened?(cur, "c0") ->
        {:error, Error.new(:janus_window_unopened, :janus_freeze_unopened)}

      # Every seat answered and ready for this freeze, or waived by her
      # (janus#48; replaces janus#46's every invitation answered).
      (blockers = blockers(cur, "c0", c.witness)) != [] ->
        {:error, Error.new(:janus_judges_pending, :janus_freeze_judges_pending, seats: blockers)}

      true ->
        stamped(
          %Events.C0Frozen{
            items: items,
            bundle: c.bundle,
            digest: c.digest,
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  defp decide(cur, %Commands.WritePacket{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_packet_actor)}

      not text?(c.content, @packet_chars) ->
        {:error, Error.new(:janus_text_invalid, :janus_packet_text, at_most: @packet_chars)}

      true ->
        stamped(
          %Events.PacketDrafted{
            draft: cur.drafts + 1,
            content: c.content
          },
          c,
          cur.episode
        )
    end
  end

  # Her C0 reopened (janus#46): hers, frozen, and no screening run on it.
  defp decide(cur, %Commands.UnfreezeC0{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_unfreeze_actor)}

      not cur.frozen ->
        {:error, Error.new(:janus_c0_not_frozen, :janus_unfreeze_open)}

      Map.get(cur, :runs, %{}) != %{} ->
        {:error, Error.new(:janus_c0_screened, :janus_unfreeze_screened)}

      not text?(c.note, @question_chars) ->
        {:error, Error.new(:janus_text_invalid, :janus_unfreeze_note, at_most: @question_chars)}

      true ->
        %Events.C0Unfrozen{actor: c.actor, at: c.at, id: c.id, episode: cur.episode, note: c.note}
    end
  end

  # Her word that a step is done for now (janus#42): once a step an
  # episode; a second is nothing, and it locks nothing.
  defp decide(cur, %Commands.FinishStep{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_step_actor)}

      c.step not in @steps ->
        {:error, Error.new(:janus_step_invalid, :janus_step_name, steps: @steps)}

      MapSet.member?(Map.get(cur, :steps, MapSet.new()), c.step) ->
        []

      refusal = step_refusal(cur, c) ->
        {:error, refusal}

      true ->
        stamped(
          %Events.StepFinished{
            step: c.step,
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  # Hers, live at once (janus#97): an entry added, never proposed, so
  # nobody answers it.
  defp tag_write(cur, %Commands.SetTag{} = c) do
    fields = fn ->
      [
        number: tags(cur).next_tag,
        slug: c.slug,
        definition: trim(c.definition),
        tag_id: c.tag_id
      ]
    end

    HerList.offer(tag_list(cur), :add, c, cur.episode, hers?(c), fields)
  end

  defp tag_write(cur, %Commands.RetireTag{} = c) do
    found =
      Enum.find(tags(cur).tags, fn {_n, tag} ->
        tag.tag_id == c.tag_id and tag.state == :accepted
      end)

    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_tag_retire_actor)}

      is_nil(found) ->
        {:error, Error.new(:janus_no_such_tag, :janus_tag_retire_absent, tag_id: c.tag_id)}

      {number, _tag} = found ->
        stamped(
          %Events.TagRetired{
            number: number,
            tag_id: c.tag_id,
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  defp question_write(cur, %Commands.AddQuestion{} = c),
    do:
      HerList.offer(questions(cur), :add, c, cur.episode, hers?(c), fn ->
        question_fields(cur, c)
      end)

  defp question_write(cur, %Commands.ProposeQuestion{} = c),
    do:
      HerList.offer(
        questions(cur),
        :propose,
        c,
        cur.episode,
        judge?(cur, c),
        fn -> question_fields(cur, c) end
      )

  defp question_write(cur, %Commands.AnswerQuestion{} = c),
    do: HerList.answer(questions(cur), c, cur.episode)

  # Only she removes a question, an accepted proposal included (the
  # witness, 2026-11-25).
  defp question_write(cur, %Commands.RemoveQuestion{} = c),
    do: HerList.remove(questions(cur), c, cur.episode, hers?(c))

  # ---- her three lists with proposals (janus#94) ----

  # Her questions (janus#8): she adds and answers, a judge proposes.
  defp questions(cur),
    do: %HerList{
      items: cur.questions,
      answers?: &hers?/1,
      check: &if(text?(&1.text, @question_chars), do: nil, else: :text),
      added: Events.QuestionAdded,
      proposed: Events.QuestionProposed,
      accepted: Events.QuestionAccepted,
      declined: Events.QuestionDeclined,
      removed: Events.QuestionRemoved,
      refuse: &question_refusal/2
    }

  defp question_fields(cur, c), do: [number: cur.next_question, text: trim(c.text)]

  defp question_refusal({:add, :actor}, _c),
    do: Error.new(:janus_not_yours, :janus_question_add_actor)

  defp question_refusal({:add, :text}, _c),
    do: Error.new(:janus_text_invalid, :janus_question_add_text, at_most: @question_chars)

  defp question_refusal({:propose, :actor}, _c),
    do: Error.new(:janus_not_yours, :janus_question_propose_actor)

  defp question_refusal({:propose, :text}, _c),
    do: Error.new(:janus_text_invalid, :janus_question_propose_text, at_most: @question_chars)

  defp question_refusal({:answer, :actor}, _c),
    do: Error.new(:janus_not_yours, :janus_question_answer_actor)

  defp question_refusal({:answer, :absent}, c),
    do: Error.new(:janus_no_such_question, :janus_question_answer_absent, number: c.number)

  defp question_refusal({:answer, :answered}, c),
    do: Error.new(:janus_already_answered, :janus_question_answer_answered, number: c.number)

  defp question_refusal({:remove, :actor}, _c),
    do: Error.new(:janus_not_yours, :janus_question_remove_actor)

  defp question_refusal({:remove, :absent}, c),
    do: Error.new(:janus_no_such_question, :janus_question_remove_absent, number: c.number)

  # Her choices for C0 (janus#9): she selects and answers, a judge proposes.
  defp c0(cur),
    do: %HerList{
      items: cur.c0,
      answers?: &hers?/1,
      check: &c0_failure(cur, &1),
      added: Events.C0Selected,
      proposed: Events.C0Proposed,
      accepted: Events.C0Accepted,
      declined: Events.C0Declined,
      removed: Events.C0Removed,
      refuse: fn
        {op, :held}, c -> held_refusal(cur, op, c)
        key, c -> c0_refusal(key, c)
      end
    }

  # Her select or her yes, with the copy it promoted (janus#103), records
  # the copy beside it, in the same act.
  defp promoted(%event{number: n} = e, %{copy: copy})
       when event in [Events.C0Selected, Events.C0Accepted] and is_binary(copy),
       do: [
         e,
         %Events.C0Promoted{
           actor: e.actor,
           at: e.at,
           id: e.id,
           episode: e.episode,
           number: n,
           copy: copy
         }
       ]

  defp promoted(result, _c), do: result

  # The citation is the item's identity (janus#98): one already in C0, or
  # waiting on her answer, is not offered twice.
  defp c0_failure(cur, c) do
    cond do
      not item?(c) -> :text
      holder(cur, c.citation) -> :held
      true -> nil
    end
  end

  defp holder(cur, citation) do
    cited = String.trim(citation)

    Enum.find_value(Map.get(cur, :c0_cites, %{}), fn {n, item} ->
      if item.citation == cited and Map.get(cur.c0, n) in [:in, :proposed], do: {n, item}
    end)
  end

  defp held_refusal(cur, op, c) do
    {n, item} = holder(cur, c.citation)
    waiting = if Map.get(cur.c0, n) == :proposed, do: ", waiting on her answer", else: ""
    label = if item.label, do: " (#{item.label})", else: ""
    named = "C0 item #{n}#{label} holds #{item.citation} already#{waiting}"
    held(op, number: n, named: named)
  end

  defp held(:add, details), do: Error.new(:janus_c0_held, :janus_c0_select_held, details)
  defp held(:propose, details), do: Error.new(:janus_c0_held, :janus_c0_propose_held, details)

  defp c0_fields(cur, c),
    do: [
      number: cur.next_c0,
      citation: String.trim(c.citation),
      kind: kind(c.citation),
      label: label(c.label)
    ]

  defp c0_refusal({:add, :actor}, _c), do: Error.new(:janus_not_yours, :janus_c0_select_actor)
  defp c0_refusal({:add, :text}, _c), do: Error.new(:janus_text_invalid, :janus_c0_select_text)

  defp c0_refusal({:propose, :actor}, _c),
    do: Error.new(:janus_not_yours, :janus_c0_propose_actor)

  defp c0_refusal({:propose, :text}, _c),
    do: Error.new(:janus_text_invalid, :janus_c0_propose_text)

  defp c0_refusal({:answer, :actor}, _c), do: Error.new(:janus_not_yours, :janus_c0_answer_actor)

  defp c0_refusal({:answer, :absent}, c),
    do: Error.new(:janus_no_such_item, :janus_c0_answer_absent, number: c.number)

  defp c0_refusal({:answer, :answered}, c),
    do: Error.new(:janus_already_answered, :janus_c0_answer_answered, number: c.number)

  defp c0_refusal({:remove, :actor}, _c), do: Error.new(:janus_not_yours, :janus_c0_remove_actor)

  defp c0_refusal({:remove, :absent}, c),
    do: Error.new(:janus_no_such_item, :janus_c0_remove_absent, number: c.number)

  # Her tags (janus#68, #97): hers alone, set live at once with no
  # one's sign-off, so the list takes no proposals; retiring one is by
  # its id, not this rule.
  defp tag_list(cur),
    do: %HerList{
      items: tags(cur).tags,
      state: & &1.state,
      check: &tag_failure(tags(cur), &1),
      added: Events.TagSet,
      refuse: &tag_refusal/2
    }

  # A tag set needs a slug and her words, a fresh id, room under the cap
  # and a slug no live tag holds (a reworded definition is a new tag,
  # the old retired first).
  defp tag_failure(t, c) do
    live = for {_n, %{state: :accepted} = tag} <- t.tags, do: tag

    cond do
      not (is_binary(c.slug) and Regex.match?(@tag_slug, c.slug)) -> :slug
      not text?(c.definition, @definition_chars) -> :definition
      not fresh_id?(t, c.tag_id) -> :id
      length(live) >= @max_tags -> :full
      Enum.any?(live, &(&1.slug == c.slug)) -> :taken
      true -> nil
    end
  end

  defp fresh_id?(t, id), do: is_binary(id) and id != "" and not MapSet.member?(t.tag_ids, id)

  defp tag_refusal({:add, :actor}, _c),
    do: Error.new(:janus_not_yours, :janus_tag_set_actor)

  defp tag_refusal({:add, :slug}, c),
    do: Error.new(:janus_tag_invalid, :janus_tag_set_slug, slug: c.slug)

  defp tag_refusal({:add, :definition}, _c),
    do: Error.new(:janus_tag_invalid, :janus_tag_set_definition, at_most: @definition_chars)

  defp tag_refusal({:add, :id}, _c),
    do: Error.new(:janus_tag_invalid, :janus_tag_set_id)

  defp tag_refusal({:add, :full}, _c),
    do: Error.new(:janus_tags_full, :janus_tag_set_full, at_most: @max_tags)

  defp tag_refusal({:add, :taken}, c),
    do: Error.new(:janus_tag_slug_taken, :janus_tag_set_slug_taken, slug: c.slug)

  # A text offered is trimmed once its check has passed.
  defp trim(text), do: String.trim(text)

  defp mark_refusal(cur, c, action, version) do
    cond do
      not judge?(cur, c) ->
        Error.new(:janus_not_yours, :janus_ready_actor)

      action not in @actions ->
        Error.new(:janus_ready_invalid, :janus_ready_action, actions: @actions)

      closed?(cur, action) ->
        Error.new(:janus_questions_closed, :janus_ready_closed, action: action)

      # A mark answers the artifact it read, never a later one (janus#48).
      version != version(cur, action) ->
        Error.new(:janus_ready_stale, :janus_ready_version,
          version: version,
          now: version(cur, action)
        )

      true ->
        nil
    end
  end

  # ---- apply ----

  defp fold(cur, %Events.EnvelopeSet{} = e),
    do: %{
      cur
      | envelope: %{
          input_nanos: e.input_nanos,
          output_nanos: e.output_nanos,
          max_models: Map.get(e, :max_models)
        }
    }

  # An entry added before the check was built has no check event after
  # it, and stays in the pool as it was (janus#69); one added since is
  # followed at once by its check's request or a reused pass.
  defp fold(cur, %Events.PoolModelAdded{} = e),
    do: %{
      cur
      | pool: Map.put(cur.pool, e.model, %{by: {e.actor.kind, e.actor.id}, check: nil, key: nil})
    }

  defp fold(cur, %Events.CheckRequested{} = e), do: checked(cur, e.model, :checking, e.key)

  defp fold(cur, %Events.CheckRecorded{} = e),
    do: checked(cur, e.model, if(e.result == "passed", do: :passed, else: :failed), e.key)

  defp fold(cur, %Events.PoolModelRemoved{} = e), do: %{cur | pool: Map.delete(cur.pool, e.model)}

  defp fold(cur, %Events.QuestionAdded{} = e), do: question(cur, e.number, :in)
  defp fold(cur, %Events.QuestionProposed{} = e), do: question(cur, e.number, :proposed)
  defp fold(cur, %Events.QuestionAccepted{} = e), do: question(cur, e.number, :in)
  defp fold(cur, %Events.QuestionDeclined{} = e), do: question(cur, e.number, :declined)
  defp fold(cur, %Events.QuestionRemoved{} = e), do: question(cur, e.number, :removed)

  defp fold(cur, %Events.C0Selected{} = e), do: cur |> cite(e) |> item(e.number, :in)
  defp fold(cur, %Events.C0Proposed{} = e), do: cur |> cite(e) |> item(e.number, :proposed)
  defp fold(cur, %Events.C0Accepted{} = e), do: item(cur, e.number, :in)
  defp fold(cur, %Events.C0Declined{} = e), do: item(cur, e.number, :declined)
  defp fold(cur, %Events.C0Removed{} = e), do: item(cur, e.number, :removed)
  defp fold(cur, %Events.C0Promoted{}), do: cur

  defp fold(cur, %Events.DayShapeSet{}), do: cur

  defp fold(cur, %Events.ReadyMarked{} = e) do
    action = e.action || "c0"
    mark = if e.ready, do: {:ready, e.version}, else: :not_ready
    put_in(marks(cur), [:marks, action, party_of(e.actor)], mark)
  end

  defp fold(cur, %Events.SeatWaived{} = e),
    do: put_in(marks(cur), [:waivers, e.action, e.party], e.version)

  defp fold(cur, %Events.MarksLapsed{}), do: cur

  defp fold(cur, %Events.QuestionsOpened{}),
    do: cur |> Map.put(:questions_opened, true) |> open_window("questions")

  defp fold(cur, %Events.QuestionsReopened{}),
    do: %{marks(cur) | steps: MapSet.delete(Map.get(cur, :steps, MapSet.new()), "questions")}

  defp fold(cur, %Events.JudgeRemoved{} = e) do
    gone = if e.was == "invited", do: :withdrawn, else: :removed
    %{cur | panel: Map.put(Map.get(cur, :panel, %{}), e.party, gone)}
  end

  defp fold(cur, %Events.C0Frozen{}), do: %{cur | frozen: true}

  defp fold(cur, %Events.C0Unfrozen{}) do
    cur = marks(cur)

    %{
      cur
      | frozen: false,
        marks: %{cur.marks | "c0" => %{}},
        waivers: %{cur.waivers | "c0" => %{}}
    }
  end

  defp fold(cur, %Events.PacketDrafted{} = e), do: %{cur | drafts: e.draft}

  defp fold(cur, %Events.TagProposed{} = e) do
    t = tags(cur)

    cur
    |> Map.put(
      :tags,
      Map.put(t.tags, e.number, %{
        state: :proposed,
        slug: e.slug,
        definition: e.definition,
        tag_id: nil
      })
    )
    |> Map.put(:next_tag, max(t.next_tag, e.number + 1))
  end

  defp fold(cur, %Events.TagAccepted{} = e) do
    t = tags(cur)

    cur
    |> Map.put(
      :tags,
      Map.update!(t.tags, e.number, &%{&1 | state: :accepted, tag_id: e.tag_id})
    )
    |> Map.put(:tag_ids, MapSet.put(t.tag_ids, e.tag_id))
  end

  # Hers, live at once (janus#97): proposed and accepted in one.
  defp fold(cur, %Events.TagSet{} = e) do
    t = tags(cur)

    cur
    |> Map.put(
      :tags,
      Map.put(t.tags, e.number, %{
        slug: e.slug,
        definition: e.definition,
        state: :accepted,
        tag_id: e.tag_id
      })
    )
    |> Map.put(:next_tag, max(t.next_tag, e.number + 1))
    |> Map.put(:tag_ids, MapSet.put(t.tag_ids, e.tag_id))
  end

  defp fold(cur, %Events.TagDeclined{} = e),
    do: Map.put(cur, :tags, Map.update!(tags(cur).tags, e.number, &%{&1 | state: :declined}))

  defp fold(cur, %Events.TagRetired{} = e),
    do: Map.put(cur, :tags, Map.update!(tags(cur).tags, e.number, &%{&1 | state: :retired}))

  # Her C0 choices done asks her judges to read it (janus#45): C0's window
  # opens there, as her ask opens her set's (janus#52).
  defp fold(cur, %Events.StepFinished{} = e) do
    cur = Map.put(cur, :steps, MapSet.put(Map.get(cur, :steps, MapSet.new()), e.step))
    if e.step == "c0", do: open_window(cur, "c0"), else: cur
  end

  # Her own pick, taken out by her with her note (janus#41).
  defp her_removal(cur, c, rid) do
    cond do
      not (hers?(c) and rid == c.id) ->
        {:error, Error.new(:janus_pool_irremovable, :janus_pool_remove_hers, model: c.model)}

      not text?(c.note, @question_chars) ->
        {:error,
         Error.new(:janus_text_invalid, :janus_pool_remove_note, at_most: @question_chars)}

      true ->
        stamped(
          %Events.PoolModelRemoved{
            model: c.model,
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  # Whoever adds, the model is listed and takes tools; hers must also fit
  # inside the envelope, which must be stated first. His may cost more
  # (the witness's 14.2 ruling: anything it costs him nothing to run).
  defp pool_refusal(cur, c) do
    cond do
      not (hers?(c) or witness?(c)) ->
        Error.new(:janus_not_yours, :janus_pool_add_actor)

      not (price?(c.input_nanos) and price?(c.output_nanos)) ->
        Error.new(:janus_pool_unknown_model, :janus_pool_add_unknown, model: c.model)

      c.tools != true ->
        Error.new(:janus_pool_no_tools, :janus_pool_add_no_tools, model: c.model)

      full?(cur) ->
        Error.new(:janus_pool_full, :janus_pool_add_full, at_most: cur.envelope.max_models)

      hers?(c) ->
        envelope_refusal(cur.envelope, c)

      true ->
        nil
    end
  end

  defp envelope_refusal(nil, _c), do: Error.new(:janus_no_envelope, :janus_pool_add_no_envelope)

  defp envelope_refusal(envelope, c) do
    if inside?(envelope, c),
      do: nil,
      else: Error.new(:janus_pool_outside_envelope, :janus_pool_add_outside, model: c.model)
  end

  # ---- helpers ----

  # The check an add or a "check again" records (janus#69): a passed
  # record under the key now, reused at once; otherwise the request, and
  # the job the export enqueues for it.
  defp check(cur, c) do
    if c.check_passed do
      stamped(
        %Events.CheckRecorded{
          model: c.model,
          key: c.check_key,
          suite_version: c.check_suite,
          result: "passed",
          failure_class: nil,
          attempts: 0,
          checked_at: c.check_passed
        },
        c,
        cur.episode
      )
    else
      stamped(
        %Events.CheckRequested{
          model: c.model,
          key: c.check_key,
          suite_version: c.check_suite
        },
        c,
        cur.episode
      )
    end
  end

  defp checked(cur, model, state, key) do
    case Map.get(cur.pool, model) do
      nil -> cur
      entry -> %{cur | pool: Map.put(cur.pool, model, %{entry | check: state, key: key})}
    end
  end

  defp question(cur, n, state),
    do: %{
      cur
      | questions: Map.put(cur.questions, n, state),
        next_question: max(cur.next_question, n + 1)
    }

  # Each item's citation and label, by number (janus#98): the citation is
  # what a second offer of the same record is refused on.
  defp cite(cur, e),
    do:
      Map.put(
        cur,
        :c0_cites,
        Map.put(Map.get(cur, :c0_cites, %{}), e.number, %{citation: e.citation, label: e.label})
      )

  defp item(cur, n, state),
    do: %{cur | c0: Map.put(cur.c0, n, state), next_c0: max(cur.next_c0, n + 1)}

  # An episode begun before janus#68 carries none of the tag fields.
  defp tags(cur),
    do: %{
      tags: Map.get(cur, :tags, %{}),
      next_tag: Map.get(cur, :next_tag, 1),
      tag_ids: Map.get(cur, :tag_ids, MapSet.new())
    }

  @doc "The accepted, live tags of an episode the aggregate holds (janus#68), by tag id."
  def live_tags(cur),
    do: for({_n, %{state: :accepted} = t} <- tags(cur).tags, into: %{}, do: {t.tag_id, t})

  defp hers?(%{actor: %{kind: :resident, id: id}, id: id}), do: true
  defp hers?(_command), do: false

  defp witness?(%{actor: %{kind: :witness}}), do: true
  defp witness?(_command), do: false

  # Who proposes and marks ready (the witness, 2026-11-26: Scarlett's
  # parity on judge functions): the witness, on the panel unless he
  # left it, or anyone who joined it.
  defp judge?(cur, %{actor: %{kind: kind, id: id}}) when kind in [:witness, :resident] do
    party = "#{kind}:#{id}"

    case Map.get(cur, :panel, %{})[party] do
      :in -> true
      nil -> kind == :witness
      # Left, withdrawn or removed (janus#48), or only invited.
      _other -> false
    end
  end

  defp judge?(_cur, _command), do: false

  defp who(%{actor: %{kind: kind, id: id}}), do: {kind, id}

  defp price?(n), do: is_integer(n) and n >= 0

  # Whoever adds, the envelope's cap holds (janus#40); a cap stated
  # below the pool keeps what is in and lets nothing more in. A model
  # whose check is running holds its seat, so checks landing together
  # never pass the cap (janus#69); a failed one is out of the pool and
  # holds none (janus#72).
  defp full?(%{envelope: %{max_models: max}, pool: pool}) when is_integer(max),
    do: Enum.count(pool, fn {_model, entry} -> entry.check != :failed end) >= max

  defp full?(_cur), do: false

  defp inside?(%{input_nanos: i, output_nanos: o}, c),
    do: c.input_nanos <= i and c.output_nanos <= o

  defp text?(t, limit),
    do: is_binary(t) and String.trim(t) != "" and String.length(t) <= limit

  defp item?(c),
    do:
      text?(c.citation, @citation_chars) and not String.contains?(String.trim(c.citation), " ") and
        (is_nil(c.label) or (is_binary(c.label) and String.length(c.label) <= @label_chars))

  defp label(nil), do: nil
  defp label(text), do: String.trim(text)

  # ---- readiness (janus#48) ----

  # A window her judges were asked into, once (janus#52).
  defp open_window(cur, action),
    do: Map.put(cur, :windows, MapSet.put(Map.get(cur, :windows, MapSet.new()), action))

  defp opened?(cur, action), do: MapSet.member?(Map.get(cur, :windows, MapSet.new()), action)

  # An episode begun before janus#48 carries none of its fields.
  defp marks(cur) do
    cur
    |> Map.put_new(:marks, %{"questions" => %{}, "c0" => %{}})
    |> Map.put_new(:waivers, %{"questions" => %{}, "c0" => %{}})
    |> Map.put_new(:versions, %{"questions" => 0, "c0" => 0})
  end

  defp version(cur, action), do: marks(cur).versions[action]

  # Her set closed, or C0 frozen: the act a mark readied for is done.
  defp closed?(cur, "questions"),
    do: MapSet.member?(Map.get(cur, :steps, MapSet.new()), "questions")

  defp closed?(cur, "c0"), do: cur.frozen == true
  defp closed?(_cur, _action), do: false

  @doc """
  A seat's state on her panel (janus#48): `:invited`, `:in` (accepted),
  `:left` (declined or left), `:withdrawn`, `:removed`, or nil (never a
  seat). Her witness is accepted unless he left or was removed.
  """
  def seat(cur, party, witness) do
    case Map.get(Map.get(cur, :panel, %{}), party) do
      nil -> if is_binary(witness) and party == witness, do: :in, else: nil
      state -> state
    end
  end

  @doc "The seats a gate reads (janus#48): every invited and accepted one, her witness among them unless he left."
  def seats(cur, witness) do
    panel = Map.get(cur, :panel, %{})
    named = for {p, state} <- panel, state in [:invited, :in], do: p
    implied = if is_binary(witness) and is_nil(panel[witness]), do: [witness], else: []
    Enum.uniq(named ++ implied)
  end

  @doc """
  The seats holding a gate shut (janus#48), each with why: `invited` (not
  answered), `not_ready` (said so), `unmarked` (accepted, no mark for the
  version now), never one excused by her waiver at that version. Empty,
  the gate opens; nothing passes through it but her own act.
  """
  def blockers(cur, action, witness) do
    cur = marks(cur)
    v = version(cur, action)

    for p <- seats(cur, witness),
        why = why_blocking(cur, action, v, p),
        do: %{party: p, why: why}
  end

  defp why_blocking(cur, action, v, p) do
    cond do
      seat(cur, p, nil) == :invited -> "invited"
      cur.waivers[action][p] == v -> nil
      cur.marks[action][p] == {:ready, v} -> nil
      cur.marks[action][p] == :not_ready -> "not_ready"
      true -> "unmarked"
    end
  end

  # Whether a seat holds shut the gate standing open now: her set's close
  # until it closes, then her freeze until it is made.
  defp blocking?(cur, party, witness) do
    gate =
      cond do
        not closed?(cur, "questions") -> "questions"
        not closed?(cur, "c0") -> "c0"
        true -> nil
      end

    gate != nil and Enum.any?(blockers(cur, gate, witness), &(&1.party == party))
  end

  # The pool closes with something in it, under an envelope stated; her
  # set closes with no proposal unanswered and every seat ready for it
  # (janus#48).
  defp step_refusal(cur, %{step: "pool"}) do
    cond do
      is_nil(cur.envelope) -> Error.new(:janus_no_envelope, :janus_step_pool_envelope)
      cur.pool == %{} -> Error.new(:janus_pool_empty, :janus_step_pool_empty)
      true -> nil
    end
  end

  defp step_refusal(cur, %{step: "questions"} = c) do
    cond do
      Enum.any?(cur.questions, fn {_n, state} -> state == :proposed end) ->
        Error.new(:janus_questions_pending, :janus_step_questions_pending)

      not opened?(cur, "questions") ->
        Error.new(:janus_window_unopened, :janus_step_questions_unopened)

      (blockers = blockers(cur, "questions", c.witness)) != [] ->
        Error.new(:janus_judges_pending, :janus_step_questions_judges, seats: blockers)

      true ->
        nil
    end
  end

  defp step_refusal(_cur, _c), do: nil

  # A change to her set or C0 lapses its marks and waivers, recorded with
  # why and whose went (janus#48).
  defp with_lapses(events, cur) when is_list(events),
    do: Enum.flat_map(events, &with_lapse(&1, marks(cur)))

  defp with_lapses(%{__struct__: _} = event, cur), do: with_lapses([event], cur)
  defp with_lapses(other, _cur), do: other

  defp with_lapse(%struct{} = e, cur) do
    action =
      cond do
        struct in @question_changes -> "questions"
        struct == Events.QuestionsReopened -> "questions"
        struct in @c0_changes -> "c0"
        true -> nil
      end

    parties =
      if action,
        do: Enum.uniq(Map.keys(cur.marks[action]) ++ Map.keys(cur.waivers[action])),
        else: []

    if parties == [],
      do: [e],
      else: [
        e,
        %Events.MarksLapsed{
          actor: e.actor,
          at: e.at,
          id: e.id,
          episode: e.episode,
          action: action,
          version: version(cur, action) + 1,
          why: struct |> Module.split() |> List.last(),
          parties: parties
        }
      ]
  end

  defp with_lapse(other, _cur), do: [other]

  # The version moves, and its marks and waivers go.
  defp moved(cur, %struct{}) do
    action =
      cond do
        struct in @question_changes -> "questions"
        struct == Events.QuestionsReopened -> "questions"
        struct in @c0_changes -> "c0"
        true -> nil
      end

    if action do
      cur = marks(cur)

      %{
        cur
        | versions: Map.update!(cur.versions, action, &(&1 + 1)),
          marks: Map.put(cur.marks, action, %{}),
          waivers: Map.put(cur.waivers, action, %{})
      }
    else
      cur
    end
  end

  defp party(%{actor: actor}), do: party_of(actor)
  defp party_of(%{kind: kind, id: id}), do: "#{kind}:#{id}"
end
