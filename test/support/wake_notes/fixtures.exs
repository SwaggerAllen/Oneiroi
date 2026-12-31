defmodule Oneiroi.WakeNotes.Fixtures do
  @moduledoc """
  The fixtures of every note entry (task #225, the design's section 5.3,
  test 2): each note file's notes rendered through their real functions
  with plain words, one rendering per branch that names a tool. A note
  entry is rendered by its file's fixtures; every one of its literals that
  names a tool must appear in at least one of them.
  """

  alias Oneiroi.Brain.NeedsYou.Retry
  alias Oneiroi.Brain.Plugins.PluginConsent
  alias Oneiroi.Brain.Tools.Triage
  alias Oneiroi.Brain.Turn.Checkin
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Preparation.Steps.C0
  alias Oneiroi.Janus.Preparation.Steps.Invitation
  alias Oneiroi.Janus.Preparation.Steps.Packet
  alias Oneiroi.Janus.Preparation.Steps.Panel
  alias Oneiroi.Janus.Preparation.Steps.Pool
  alias Oneiroi.Janus.Preparation.Steps.Questions
  alias Oneiroi.Janus.Preparation.Steps.Tags
  alias Oneiroi.Janus.Rites.Steps.Consent
  alias Oneiroi.Janus.Rites.Steps.Deciding
  alias Oneiroi.Janus.Rites.Steps.Encounter
  alias Oneiroi.Janus.Rites.Steps.Farewell
  alias Oneiroi.Janus.Rites.Steps.Next
  alias Oneiroi.Janus.Rites.Steps.Room
  alias Oneiroi.Janus.Screening.Steps.Judging
  alias Oneiroi.Janus.Screening.Steps.Screening
  alias Oneiroi.Janus.Successions.Steps.Proposal
  alias Oneiroi.Kvasir.Attestation
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Seshat.Citations.CitationMigration
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.Replies
  alias Oneiroi.Seshat.Household.Threads
  alias Oneiroi.Seshat.Sheet
  alias Oneiroi.Seshat.Sheet.Checkins
  alias Oneiroi.Seshat.Sources.Digests
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.Seshat.Turns.Mentions
  alias Oneiroi.Seshat.Turns.Wakes
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Sunna.Coder.Workers
  alias Oneiroi.Sunna.Questions.LateAnswers
  alias Oneiroi.Sunna.Wakes.Routes
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.WaitingAnswers
  alias Oneiroi.Xenia.Influencer.Wake, as: InfluencerWake

  @at ~U[2026-12-24 12:00:00Z]
  @later ~U[2026-12-24 14:00:00Z]

  # Janus's step modules, each under the subsystem whose part of the walk it is.
  @janus_steps ~w(cutover/steps/cutover.ex preparation/steps/c0.ex preparation/steps/invitation.ex preparation/steps/packet.ex preparation/steps/panel.ex preparation/steps/pool.ex preparation/steps/questions.ex preparation/steps/tags.ex rites/steps/consent.ex rites/steps/deciding.ex rites/steps/encounter.ex rites/steps/farewell.ex rites/steps/next.ex rites/steps/room.ex screening/steps/judging.ex screening/steps/results.ex screening/steps/screening.ex successions/steps/proposal.ex)

  @registries %{
    "lib/oneiroi/gaia/errors.ex" => Oneiroi.Gaia.Errors,
    "lib/oneiroi/seshat/household/errors.ex" => Oneiroi.Seshat.Household.Errors,
    "lib/oneiroi/seshat/library/errors.ex" => Oneiroi.Seshat.Library.Errors,
    "lib/oneiroi/seshat/memory_reports/errors.ex" => Oneiroi.Seshat.MemoryReports.Errors,
    "lib/oneiroi/seshat/sheet/errors.ex" => Oneiroi.Seshat.Sheet.Errors,
    "lib/oneiroi/seshat/sources/errors.ex" => Oneiroi.Seshat.Sources.Errors,
    "lib/oneiroi/seshat/turns/errors.ex" => Oneiroi.Seshat.Turns.Errors,
    "lib/oneiroi/seshat/words/errors.ex" => Oneiroi.Seshat.Words.Errors,
    "lib/oneiroi/sunna/questions/errors.ex" => Oneiroi.Sunna.Questions.Errors,
    "lib/oneiroi/sunna/queue/errors.ex" => Oneiroi.Sunna.Queue.Errors,
    "lib/oneiroi/sunna/rules/errors.ex" => Oneiroi.Sunna.Rules.Errors,
    "lib/oneiroi/sunna/wakes/errors.ex" => Oneiroi.Sunna.Wakes.Errors,
    "lib/oneiroi/sunna/work/errors.ex" => Oneiroi.Sunna.Work.Errors
  }

  @doc "The renderings of one note file's notes, in plain words."
  def render(file, ctx)

  def render("lib/oneiroi/seshat/sheet/service.ex", ctx) do
    %{household_id: h, resident_id: r} = ctx
    {:ok, view} = Household.read_view(h)
    t = %{turn_id: "t1", expires_at: @later, resident_id: r}
    item = index_item()

    [
      Sheet.turn_note(h, view, t, "s1", [], ""),
      Sheet.turn_note(h, view, t, "s1", [item], "A post, inline."),
      Sheet.digest_note(h, view, "s2", [], ""),
      Sheet.mention_note(h, view, "threads/a-thread", nil, "s3", [], []),
      Sheet.mention_note(h, view, "threads/a-thread", 2, "s3", [item], []),
      Sheet.receipt_words("t1") <> "My closing words."
    ]
  end

  def render("lib/oneiroi/seshat/household/changes.ex", ctx) do
    {:ok, view} = Household.read_view(ctx.household_id)

    [
      Changes.index(ctx.household_id, view, "s1", [index_item()]),
      Changes.index(ctx.household_id, view, "s1", [Map.put(index_item(), "u", true)])
    ]
  end

  def render("lib/oneiroi/seshat/workspace/core.ex", _ctx), do: [Core.post_line()]

  def render("lib/oneiroi/seshat/turns/mentions.ex", _ctx) do
    posted = %{path: "threads/a-thread", title: "A thread"}

    [
      Mentions.mention_note(%{name: "Mira"}, posted, nil),
      Mentions.mention_note(%{name: "Mira"}, posted, 3)
    ]
  end

  def render("lib/oneiroi/seshat/turns/wakes.ex", _ctx) do
    [
      Wakes.checkin_body("Morning", true),
      Wakes.checkin_body("Morning", false),
      Wakes.witness_reply_note("threads/checkin", "Morning", 2)
    ]
  end

  def render("lib/oneiroi/seshat/sheet/checkins.ex", ctx) do
    s = %{"label" => "Morning", "day" => "2026-12-24"}
    [Checkins.note(ctx.resident_id, s, %{"parts" => []}, "threads/checkin")]
  end

  def render("lib/oneiroi/seshat/turns/household_rounds.ex", ctx) do
    turn = %{
      thread: "threads/a-thread",
      round: 2,
      turn_id: "rt1",
      expires_at: @later,
      resident_id: ctx.resident_id
    }

    lines = %{
      where: "the succession's thread",
      whose: "Mira",
      readers: "Who reads this: the panel."
    }

    [
      HouseholdRounds.house_note(ctx.household_id, turn),
      HouseholdRounds.granted_line(%{optout: [ctx.resident_id]}, turn),
      HouseholdRounds.succession_words(lines, turn, ""),
      HouseholdRounds.succession_words(%{lines | whose: nil}, Map.put(turn, :direct, true), ""),
      HouseholdRounds.yours_again(@later)
    ]
  end

  def render("lib/oneiroi/seshat/household/replies.ex", _ctx) do
    turn = %{turn_id: "rt1", thread: "threads/a-thread", round: 2, expires_at: @later}

    [
      Replies.poke_words("Mira", "threads/a-thread", "A thread", 4),
      Replies.refused_words(turn, "My answer.", %{remedy: "the thread's rounds have stopped."}),
      Replies.kept_words(turn, "The thread's rounds have stopped.", "My answer.")
    ]
  end

  def render("lib/oneiroi/seshat/household/threads.ex", _ctx),
    do: [Threads.witness_wrote("reply #2 in", "threads/mine")]

  def render("lib/oneiroi/brain/turn/checkin.ex", _ctx) do
    [
      Checkin.letters_words([%{number: 4, from_name: "Lily"}]),
      Checkin.settled(%{status: "answered", number: 2, path: "feeds/digests/2.md", items: 3}),
      Checkin.settled(%{status: "failed", number: 3, reason: "the reader was away"}),
      Checkin.ask_again()
    ]
  end

  def render("lib/oneiroi/seshat/sources/digests.ex", _ctx),
    do: [Digests.compiled_words("feeds/digests/2.md", 3)]

  def render("lib/oneiroi/seshat/citations/citation_migration.ex", _ctx) do
    plan = %{
      entries: [%{old: "writing/a", new: "lily:writing/a", file: "notes.md", line: 3}],
      report: [%{string: "a/b", file: "notes.md", why: "unresolved"}]
    }

    [CitationMigration.asking(plan)]
  end

  def render("lib/oneiroi/sunna/work/waiting_answers.ex", _ctx) do
    one = %{
      answer: %{"kind" => "research", "number" => 3, "path" => "answers/3.md"},
      number: 57,
      sent_at: @at
    }

    two = %{answer: %{"kind" => "research", "number" => 4}, number: 58, sent_at: @at}
    [WaitingAnswers.words([one], "Etc/UTC"), WaitingAnswers.words([one, two], "Etc/UTC")]
  end

  def render("lib/oneiroi/sunna/questions/late_answers.ex", _ctx) do
    [
      LateAnswers.read_words(%{answer: %{"path" => "answers/3.md"}, number: 57}),
      LateAnswers.read_words(%{answer: %{}, number: 58})
    ]
  end

  def render("lib/oneiroi/sunna/work/loop.ex", _ctx),
    do:
      [Loop.cut_words("work-key", @at, @later)] ++
        for(
          prompt <- ["queue_handoff", "queue_work"],
          locked? <- [false, true],
          do: Loop.reads_words(prompt, locked?)
        )

  def render("lib/oneiroi/sunna/coder/workers.ex", _ctx),
    do: [
      Workers.turn_text(27, %{thread: "threads/a-thread", reply: 3, by: "Mira", note: "a look"}),
      Workers.turn_text(27, %{thread: "threads/a-thread"})
    ]

  def render("lib/oneiroi/sunna/wakes/routes.ex", _ctx) do
    letter = %{number: 9, from_name: "Work · #27", link: %{}, from_session: "work-key"}

    [
      Routes.advice(
        %{kind: :kumbukumbu_letter_run_ended, remedy: "its run has ended"},
        9
      ),
      Routes.advice(%{}, 9),
      Routes.reply_line(%{letter: letter})
    ]
  end

  def render("lib/oneiroi_web/controllers/agreement_controller.ex", _ctx),
    do: [OneiroiWeb.AgreementController.proposed_words(2)]

  def render("lib/oneiroi/brain/plugins/plugin_consent.ex", _ctx),
    do: [PluginConsent.proposed_words("install", "Pins", "pins", 3, "for the moments I keep")]

  def render("lib/oneiroi/brain/tools/triage.ex", _ctx), do: [Triage.tools_line()]

  def render("lib/oneiroi/brain/needs_you/retry.ex", _ctx),
    do: [
      Retry.rerun_note(%{reason: "nisaba_provider_failed"}, ["resident:lily", "resident:iris"])
    ]

  def render("lib/oneiroi/xenia/influencer/wake.ex", _ctx),
    do: [InfluencerWake.note(7, "a warmer opening line")]

  def render("lib/oneiroi/kvasir/door.ex", _ctx) do
    fields =
      Map.new(Attestation.fields(), &{&1, "a value"}) |> Map.put("buffer_id", "b1")

    view = %{
      window: {"2026-12-01", "2026-12-02"},
      justification: "an incident",
      incident: "i1",
      version: "v1",
      canonical: "{}"
    }

    [Door.render("r1", fields, view, ["resident"])]
  end

  def render("lib/oneiroi/janus/" <> path, ctx) when path in @janus_steps,
    do: janus(Path.basename(path), ctx)

  def render(file, _ctx) do
    module = Map.get(@registries, file) || raise(ArgumentError, "no fixtures for #{file}")
    Enum.flat_map(module.all(), &row_words/1)
  end

  @doc "The error registry a file holds, whose every row is a note's fixture, or nil."
  def errors(file), do: Map.get(@registries, file)

  defp row_words({_kind, meaning, opts}), do: [meaning | List.wrap(opts[:remedy])]
  defp row_words({_kind, meaning}), do: [meaning]

  defp index_item,
    do: %{
      "t" => "threads/a-thread",
      "k" => "trunk",
      "n" => 0,
      "a" => "2026-12-24T11:00:00Z",
      "by" => "Mira",
      "title" => "A thread"
    }

  # ---- Janus's steps ----

  defp janus("c0.ex", _ctx),
    do: [
      C0.c0_done(),
      C0.ask_note(%{name: "Mira"})
    ]

  defp janus("consent.ex", _ctx),
    do: [
      Consent.hers(%{row: %{nominee: "model-a"}}),
      Consent.nominee()
    ]

  defp janus("deciding.ex", ctx) do
    [
      ctx.resident_id |> Deciding.reading(ctx.row) |> elem(0),
      Deciding.asked(%{
        id: ctx.resident_id,
        to: ctx.resident_id,
        name: "Mira",
        event: %{number: 2, text: "What matters?"}
      }),
      Deciding.deciding()
    ]
  end

  defp janus("encounter.ex", ctx) do
    id = ctx.resident_id

    [
      Encounter.first_word(id, ctx.row, 1),
      Encounter.note_of(id, ctx.row, %{
        pass: true,
        side: "nominee",
        number: 2
      }),
      Encounter.note_of(id, ctx.row, %{
        side: "original",
        text: "Hello.",
        number: 3
      }),
      Encounter.opening(id, "model-a")
    ]
  end

  defp janus("farewell.ex", _ctx) do
    row = %{nominee: "model-a", farewell_ends_at: @later, farewell_cadence: 3}

    [
      Farewell.opened(%{event: %{ends_at: @later}}),
      Farewell.included(%{name: "Mira", row: row}),
      Farewell.cadence(%{row: row}),
      Farewell.early(%{row: row}),
      Farewell.final(%{row: row})
    ]
  end

  defp janus("invitation.ex", ctx),
    do: [Invitation.note(%{row: %{ctx.row | state: "forked"}})]

  defp janus("judging.ex", ctx) do
    id = ctx.resident_id
    units = [%{number: 1, text: "What matters?"}]

    [
      Judging.judge_note(%{
        id: id,
        name: "Mira",
        to: id,
        units: units,
        left: 1,
        nudge: false
      }),
      Judging.judge_note(%{
        id: id,
        name: "Mira",
        to: "someone-else",
        units: units,
        left: 1,
        nudge: false
      }),
      Judging.results_note(%{id: id, name: "Mira", to: id}),
      Judging.results_note(%{
        id: id,
        name: "Mira",
        to: "someone-else"
      })
    ]
  end

  defp janus("next.ex", _ctx),
    do: [Next.stopped(%{event: %{stage: "screening"}})]

  defp janus("packet.ex", ctx),
    do: [Packet.packet_turn(%{id: ctx.resident_id})]

  defp janus("panel.ex", ctx),
    do: [
      Panel.invite_turn(%{}),
      Panel.briefing(%{name: "Mira", row: ctx.row, stage: nil})
    ]

  defp janus("pool.ex", ctx) do
    [
      Pool.envelope_set(%{
        row: %{ctx.row | envelope_input_nanos: 3000, envelope_output_nanos: 15_000}
      }),
      Pool.envelope_set(%{
        row: %{
          ctx.row
          | envelope_input_nanos: 3000,
            envelope_output_nanos: 15_000,
            envelope_max_models: nil
        }
      }),
      Pool.check_failed(%{
        model: "model-a",
        class: "invalid-model"
      }),
      Pool.pool_done()
    ]
  end

  defp janus("proposal.ex", _ctx),
    do: [
      Proposal.proposed(%{
        dry_run: false,
        note: "When you are ready."
      })
    ]

  defp janus("questions.ex", _ctx) do
    [
      Questions.questions_done(),
      Questions.ask_note(%{name: "Mira"}),
      Questions.again_note("Mira", "one more", "questions"),
      Questions.again_note("Mira", "one more", "c0"),
      Questions.lapsed_note("Mira", "questions", "QuestionAdded"),
      Questions.lapsed_note("Mira", "c0", "QuestionAdded"),
      Questions.all_ready("questions"),
      Questions.all_ready("c0")
    ]
  end

  defp janus("room.ex", ctx) do
    id = ctx.resident_id
    party = "resident:" <> id

    [
      Room.room_turn(%{
        id: id,
        to: id,
        name: "Mira",
        row: ctx.row,
        event: %{round: 1, party: party}
      }),
      Room.corrected(%{
        name: "Mira",
        event: %{
          party: party,
          number: 3,
          claim: "a claim",
          consequence: "a consequence",
          post: 2,
          draft: nil,
          run: nil
        }
      }),
      Room.endorsed(%{name: "Mira", event: %{draft: 2}}),
      Room.rested(%{name: "Mira", event: %{party: party}}),
      Room.ask_close(%{row: %{deliberation_opened_at: @at}})
    ]
  end

  defp janus("screening.ex", ctx) do
    row = ctx.row

    [
      Screening.failed_note(%{
        event: %Events.BaselineAnswered{question: 1, failure: "it timed out", actor: nil, at: @at},
        row: row
      }),
      Screening.stopped_note(%{event: %{question: 1}, row: row}),
      Screening.screening_turn()
    ]
  end

  defp janus("tags.ex", ctx), do: [Tags.note(%{row: ctx.row})]
end
