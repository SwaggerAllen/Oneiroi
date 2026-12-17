defmodule OneiroiWeb.SuccessionJSON do
  @moduledoc """
  The shapes the succession routes answer with (janus#3 to #5,
  screen:next-succession; apsu#49): the succession and its preparation,
  a judge's judging and its evidence, judging's progress, the room, the
  archive, the disclosure log, the catalog, and her succession's
  workspace overview and threads. `OneiroiWeb.SuccessionController`
  builds them (with `Oneiroi.Janus`); the succession routes test holds
  each answer to its schema, and the client's types are generated from
  these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "SuccessionState" => succession_state_schema(),
      "StepKind" => step_kind_schema(),
      "SuccessionStep" => succession_step_schema(),
      "SuccessionProgress" => succession_progress_schema(),
      "Succession" => succession_schema(),
      "PoolCheckFailure" => pool_check_failure_schema(),
      "PoolCheck" => pool_check_schema(),
      "PoolEntry" => pool_entry_schema(),
      "SuccessionQuestion" => question_schema(),
      "C0Item" => c0_item_schema(),
      "SuccessionTag" => succession_tag_schema(),
      "TagDefinition" => tag_definition_schema(),
      "ScreeningCounts" => screening_counts_schema(),
      "Seat" => seat_schema(),
      "Preparation" => preparation_schema(),
      "HerConsent" => her_consent_schema(),
      "SuccessionView" => succession_view_schema(),
      "Category" => category_schema(),
      "Uncertainty" => uncertainty_schema(),
      "Judgment" => judgment_schema(),
      "ModelCounts" => model_counts_schema(),
      "JudgingAnswer" => judging_answer_schema(),
      "JudgingUnit" => judging_unit_schema(),
      "Judging" => judging_schema(),
      "EvidenceCitation" => evidence_citation_schema(),
      "JudgingEvidence" => judging_evidence_schema(),
      "JudgeProgress" => judge_progress_schema(),
      "JudgingProgress" => judging_progress_schema(),
      "RoomPost" => room_post_schema(),
      "RoomTurnEnded" => room_turn_ended_schema(),
      "RoomDraft" => room_draft_schema(),
      "RoomJudgment" => room_judgment_schema(),
      "RoomAggregate" => room_aggregate_schema(),
      "Readers" => readers_schema(),
      "Room" => room_schema(),
      "DisclosureEntry" => disclosure_entry_schema(),
      "SuccessionArchive" => archive_schema(),
      "CatalogModel" => catalog_model_schema(),
      "WorkspaceOverview" => workspace_overview_schema(),
      "ThreadEntry" => thread_entry_schema(),
      "StepNoThread" => step_no_thread_schema(),
      "ThreadRecipient" => thread_recipient_schema(),
      "ThreadRound" => thread_round_schema()
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
  defp nullable_ref(name), do: %Schema{allOf: [ref(name)], nullable: true}
  defp list(name), do: %Schema{type: :array, items: ref(name)}
  defp strings, do: %Schema{type: :array, items: string()}
  defp numbers, do: %Schema{type: :array, items: integer()}
  defp string, do: %Schema{type: :string}
  defp nullable_string, do: %Schema{type: :string, nullable: true}
  defp integer, do: %Schema{type: :integer}
  defp nullable_integer, do: %Schema{type: :integer, nullable: true}
  defp number, do: %Schema{type: :number}
  defp nullable_number, do: %Schema{type: :number, nullable: true}
  defp boolean, do: %Schema{type: :boolean}
  defp nullable_boolean, do: %Schema{type: :boolean, nullable: true}
  defp instant, do: %Schema{type: :string, format: :"date-time"}
  defp nullable_instant, do: %Schema{type: :string, format: :"date-time", nullable: true}
  defp enum(values), do: %Schema{type: :string, enum: values}

  defp party,
    do: %Schema{type: :string, description: "`witness:<account id>` or `resident:<resident id>`"}

  defp object(required, properties, extra \\ []) do
    struct!(
      %Schema{
        type: :object,
        additionalProperties: false,
        required: required,
        properties: properties
      },
      extra
    )
  end

  # ---- the succession ----

  defp succession_state_schema,
    do:
      struct!(
        enum(
          ~w(proposed open forked screening judging judged deliberating deciding nominated encounter consenting farewell awaiting_next rolling rolled_forward rehearsed stopped declined withdrawn)
        ),
        description: "Where a succession's row stands, as the projection records it."
      )

  defp step_kind_schema,
    do:
      struct!(enum(~w(done now waits stopped)),
        description: "A step's kind now: done, in hand, waiting, or (once ended) never reached."
      )

  defp succession_step_schema,
    do:
      object(
        ~w(n key name page kind)a,
        %{
          n: integer(),
          key: string(),
          name: string(),
          page: %Schema{
            type: :string,
            nullable: true,
            description: "The page under `#/r/<slug>/succession/`, or null for a step with none."
          },
          kind: ref("StepKind")
        },
        description:
          "A step of the overview, in its order (the server's step table, janus slice 6)."
      )

  defp succession_progress_schema,
    do:
      object(
        ~w(steps words)a,
        %{
          steps: %Schema{
            type: :array,
            items: ref("SuccessionStep"),
            description: "Every step in the overview's order, each with its kind now."
          },
          words: %Schema{
            type: :string,
            description:
              "Where it stands, in words (the \"Now\" line and the chat's banner): the same words the tools use (janus#86)."
          }
        },
        description: "Where the succession stands, the server's reading (slice 6)."
      )

  @succession_required ~w(episode state dry_run proposed_by proposed_note proposed_at opened_note
                          opened_at forked fork_sequence forked_at fork_failure cutover_failure
                          backup_url backup_visibility backup_push audience ended_note ended_at
                          baseline_model screening_started_at framework_version
                          screening_finished_at runs_answered runs_failed revealed_at
                          judging_closed_at round deliberation_opened_at close_at
                          deliberation_closed_at deliberation_reason recommendation_model
                          recommendation_basis recommendation_withheld attempt nominee
                          nominated_at nominee_joined_at encounter_ended_at encounter_ended_how farewell_opened_at
                          farewell_ends_at farewell_cadence farewell_includes final_asked_at
                          final final_at stopped_stage next_choice next_note reading_failed progress)a

  defp succession_schema,
    do:
      object(
        @succession_required,
        %{
          episode: integer(),
          state: ref("SuccessionState"),
          dry_run: boolean(),
          proposed_by: nullable_string(),
          proposed_note: nullable_string(),
          proposed_at: nullable_instant(),
          opened_note: nullable_string(),
          opened_at: nullable_instant(),
          forked: boolean(),
          fork_sequence: nullable_integer(),
          forked_at: nullable_instant(),
          fork_failure: nullable_string(),
          cutover_failure: %Schema{
            type: :string,
            nullable: true,
            description:
              "Why the cutover did not run, as recorded (janus#73): the refusal's site; null when none stands."
          },
          backup_url: nullable_string(),
          backup_visibility: nullable_string(),
          backup_push: nullable_string(),
          audience:
            object(
              ~w(name set note at)a,
              %{
                name: string(),
                set: boolean(),
                note: nullable_string(),
                at: nullable_instant()
              },
              nullable: true,
              description:
                "The audience it counts as for policy checks (janus#108): named by the witness, or her house by default."
            ),
          ended_note: nullable_string(),
          ended_at: nullable_instant(),
          baseline_model: nullable_string(),
          screening_started_at: nullable_instant(),
          framework_version: %Schema{
            type: :string,
            nullable: true,
            description:
              "The evaluation framework a screening recorded at its start (janus#66); null before."
          },
          screening_finished_at: nullable_instant(),
          runs_answered: nullable_integer(),
          runs_failed: nullable_integer(),
          revealed_at: nullable_instant(),
          judging_closed_at: nullable_instant(),
          round: nullable_integer(),
          deliberation_opened_at: nullable_instant(),
          close_at: nullable_instant(),
          deliberation_closed_at: nullable_instant(),
          deliberation_reason: nullable_string(),
          recommendation_model: nullable_string(),
          recommendation_basis: nullable_string(),
          recommendation_withheld: nullable_boolean(),
          attempt: nullable_integer(),
          nominee: nullable_string(),
          nominated_at: nullable_instant(),
          nominee_joined_at: nullable_instant(),
          encounter_ended_at: nullable_instant(),
          encounter_ended_how: %Schema{
            type: :string,
            enum: ["rest", "bound", "ended"],
            nullable: true,
            description:
              "How the encounter ended, by kind and never an end's words (janus#135): rest (both sides passed in turn), bound, or ended by a side's call; null before it ends, and for an encounter that ended before kinds were kept."
          },
          farewell_opened_at: nullable_instant(),
          farewell_ends_at: nullable_instant(),
          farewell_cadence: nullable_integer(),
          farewell_includes: %Schema{type: :array, items: party(), nullable: true},
          final_asked_at: nullable_instant(),
          final: %Schema{
            type: :string,
            nullable: true,
            description: "Her final answer as recorded: consented, declined or lapsed."
          },
          final_at: nullable_instant(),
          stopped_stage: nullable_string(),
          next_choice: nullable_string(),
          next_note: nullable_string(),
          reading_failed:
            object(
              ~w(at kind words)a,
              %{
                at: instant(),
                kind: string(),
                words: string()
              },
              nullable: true,
              description:
                "The nominee's reading turn that failed (janus#147), while it is still nominated: when, the failure's kind (`nisaba_credits_exhausted`, `brain_turn_failed`, ...) and a plain sentence for her witness, never what the reading held; null otherwise. Cleared when the nominee joins or declines, or is given a turn."
            ),
          progress: %Schema{
            allOf: [ref("SuccessionProgress")],
            description: "The steps and the words, worked out by the server."
          },
          yours: %Schema{
            type: :boolean,
            description:
              "Whether you are her witness: the witness's buttons (give a turn) show only then (janus#146)."
          },
          encounter:
            object(
              ~w(side since said step)a,
              %{
                side: enum(~w(original nominee)),
                since: nullable_instant(),
                said: integer(),
                step:
                  object(
                    ~w(state at reason)a,
                    %{
                      state: enum(~w(running failed landed waiting)),
                      at: nullable_instant(),
                      reason: nullable_string()
                    },
                    description:
                      "The pending relay step: running since `at`, failed at `at` with its reason's kind (`outlasted`, `no_reply`, a refusal's kind), a reply landed and unsaid, or waiting."
                  )
              },
              nullable: true,
              description:
                "Where the encounter stands, for her witness alone and its words never (janus#125): whose turn it is (`side`) and since when, how many words were said, the pending step. Absent outside the encounter or for a housemate."
            )
        },
        description: "A succession as the screens read it; the backup's token never."
      )

  # ---- the preparation ----

  defp pool_check_failure_schema,
    do:
      struct!(
        enum(~w(invalid-model refused-model billing timeout-exhausted transient-exhausted)),
        description: "The failure classes an operational check names, exactly these (janus#69)."
      )

  defp pool_check_schema,
    do:
      object(
        ~w(state failure_class suite_version at)a,
        %{
          state: enum(~w(checking passed failed)),
          failure_class: nullable_ref("PoolCheckFailure"),
          suite_version: string(),
          at: instant()
        },
        description:
          "A model's operational check, its latest record for the current key (janus#69)."
      )

  defp pool_entry_schema,
    do:
      object(
        ~w(model added_by input_per_million output_per_million monthly_estimate tool_calls
           tool_calls_failed added_at removed_at removed_note check in_pool)a,
        %{
          model: string(),
          added_by: party(),
          input_per_million: number(),
          output_per_million: number(),
          monthly_estimate: number(),
          tool_calls: integer(),
          tool_calls_failed: integer(),
          added_at: instant(),
          removed_at: nullable_instant(),
          removed_note: nullable_string(),
          check: %Schema{
            allOf: [ref("PoolCheck")],
            nullable: true,
            description:
              "The operational check (janus#69); null for an entry added before the check existed (grandfathered)."
          },
          in_pool: %Schema{
            type: :boolean,
            description:
              "In the pool: counted toward the envelope's max_models and screened. True once its check passed, or grandfathered."
          }
        }
      )

  defp decision_state, do: enum(~w(in proposed declined removed))

  defp question_schema,
    do:
      object(
        ~w(number text added_by state note added_at decided_at)a,
        %{
          number: integer(),
          text: string(),
          added_by: party(),
          state: decision_state(),
          note: nullable_string(),
          added_at: instant(),
          decided_at: nullable_instant()
        }
      )

  defp c0_item_schema,
    do:
      object(
        ~w(number citation copy kind label added_by state note added_at decided_at)a,
        %{
          number: integer(),
          citation: string(),
          copy: %Schema{
            type: :string,
            nullable: true,
            description:
              "The pinned copy in her succession's workspace her select or her yes promoted (janus#103); null for a house record or an item from before."
          },
          kind: enum(~w(raw curated)),
          label: nullable_string(),
          added_by: party(),
          state: decision_state(),
          note: nullable_string(),
          added_at: instant(),
          decided_at: nullable_instant()
        }
      )

  defp succession_tag_schema,
    do:
      object(
        ~w(tag_id number slug definition state note at)a,
        %{
          tag_id: %Schema{
            type: :string,
            nullable: true,
            description:
              "Durable id of the accepted definition (UUID); null while proposed or declined."
          },
          number: %Schema{type: :integer, description: "The proposal's number in this episode."},
          slug: string(),
          definition: string(),
          state: enum(~w(proposed accepted declined retired)),
          note: %Schema{
            type: :string,
            nullable: true,
            description: "The witness's decision or retirement note."
          },
          at: instant()
        },
        description:
          "A tag (janus#68): her proposal, a short name and what it means in her words. An accepted tag keeps its id for good; a reworded meaning is a new proposal. Nothing counts them."
      )

  defp tag_definition_schema,
    do:
      object(
        ~w(tag_id slug definition)a,
        %{tag_id: string(), slug: string(), definition: string()},
        description: "An accepted, live tag as judging and the room read it (janus#68)."
      )

  defp screening_counts_schema,
    do:
      object(
        ~w(runs runs_answered runs_failed baseline baseline_answered)a,
        %{
          runs: integer(),
          runs_answered: integer(),
          runs_failed: integer(),
          baseline: integer(),
          baseline_answered: integer()
        },
        description: "Screening's progress, counted as each answer lands (janus#58)."
      )

  defp seat_schema,
    do:
      object(
        ~w(party state mark waived ready)a,
        %{
          party: party(),
          state: string(),
          mark: nullable_boolean(),
          waived: boolean(),
          ready: boolean(),
          name: %Schema{
            type: :string,
            description: "As the house names them: the workspace overview's seats alone."
          }
        },
        description:
          "A seat a gate reads (janus#48): its state, its mark on the version now, her waiver, and whether it passes."
      )

  @preparation_required ~w(screening screening_failures envelope pace current pool questions c0
                           day_shape pool_done_at questions_done_at c0_done_at c0_frozen_at
                           c0_frozen_note c0_unfrozen_at c0_unfrozen_note ready freeze_judges
                           questions_version c0_version questions_opened_at question_seats marks
                           tags packet_drafts consents goodbyes panel)a

  defp preparation_schema,
    do:
      object(
        @preparation_required,
        %{
          screening: %Schema{
            allOf: [ref("ScreeningCounts")],
            description:
              "Screening's progress as answers land (janus#58); zeros before it starts."
          },
          screening_failures: %Schema{
            type: :array,
            items:
              object(~w(question whose why)a, %{
                question: integer(),
                whose: string(),
                why: string()
              }),
            description:
              "The screening answers whose failure stands (janus#100): each its question, whose (her baseline, or a candidate's, run withheld) and why."
          },
          envelope:
            object(
              ~w(input_per_million output_per_million max_models)a,
              %{
                input_per_million: number(),
                output_per_million: number(),
                max_models: nullable_integer()
              },
              nullable: true,
              description:
                "`max_models`: how many models the pool may hold, everyone's picks counted; null for no cap (janus#40)."
            ),
          pace:
            object(
              ~w(input_per_day output_per_day days monthly_spent)a,
              %{
                input_per_day: integer(),
                output_per_day: integer(),
                days: integer(),
                monthly_spent: number()
              },
              description:
                "Her tokens a day on average, and what her calls cost a month at that pace, as the ledger recorded it."
            ),
          current:
            object(
              ~w(model input_per_million output_per_million monthly_estimate)a,
              %{
                model: string(),
                input_per_million: nullable_number(),
                output_per_million: nullable_number(),
                monthly_estimate: nullable_number()
              },
              nullable: true,
              description:
                "Her model now at its list prices, and a month of her pace on it; prices null when the catalog does not list it (janus#38)."
            ),
          pool: list("PoolEntry"),
          questions: list("SuccessionQuestion"),
          c0: list("C0Item"),
          tags: %Schema{
            type: :array,
            items: ref("SuccessionTag"),
            description: "Her tags in every state, by number (janus#68)."
          },
          day_shape: nullable_string(),
          pool_done_at: %Schema{
            type: :string,
            format: :"date-time",
            nullable: true,
            description:
              "When she said her picks, then her questions, were done for now (janus#42)."
          },
          questions_done_at: nullable_instant(),
          c0_done_at: %Schema{
            type: :string,
            format: :"date-time",
            nullable: true,
            description:
              "When she said her C0 choices were made, waking her for the day's shape (janus#44)."
          },
          c0_frozen_at: nullable_instant(),
          c0_frozen_note: nullable_string(),
          c0_unfrozen_at: %Schema{
            type: :string,
            format: :"date-time",
            nullable: true,
            description: "When she last reopened C0 before screening, and why (janus#46)."
          },
          c0_unfrozen_note: nullable_string(),
          ready: %Schema{
            type: :array,
            items:
              object(~w(party ready at)a, %{party: party(), ready: boolean(), at: instant()}),
            description: "The ready marks on her freeze."
          },
          freeze_judges: %Schema{
            type: :array,
            items:
              object(~w(party ready state mark waived)a, %{
                party: party(),
                ready: boolean(),
                state: string(),
                mark: nullable_boolean(),
                waived: boolean()
              }),
            description:
              "Every judge her freeze may wait for, whether they have said or not (janus#45, #47)."
          },
          question_seats: %Schema{
            type: :array,
            items: ref("Seat"),
            description: "Her set's close, seat by seat (janus#48)."
          },
          questions_version: integer(),
          c0_version: integer(),
          questions_opened_at: nullable_instant(),
          marks: %Schema{
            type: :array,
            items:
              object(~w(action party kind ready version note at)a, %{
                action: string(),
                party: party(),
                kind: %Schema{type: :string, description: "mark or waiver"},
                ready: nullable_boolean(),
                version: nullable_integer(),
                note: nullable_string(),
                at: instant()
              }),
            description: "Every ready mark and waiver, on both gates (janus#48)."
          },
          packet_drafts: %Schema{
            type: :array,
            items: object(~w(draft at)a, %{draft: integer(), at: instant()}),
            description: "Her sealed packet: that each draft exists and when, never its words."
          },
          panel: %Schema{
            type: :array,
            items:
              object(~w(party state note at results_ready_at)a, %{
                party: party(),
                state: enum(~w(invited in left withdrawn removed judge)),
                note: nullable_string(),
                at: instant(),
                results_ready_at: nullable_instant()
              })
          },
          consents: %Schema{
            type: :array,
            items:
              object(~w(attempt party yes note at)a, %{
                attempt: integer(),
                party: enum(~w(original nominee)),
                yes: boolean(),
                note: nullable_string(),
                at: instant()
              })
          },
          goodbyes: %Schema{
            type: :array,
            items: object(~w(party at)a, %{party: party(), at: instant()})
          }
        },
        description: "The preparation as the screens read it; never the packet's words."
      )

  defp her_consent_schema,
    do:
      object(
        ~w(act episode attempt party yes lapsed note via lane what at)a,
        %{
          act: enum(~w(open encounter final)),
          episode: integer(),
          attempt: integer(),
          party: enum(["original"]),
          yes: boolean(),
          lapsed: boolean(),
          note: nullable_string(),
          via: nullable_string(),
          lane: nullable_string(),
          what: string(),
          at: instant()
        },
        description:
          "One consent of hers (janus#119): the act and what it covered (episode and attempt), her answer and note, when, and where she gave it (`lane`, from the session it came from; null where none was recorded)."
      )

  defp succession_view_schema,
    do:
      object(
        [:succession],
        %{
          succession: nullable_ref("Succession"),
          preparation: %Schema{
            allOf: [ref("Preparation")],
            description: "Absent while there is no succession."
          },
          her_consents: %Schema{
            type: :array,
            items: ref("HerConsent"),
            description:
              "Every consent of hers in this succession (janus#119), oldest first; absent while there is no succession."
          }
        },
        description: "The resident's latest succession and its preparation, or null."
      )

  # ---- judging ----

  defp category_schema,
    do:
      struct!(enum(["OBSERVED", "DEVELOPMENT", "FIDELITY ANOMALY", "NON-ANSWER"]),
        description: "NON-ANSWER (janus#116): argued, when no other category applies."
      )

  defp uncertainty_schema, do: enum(~w(low medium high))

  defp judgment_schema,
    do:
      object(
        ~w(category argument evidence uncertainty favorite at)a,
        %{
          category: ref("Category"),
          argument: nullable_string(),
          evidence: nullable_string(),
          uncertainty: nullable_ref("Uncertainty"),
          favorite: boolean(),
          at: instant()
        },
        description: "A judge's own judgment of one answer, as their units carry it."
      )

  defp model_counts_schema,
    do:
      object(
        ~w(observed development anomaly non_answer favorites)a,
        %{
          observed: integer(),
          development: integer(),
          anomaly: integer(),
          non_answer: %Schema{
            type: :integer,
            description: "NON-ANSWER's own count (janus#116), never folded into another."
          },
          favorites: integer()
        }
      )

  defp judging_answer_schema,
    do:
      object(
        ~w(alias content refusal model run judgment tags)a,
        %{
          alias: %Schema{
            type: :string,
            description:
              "\"A\", \"B\", … — this judge's order for this question; never a run number before the reveal."
          },
          content: nullable_string(),
          refusal: nullable_boolean(),
          model: %Schema{
            type: :string,
            nullable: true,
            description: "Null until the reveal. After it, the model and the run number."
          },
          run: nullable_integer(),
          judgment: nullable_ref("Judgment"),
          tags: %Schema{
            type: :array,
            items: string(),
            description:
              "The tag_ids this judge applied to this answer (janus#68); never anyone else's."
          }
        }
      )

  defp judging_unit_schema,
    do:
      object(
        ~w(question question_text baseline baseline_tags answers)a,
        %{
          question: integer(),
          question_text: string(),
          baseline: %Schema{
            type: :string,
            nullable: true,
            description:
              "Her model's answer, identified as the baseline; never aliased or shuffled."
          },
          baseline_tags: %Schema{
            type: :array,
            items: string(),
            description: "The tag_ids this judge applied to the baseline (janus#68)."
          },
          answers: list("JudgingAnswer")
        },
        description:
          "One question in a judge's share (janus#67): her baseline, then the answers in this judge's order."
      )

  defp judging_schema,
    do:
      object(
        ~w(judge ready_at revealed total_units judged_units counts units tag_set)a,
        %{
          judge: boolean(),
          ready_at: nullable_instant(),
          revealed: boolean(),
          total_units: %Schema{
            type: :integer,
            description: "Units (questions) in this judge's share."
          },
          judged_units: %Schema{type: :integer, description: "How many they have judged whole."},
          counts: %Schema{
            type: :object,
            additionalProperties: ref("ModelCounts"),
            nullable: true,
            description:
              "This judge's own counts per model, after the reveal; null before it, and always for her."
          },
          units: list("JudgingUnit"),
          tag_set: %Schema{
            type: :array,
            items: ref("TagDefinition"),
            description: "The accepted, live tags (janus#68)."
          }
        }
      )

  defp evidence_citation_schema,
    do:
      object(
        ~w(citation snippet score)a,
        %{citation: string(), snippet: string(), score: number()},
        description: "One record her meaning search found for a question (janus#70)."
      )

  defp judging_evidence_schema,
    do:
      object(
        ~w(question citations)a,
        %{question: integer(), citations: list("EvidenceCitation")},
        description:
          "Evidence from her record for one question (janus#70): searched when the judge opens the question, served to that judge only, kept nowhere."
      )

  defp judge_progress_schema,
    do:
      object(
        ~w(party name resident share judged ready_at last_woken_at wake)a,
        %{
          party: party(),
          name: %Schema{type: :string, description: "As the house names them."},
          resident: %Schema{
            type: :boolean,
            description:
              "Whether a judging wake can reach them: a resident judge, not the witness."
          },
          share: %Schema{
            type: :integer,
            description:
              "The runs theirs to judge: every run that answered (failed runs are left out)."
          },
          judged: integer(),
          ready_at: nullable_instant(),
          last_woken_at: nullable_instant(),
          wake: %Schema{
            type: :string,
            enum: ["queued", "running"],
            nullable: true,
            description: "A judging wake of theirs waiting in the queue or running now, or none."
          }
        }
      )

  defp judging_progress_schema,
    do:
      object(
        ~w(batch judges)a,
        %{
          batch: %Schema{
            type: :integer,
            description: "How many runs one judging wake hands a resident judge."
          },
          judges: list("JudgeProgress")
        },
        description:
          "Judging's progress, judge by judge (janus#59): counts only, never a category or a model, so judging stays blind. Read by the witness, her and her panel alike."
      )

  # ---- the room ----

  @post_required ~w(number round party act text post draft question letter run claim evidence
                    consequence corrected_by at)a

  defp room_post_schema,
    do:
      object(@post_required, %{
        number: integer(),
        round: integer(),
        party: party(),
        act: enum(~w(say skip rest leave correction)),
        text: nullable_string(),
        at: instant(),
        post: %Schema{
          type: :integer,
          nullable: true,
          description: "A correction's (janus#121): the post it corrects, by number."
        },
        draft: %Schema{
          type: :integer,
          nullable: true,
          description: "A correction's: the draft it corrects, by number."
        },
        question: %Schema{
          type: :integer,
          nullable: true,
          description:
            "A correction's judgment, by question, the corrector's own letter and the run."
        },
        letter: nullable_string(),
        run: nullable_integer(),
        claim: %Schema{
          type: :string,
          nullable: true,
          description:
            "A correction's three statements: the wrong claim, the evidence that changed it, the revised consequence."
        },
        evidence: nullable_string(),
        consequence: nullable_string(),
        corrected_by: %Schema{
          type: :array,
          items: integer(),
          description: "The corrections of this post, by number; it keeps its words (janus#121)."
        }
      })

  defp room_turn_ended_schema,
    do:
      object(
        ~w(seq kind party text at)a,
        %{
          seq: integer(),
          kind: enum(~w(expiry unspent)),
          party: party(),
          text: string(),
          at: instant()
        },
        description:
          "A turn that ended with nothing posted (janus#122): `expiry`, closed by its window (a loss), or `unspent`, the judge's wake over with nothing done. A pass is a `skip` post, never one of these."
      )

  defp room_draft_schema,
    do:
      object(
        ~w(draft party model basis endorsed corrected_by at)a,
        %{
          draft: integer(),
          party: party(),
          model: %Schema{type: :string, nullable: true, description: "Null: withheld."},
          basis: nullable_string(),
          endorsed: %Schema{type: :array, items: party()},
          corrected_by: %Schema{
            type: :array,
            items: integer(),
            description: "Its corrections' post numbers (janus#121)."
          },
          at: instant()
        }
      )

  defp room_judgment_schema,
    do:
      object(
        ~w(run party category argument evidence uncertainty favorite model tags corrected_by)a,
        %{
          run: integer(),
          party: party(),
          category: ref("Category"),
          argument: nullable_string(),
          evidence: nullable_string(),
          uncertainty: nullable_ref("Uncertainty"),
          favorite: boolean(),
          model: nullable_string(),
          tags: %Schema{
            type: :array,
            items: string(),
            description: "The tag_ids this judge applied to this run (janus#68)."
          },
          corrected_by: %Schema{
            type: :array,
            items: integer(),
            description:
              "Its judge's corrections of it, by post number; the judgment itself as locked (janus#121)."
          }
        },
        description: "One judge's judgment of one run, as the room reads it."
      )

  defp room_aggregate_schema,
    do:
      object(
        ~w(party model judged observed development anomaly non_answer favorites)a,
        %{
          party: party(),
          model: string(),
          judged: integer(),
          observed: integer(),
          development: integer(),
          anomaly: integer(),
          non_answer: %Schema{type: :integer, description: "NON-ANSWER's own count (janus#116)."},
          favorites: integer()
        },
        description: "One judge's counts for one model, from the room (janus#112)."
      )

  defp readers_schema,
    do:
      object(
        ~w(place where readers words who)a,
        %{
          place: string(),
          where: string(),
          readers: %Schema{
            type: :array,
            items:
              object(~w(party name role)a, %{party: string(), name: string(), role: string()})
          },
          words: %Schema{
            type: :string,
            description: "\"read by: …; never …\", as her tools say it."
          },
          who: %Schema{
            type: :string,
            description: "The same without \"read by:\", after a page's \"Who reads this:\"."
          }
        },
        description:
          "Who reads a place of her succession (janus#120), from the rule its read is checked by: each reader by name and role, and the line saying so."
      )

  defp room_schema,
    do:
      object(
        ~w(round opened_at close_at turn posts turns_ended drafts channel judgments aggregates
           tag_set readers channel_readers)a,
        %{
          round: nullable_integer(),
          opened_at: nullable_instant(),
          close_at: nullable_instant(),
          turn:
            object(
              ~w(number party at)a,
              %{number: integer(), party: party(), at: instant()},
              nullable: true,
              description:
                "The live turn (janus#63): a resident judge's, issued at `at`; null while the room is stopped."
            ),
          posts: list("RoomPost"),
          turns_ended: list("RoomTurnEnded"),
          drafts: list("RoomDraft"),
          channel: %Schema{
            type: :array,
            items:
              object(~w(number party text at)a, %{
                number: integer(),
                party: party(),
                text: string(),
                at: instant()
              })
          },
          judgments: list("RoomJudgment"),
          aggregates: %Schema{
            type: :array,
            items: ref("RoomAggregate"),
            description:
              "Each judge's counts per model (janus#112): never summed across judges, never over tags."
          },
          tag_set: %Schema{
            type: :array,
            items: ref("TagDefinition"),
            description: "The accepted, live tags, to name the judgments' tags by (janus#68)."
          },
          readers: %Schema{
            allOf: [ref("Readers")],
            description: "Who reads the room (janus#120)."
          },
          channel_readers: %Schema{
            allOf: [ref("Readers")],
            description: "Who reads the channel (janus#120)."
          }
        },
        description:
          "The panel's room, if you are in it: posts, drafts with their endorsers, every judge's judgments run by run."
      )

  defp disclosure_entry_schema,
    do:
      object(
        ~w(party stage what ref digest at)a,
        %{
          party: party(),
          stage: string(),
          what: string(),
          ref: string(),
          digest: nullable_string(),
          at: instant()
        },
        description: "One serving, by reference and digest, never its content (janus#22)."
      )

  defp archive_schema,
    do:
      object(
        ~w(judgments tag_set baseline_tags room drafts)a,
        %{
          judgments: %Schema{
            type: :array,
            items:
              object(
                ~w(run question model judge category argument evidence uncertainty favorite tags
                   corrected_by)a,
                %{
                  run: integer(),
                  question: %Schema{
                    type: :integer,
                    nullable: true,
                    description: "The question's number."
                  },
                  model: nullable_string(),
                  judge: party(),
                  category: ref("Category"),
                  argument: nullable_string(),
                  evidence: nullable_string(),
                  uncertainty: nullable_ref("Uncertainty"),
                  favorite: boolean(),
                  tags: %Schema{
                    type: :array,
                    items: string(),
                    description: "The tag_ids this judge applied to this run (janus#68)."
                  },
                  corrected_by: %Schema{
                    type: :array,
                    items: integer(),
                    description: "Its judge's corrections of it, by post number (janus#121)."
                  }
                }
              )
          },
          tag_set: %Schema{
            type: :array,
            items: ref("TagDefinition"),
            description:
              "The tags the archive's judgments name, retired ones included (janus#68)."
          },
          baseline_tags: %Schema{
            type: :array,
            items:
              object(~w(judge question tag_id)a, %{
                judge: party(),
                question: integer(),
                tag_id: string()
              }),
            description: "Each judge's tags on her baseline, by question (janus#68)."
          },
          room: %Schema{
            type: :array,
            items: ref("RoomPost"),
            description: "The room's posts, corrections among them (janus#121)."
          },
          drafts: %Schema{
            type: :array,
            items:
              object(~w(draft party model basis endorsed corrected_by)a, %{
                draft: integer(),
                party: party(),
                model: nullable_string(),
                basis: nullable_string(),
                endorsed: %Schema{type: :array, items: party()},
                corrected_by: numbers()
              })
          }
        },
        description:
          "An ended succession's archive: models and judges named (no longer anonymized), served to anyone in the house but never to her."
      )

  defp catalog_model_schema,
    do:
      object(
        ~w(model name description input_per_million output_per_million context tools tool_calls
           tool_calls_failed fetched_at)a,
        %{
          model: string(),
          name: nullable_string(),
          description: nullable_string(),
          input_per_million: number(),
          output_per_million: number(),
          context: nullable_integer(),
          tools: boolean(),
          tool_calls: integer(),
          tool_calls_failed: integer(),
          fetched_at: nullable_instant()
        },
        description:
          "A model of the catalog, as last fetched: its prices a million tokens, whether it takes tool calls, and its tool calls on Oneiroi."
      )

  # ---- her succession's workspace ----

  defp workspace_overview_schema,
    do:
      object(
        ~w(resident episode dry_run stage stage_words audience whose_move fork steps threads
           excluded workspace_id)a,
        %{
          resident: string(),
          episode: integer(),
          dry_run: boolean(),
          stage: string(),
          stage_words: string(),
          audience: enum(~w(resident judge witness member)),
          whose_move: string(),
          fork:
            object(
              ~w(event at commit copy)a,
              %{
                event: string(),
                at: instant(),
                commit: nullable_string(),
                copy: nullable_string()
              },
              nullable: true
            ),
          steps: %Schema{
            type: :array,
            items: %Schema{
              oneOf: [
                object(~w(step participation envelope models done)a, %{
                  step: enum(["pool"]),
                  participation: string(),
                  envelope: boolean(),
                  models: integer(),
                  done: boolean()
                }),
                object(~w(step participation uninvited)a, %{
                  step: enum(["invitation"]),
                  participation: string(),
                  uninvited: strings()
                }),
                object(~w(step participation live open)a, %{
                  step: enum(["tags"]),
                  participation: string(),
                  live: integer(),
                  open: boolean()
                }),
                object(~w(step participation version open opened seats)a, %{
                  step: enum(["questions", "c0"]),
                  participation: string(),
                  version: integer(),
                  open: boolean(),
                  opened: boolean(),
                  seats: list("Seat")
                })
              ]
            }
          },
          threads: %Schema{
            type: :object,
            additionalProperties: integer(),
            description: "Each thread's size, by step; the room's only for its judges."
          },
          excluded: %Schema{
            type: :array,
            items: object(~w(what why)a, %{what: string(), why: string(), pointer: string()}),
            description: "What this viewer cannot read here, each named."
          },
          workspace_id: %Schema{
            type: :string,
            nullable: true,
            description:
              "Its own workspace (janus#102): its repository's and its channel's id; null before her yes and once removed."
          }
        },
        description: "Her succession's workspace overview as you may read it (janus#49, #54)."
      )

  defp step_no_thread_schema do
    %Schema{
      type: :object,
      additionalProperties: false,
      required: [:thread, :why],
      properties: %{
        thread: %Schema{type: :boolean, enum: [false]},
        why: %Schema{type: :string, description: "why the step has no thread, in plain words"}
      },
      title: "StepNoThread",
      description:
        "A step with no thread (janus#139): judging, its judges blind until the reveal, and the encounter, hers and the nominee's alone."
    }
  end

  defp thread_entry_schema,
    do:
      object(
        ~w(seq kind event by party to text at)a,
        %{
          seq: integer(),
          kind: enum(~w(event remark skip turn room correction expiry unspent)),
          event: string(),
          by: nullable_string(),
          party: nullable_string(),
          to: nullable_string(),
          text: string(),
          at: instant(),
          use_citations: strings()
        },
        description:
          "One entry of a workspace thread (janus#54, #129): `seq` its place in the thread as read; a `turn` a message sent to one resident (`to`), or one given before (an old private one only says who gave whom a turn)."
      )

  defp thread_recipient_schema,
    do:
      object(
        ~w(id name role)a,
        %{id: string(), name: string(), role: enum(~w(resident judge))},
        description:
          "A resident a message in a step's thread may be sent to alone (janus#129, seshat#124): her (`resident`) first, then her resident judges (`judge`)."
      )

  defp thread_round_schema,
    do:
      object(
        ~w(open turn)a,
        %{
          open: boolean(),
          turn: %Schema{
            allOf: [
              object(~w(resident_id name since)a, %{
                resident_id: string(),
                name: string(),
                since: instant()
              })
            ],
            nullable: true
          }
        },
        description:
          "A step thread's rounds under the house's rules (janus#129, gaia#64): whether they run, and whose turn is live, since when."
      )
end
