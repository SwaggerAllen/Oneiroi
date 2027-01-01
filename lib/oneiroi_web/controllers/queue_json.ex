defmodule OneiroiWeb.QueueJSON do
  @moduledoc """
  The shapes the house queue's reads answer with (sunna#80,
  lily:design/queue-ia rev 5), as `OneiroiWeb.QueueController` renders
  them, under the house's routes and a succession workspace's alike
  (sunna#135): the overview, the backlog, waiting on me, the activity
  cards, one task's page and the tasks a document belongs to. Held to
  those answers by `OneiroiWeb.QueueRoutesTest` (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "QueueView" => view(),
      "QueueMember" => member(),
      "QueueActivity" => activity(),
      "QueueLine" => line(),
      "QueueCard" => card(),
      "QueueLaterCard" => later_card(),
      "QueueRecords" => records(),
      "QueueTask" => task(),
      "QueueInput" => input(),
      "QueueWaitBanner" => wait_banner(),
      "QueueDocument" => document(),
      "QueueSpec" => spec(),
      "QueueOverview" => overview(),
      "BacklogEntry" => backlog_entry(),
      "BacklogFinished" => backlog_finished(),
      "QueueBacklog" => backlog(),
      "QueueArranged" => arranged(),
      "QueueSortPreview" => sort_preview(),
      "QueueWaiting" => waiting(),
      "QueueTaskPage" => task_page(),
      "QueueAction" => action(),
      "QueueActions" => actions(),
      "QueueTaskWait" => task_wait(),
      "QueueTaskRef" => task_ref(),
      "QueueMerge" => merge(),
      "QueueMergeFact" => merge_fact(),
      "QueueRangeDiff" => range_diff(),
      "QueueReset" => reset(),
      "QueueQuestion" => question(),
      "QueueQuestionListed" => question_listed(),
      "TaskSessions" => task_sessions(),
      "TaskSessionEntry" => task_session_entry(),
      "TaskWorkerEntry" => task_worker_entry(),
      "TaskRounds" => task_rounds(),
      "TaskRound" => task_round()
    }
  end

  defp task_sessions do
    %Schema{
      title: "TaskSessions",
      description:
        "A task's sessions as the caller sees them on Work's Chat (client#43): an entry for each resident on the task, then the task's worker, or null.",
      type: :object,
      required: [:residents, :worker],
      properties: %{
        residents: %Schema{
          type: :array,
          items: %Reference{"$ref": "#/components/schemas/TaskSessionEntry"}
        },
        worker: %Schema{
          allOf: [%Reference{"$ref": "#/components/schemas/TaskWorkerEntry"}],
          nullable: true
        }
      }
    }
  end

  defp task_session_entry do
    %Schema{
      title: "TaskSessionEntry",
      description:
        "One resident's task session (sunna/work#3, sunna/work#5), decided on the server: `readable` when its words are the caller's to read, `writable` when readable, the task open and she his own resident (with no session yet: when her yes would open hers to him); `locked_reason` the check that says no, null when none does.",
      type: :object,
      required: [:resident_id, :name, :session_key, :state, :readable, :writable, :locked_reason],
      properties: %{
        resident_id: %Schema{type: :string},
        name: %Schema{type: :string, nullable: true},
        session_key: %Schema{type: :string, nullable: true},
        state: %Schema{type: :string, enum: ~w(open none closed)},
        readable: %Schema{type: :boolean},
        writable: %Schema{type: :boolean},
        locked_reason: %Schema{
          type: :string,
          nullable: true,
          enum: ["not_agreed", "opened_before_consent", "other_witness", nil]
        }
      }
    }
  end

  defp task_worker_entry do
    %Schema{
      title: "TaskWorkerEntry",
      description:
        "The task's worker (sunna/coder#3): whose coder, its state and since when. No words and no message box; it is reached by a mention in the thread.",
      type: :object,
      required: [:resident_id, :name, :state, :started_at],
      properties: %{
        resident_id: %Schema{type: :string},
        name: %Schema{type: :string},
        state: %Schema{type: :string, enum: ~w(working released lost)},
        started_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp task_rounds do
    %Schema{
      title: "TaskRounds",
      description:
        "The rounds running in a task's threads (seshat/turns#2), the oldest first; none when nothing runs.",
      type: :object,
      required: [:rounds],
      properties: %{
        rounds: %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/TaskRound"}}
      }
    }
  end

  defp task_round do
    %Schema{
      title: "TaskRound",
      description:
        "One round running in a task's thread (seshat/turns#2): `thread` the thread's path, `pass` its pass, `current` the resident whose turn is out now (null between turns), `by` who started it.",
      type: :object,
      required: [:thread, :round_id, :pass, :current, :started_at, :by],
      properties: %{
        thread: %Schema{type: :string},
        round_id: %Schema{type: :string},
        pass: %Schema{type: :integer},
        current: %Schema{type: :string, nullable: true},
        started_at: %Schema{type: :string, format: :"date-time"},
        by: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp view do
    %Schema{
      title: "QueueView",
      description:
        "An activity's view as the screens read it: ready or waiting (pending, by its layer), or its own status; listening, her own step waiting for named arrivals (sunna#216).",
      type: :string,
      enum: ~w(ready waiting active blocked failed done skipped listening)
    }
  end

  defp member do
    %Schema{
      title: "QueueMember",
      description:
        "A member as the queue names them (`resident:<id>`, `witness:<id>`), with the house's name for them.",
      type: :object,
      additionalProperties: false,
      required: ~w(assignee kind id name builder)a,
      properties: %{
        assignee: %Schema{type: :string},
        kind: %Schema{type: :string, enum: ["resident", "witness"]},
        id: %Schema{type: :string},
        name: %Schema{type: :string},
        builder: %Schema{
          type: :boolean,
          description:
            "A resident with a Claude Code attached, whose Claude Code may build (sunna#117)."
        }
      }
    }
  end

  # The fields an activity and its card share, as the row holds them.
  defp step_fields do
    %{
      slot_wait: %Schema{
        type: :object,
        nullable: true,
        description:
          "Her Claude Code's ready step waiting for a slot of its class (sunna#215): offered by no line, never counted as waiting on her, neither ready nor blocked; its class (code or docs), the class's count and cap, and its words, `waiting for a code slot (4 of 4)`. Null for any other step.",
        additionalProperties: false,
        required: [:class, :count, :cap, :words],
        properties: %{
          class: %Schema{type: :string, enum: ["code", "docs"]},
          count: %Schema{type: :integer},
          cap: %Schema{type: :integer},
          holders: %Schema{type: :array, items: %Schema{type: :string}},
          words: %Schema{type: :string}
        }
      },
      task: %Schema{type: :integer},
      layer: %Schema{type: :integer},
      position: %Schema{type: :integer},
      name: %Schema{
        type: :string,
        nullable: true,
        description:
          "Its name, from the template or the task's fork (sunna#90); null on a task opened before names."
      },
      type: %Schema{type: :string},
      assignee: %Schema{type: :string},
      status: %Schema{type: :string},
      view: ref("QueueView"),
      gated: %Schema{type: :boolean},
      artifact: %Schema{type: :string, nullable: true},
      destination: %Schema{type: :string, nullable: true},
      surface_additions: %Schema{type: :array, items: %Schema{type: :string}},
      surface_additions_by: %Schema{type: :string, nullable: true},
      action: %Schema{type: :string, nullable: true},
      optional: %Schema{type: :boolean},
      throwback: %Schema{type: :string, nullable: true},
      reason: %Schema{type: :string, nullable: true},
      pin: %Schema{type: :string, nullable: true},
      approved_pin: %Schema{type: :string, nullable: true},
      handed_off: %Schema{
        type: :boolean,
        description: "A Claude Code activity handed to it by its resident (sunna#117)."
      },
      awaiting_merge: %Schema{
        type: :boolean,
        description: "An approved pull request review waiting on its merge (sunna#118)."
      },
      awaiting_release: %Schema{
        type: :boolean,
        description:
          "A release step waiting on main to contain the commit that merged its pull request into staging (sunna#161); the platform alone settles it."
      },
      waived_by: %Schema{
        type: :string,
        nullable: true,
        description:
          "The reviewer who waived this review (sunna#180), an assignee string; null when it was not waived. A waived review approves nothing: its approved_pin is null."
      },
      waived_from: %Schema{
        type: :string,
        nullable: true,
        description:
          "The activity whose decision set the standing waiver this review was waived under (sunna#181), or task when the reviewer set it from the task itself (sunna#184); null for the reviewer's own waiver."
      },
      held_by: %Schema{
        type: :array,
        items: %Schema{type: :integer},
        description: "The filings in triage holding its close (sunna/queue#7)."
      },
      held_close: %Schema{
        type: :object,
        nullable: true,
        description:
          "Its close, recorded and waiting (sunna/queue#7, #11): why (triage or spin_off), by whom, when."
      },
      fold_lines: %Schema{
        type: :array,
        items: %Schema{type: :string},
        description: "The lines folds gave it (sunna/queue#9)."
      },
      merge_gate: %Schema{
        type: :string,
        nullable: true,
        description:
          "On a merge's review into staging, why the platform has not merged its pull request yet (sunna#182, brain#169), in words; null when nothing is held."
      },
      asks: %Schema{
        type: :string,
        nullable: true,
        description: "A question's asking step, beside which it sits (sunna#157); null otherwise."
      },
      decision: %Schema{
        type: :string,
        nullable: true,
        description: "The exact decision a question needs (sunna#157); null otherwise."
      },
      routed: %Schema{
        type: :object,
        nullable: true,
        description:
          "A question its resident answerer passed to a witness (sunna#178): who passed it, her note (why it is his decision, and what she recommends) and when; null otherwise.",
        additionalProperties: false,
        required: [:from, :note, :at],
        properties: %{
          from: %Schema{type: :string},
          note: %Schema{type: :string, nullable: true},
          at: %Schema{type: :string, format: :"date-time"}
        }
      },
      note: %Schema{type: :string, nullable: true},
      ready_at: %Schema{type: :string, format: :"date-time", nullable: true},
      updated_at: %Schema{type: :string, format: :"date-time"}
    }
  end

  defp activity do
    props =
      Map.merge(step_fields(), %{
        act_id: %Schema{type: :string},
        plugin: %Schema{
          type: :string,
          nullable: true,
          description:
            "Its plugin, `<key>@<version>` (sunna/queue#27); a row from before reads its type's."
        },
        suggested_reviews: %Schema{
          type: :array,
          items: ref("SuggestedReview"),
          description: "The reviews its plugin suggests, advice only (sunna/queue#29)."
        },
        reopen_refused: %Schema{
          type: :string,
          nullable: true,
          description:
            "Why a reopen of it is refused, by the reopen's own rule (sunna/queue#33): a done step whose plugin refuses a reopen, or one skipped for having nothing to do (sunna/queue#35); null when only later work can hold it."
        },
        settings: %Schema{
          type: :array,
          items: ref("StepSetting"),
          description:
            "Its frozen settings (sunna/queue#36), values only to its holder and the witnesses."
        },
        scheduling_hold: %Schema{type: :string, nullable: true},
        slot: %Schema{
          type: :string,
          nullable: true,
          description: "The template slot it works on (design, pr), or null."
        },
        imported: %Schema{type: :boolean},
        result: %Schema{type: :string, nullable: true},
        binding: %Schema{
          type: :object,
          nullable: true,
          description:
            "Its binding to one of her coder's conversations (sunna#219): live, ended or pending (handed off with none open), the runtime, the conversation's title and key, and where the handoff stands in words: `handed off; addressed to <conversation>, not yet read`, `read in turn <ref>`, `read in turn <ref>, not taken`, `bound conversation ended`. Null when unbound.",
          additionalProperties: false,
          required: [:state, :runtime, :title, :session_key, :words],
          properties: %{
            state: %Schema{type: :string, enum: ~w(live ended pending)},
            attempt_id: %Schema{type: :string, nullable: true},
            delivery: %Schema{
              type: :object,
              nullable: true,
              required: [:status, :at],
              properties: %{
                status: %Schema{type: :string},
                at: %Schema{type: :string, format: :"date-time", nullable: true}
              },
              additionalProperties: false
            },
            runtime: %Schema{type: :string, nullable: true},
            title: %Schema{type: :string, nullable: true},
            session_key: %Schema{type: :string, nullable: true},
            words: %Schema{type: :string, nullable: true}
          }
        },
        source: %Schema{
          type: :object,
          nullable: true,
          description:
            "A block's source (sunna#219): for a block by her coder's usage limit, kind `limit`, the conversation's key, the turn, the runtime and its reset; null otherwise.",
          additionalProperties: true
        },
        delegations: %Schema{
          type: :array,
          nullable: true,
          description:
            "Her secondary's runs for the step, oldest first (sunna#218); on the task page alone, null elsewhere and for a step no coder holds.",
          items: %Schema{
            type: :object,
            additionalProperties: false,
            properties: %{
              delegation_id: %Schema{type: :string},
              runtime: %Schema{type: :string},
              model: %Schema{type: :string, nullable: true},
              outcome: %Schema{type: :string, nullable: true},
              reason: %Schema{type: :string, nullable: true},
              started_at: %Schema{type: :string, format: :"date-time"},
              ended_at: %Schema{type: :string, format: :"date-time", nullable: true},
              turn_ref: %Schema{type: :string},
              worktree: %Schema{type: :string, nullable: true},
              brief: %Schema{type: :string, nullable: true},
              final_message: %Schema{type: :string, nullable: true}
            }
          }
        }
      })

    %Schema{
      title: "QueueActivity",
      description: "One activity of a task, as its row holds it, with whether its type is gated.",
      type: :object,
      additionalProperties: false,
      required: Map.keys(props),
      properties: Map.put(props, :artifact_target, citation_target())
    }
  end

  defp citation_target do
    %Schema{
      type: :object,
      nullable: true,
      additionalProperties: false,
      description: "The stored citation's target, independent of its pin.",
      required: [:scope, :kind, :ref],
      properties: %{
        scope: %Schema{type: :string},
        kind: %Schema{type: :string},
        ref: %Schema{type: :string}
      }
    }
  end

  defp line do
    %Schema{
      title: "QueueLine",
      description:
        "Where the holder's work line stands for a card (2026-11-23): running this step (since when), busy with another, or resting with its reason.",
      type: :object,
      additionalProperties: false,
      required: [:state],
      properties: %{
        state: %Schema{type: :string, enum: ["running", "busy", "resting"]},
        since: %Schema{type: :string, format: :"date-time", nullable: true},
        other: %Schema{type: :string, description: "busy: the act it runs instead"},
        run_id: %Schema{
          type: :string,
          description: "running: the run's id, its conversation's key (sunna#169)"
        },
        reason: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp card_fields,
    do:
      Map.merge(step_fields(), %{
        plugin: %Schema{
          type: :string,
          nullable: true,
          description: "Its plugin, `<key>@<version>` (sunna/queue#27)."
        },
        triage: %Schema{
          type: :string,
          nullable: true,
          description: "Its task's triage (sunna/queue#6); open holds it from every line."
        },
        scheduled_checkin: %Schema{
          type: :boolean,
          description: "Whether the check-in schedule starts this activity."
        },
        session: %Schema{
          type: :boolean,
          description:
            "Whether it is a delegated session's step (sunna#264), first in the one order when ready (sunna#265)."
        },
        retired_labels: %Schema{type: :array, items: %Schema{type: :string}},
        labels: %Schema{type: :array, items: %Schema{type: :string}},
        priority: %Schema{
          type: :integer,
          nullable: true,
          description: "1 (Now) to 5 (Maybe never), or null for no priority (sunna/queue#16)."
        },
        mark: mark(),
        batch: %Schema{type: :integer, nullable: true},
        batch_rule: %Schema{type: :string, nullable: true},
        act: %Schema{type: :string},
        line: %Schema{
          allOf: [ref("QueueLine")],
          nullable: true,
          description:
            "The holder's work line, for a resident's (or her Claude Code's) step; null for a witness's."
        },
        task_waits: %Schema{
          type: :array,
          description:
            "The tasks its task waits on (sunna#144): a ready step of a task that waits is offered by no line, and reads waits on task #n.",
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:number, :title],
            properties: %{number: %Schema{type: :integer}, title: %Schema{type: :string}}
          }
        },
        order: %Schema{
          type: :object,
          additionalProperties: false,
          description:
            "Its place in the one order (sunna#143): its task's backlog entry (0-based over the whole backlog; null when in none), its place in a batch (null when loose), whether the entry is open, and its layer and position.",
          required: [:entry, :batch_place, :open, :layer, :position],
          properties: %{
            entry: %Schema{type: :integer, nullable: true},
            batch_place: %Schema{type: :integer, nullable: true},
            open: %Schema{type: :boolean},
            layer: %Schema{type: :integer},
            position: %Schema{type: :integer}
          }
        },
        explanation: %Schema{
          type: :string,
          nullable: true,
          description:
            "Its place in the one order in words (sunna#143), as `backlog #2 · batch place 1 · layer 2`, `not scheduled — its backlog entry is closed`, `waits on task #4`, `waiting for a code slot (4 of 4)` (sunna#215) or `waits on 163.1/q1` (sunna#225); null for a step not ready or active."
        },
        taken_at: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description:
            "When an active step was last taken (sunna#148): its latest take, never a reopen; null when it was not taken (active since it was ready) or is not active."
        },
        answered_at: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description:
            "When a question was answered (client#34): its finish, the answer (sunna#157); null for an open question and any other step."
        },
        listen: %Schema{
          type: :object,
          nullable: true,
          description:
            "A listening step's open listen (sunna#216): what it waits for (each event's kind, research, oracle, external or reply, and number), when it began and its deadline; null for every other step.",
          additionalProperties: false,
          required: [:id, :events, :started_at, :deadline_at],
          properties: %{
            id: %Schema{type: :string},
            events: %Schema{
              type: :array,
              items: %Schema{
                type: :object,
                required: [:kind, :number],
                properties: %{
                  kind: %Schema{type: :string, enum: ~w(research oracle external reply)},
                  number: %Schema{type: :integer}
                }
              }
            },
            started_at: %Schema{type: :string, format: :"date-time"},
            deadline_at: %Schema{type: :string, format: :"date-time"}
          }
        },
        rest: %Schema{
          type: :object,
          nullable: true,
          description:
            "A ready or active step resting on its own open questions (sunna#225): its run ended with them open, so no line offers or wakes it until they are answered or withdrawn, or something else arrives for it. Since when, and the open questions by citation. Null for every other step.",
          additionalProperties: false,
          required: [:since, :questions],
          properties: %{
            since: %Schema{type: :string, format: :"date-time"},
            questions: %Schema{type: :array, items: %Schema{type: :string}},
            asked: %Schema{
              type: :array,
              description:
                "The same open questions, each with its answerer (sunna/queue#48): who the step waits on.",
              items: %Schema{
                type: :object,
                additionalProperties: false,
                required: [:citation, :answerer],
                properties: %{citation: %Schema{type: :string}, answerer: %Schema{type: :string}}
              }
            },
            waits_on: %Schema{
              type: :array,
              description:
                "The tasks its task waits on, of either kind (sunna/queue#55), when it rests on those.",
              items: %Schema{type: :integer}
            }
          }
        },
        task_title: %Schema{type: :string},
        project: %Schema{type: :string},
        owner: %Schema{type: :string}
      })

  defp card do
    %Schema{
      title: "QueueCard",
      description:
        "An activity as a card: its own fields plus its task's, its place in the one order (sunna#143), what its task waits on (sunna#144), when it was taken (sunna#148), when a question was answered, and its holder's work line.",
      type: :object,
      additionalProperties: false,
      required:
        Map.keys(card_fields()) --
          [
            :retired_labels,
            :labels,
            :priority,
            :mark,
            :batch,
            :batch_rule,
            :plugin,
            :held_by,
            :held_close,
            :fold_lines
          ],
      properties: card_fields()
    }
  end

  defp later_card do
    props =
      Map.put(card_fields(), :until, %Schema{
        type: :string,
        description:
          "What has to open or end first (sunna#191): `task #12's layer 3 opens`, `task #4 is complete (sunna#144)`, `a code slot frees: waiting for a code slot (4 of 4)` (sunna#215), `its pull request merges`, `it is unblocked: <reason>`, `research #12 arrives, or its deadline passes at <instant>` (sunna#216), `163.1/q1 is answered or withdrawn, or something else arrives for it (sunna#225)`."
      })

    %Schema{
      title: "QueueLaterCard",
      description:
        "A card that will come to the member later (sunna#191's second group), never counted, with what opens it.",
      type: :object,
      additionalProperties: false,
      required:
        Map.keys(props) --
          [
            :retired_labels,
            :labels,
            :priority,
            :mark,
            :batch,
            :batch_rule,
            :plugin,
            :held_by,
            :held_close,
            :fold_lines
          ],
      properties: props
    }
  end

  defp records do
    pin = %Schema{
      type: :object,
      additionalProperties: false,
      required: [:citation, :pin, :why],
      properties: %{
        citation: %Schema{type: :string, description: "The record at its operative pin."},
        pin: %Schema{
          type: :string,
          nullable: true,
          description: "Null when it names none: the head the open step reads, or its current."
        },
        why: %Schema{type: :string, description: "Why this pin is the operative one, in words."}
      }
    }

    superseded = %Schema{
      type: :object,
      additionalProperties: false,
      required: [:citation, :pin, :superseded_by],
      properties: %{
        citation: %Schema{type: :string},
        pin: %Schema{type: :string},
        superseded_by: %Schema{
          type: :string,
          description: "The pin after it (the operative one for the newest), or `the head`."
        }
      }
    }

    record = %Schema{
      type: :object,
      additionalProperties: false,
      required: [:key, :slot, :role, :operative, :superseded, :attached, :matched_by],
      properties: %{
        key: %Schema{
          type: :string,
          description:
            "The document's key, its path without the pin (sunna#108), or `slot:<name>` for a slot not yet filled."
        },
        slot: %Schema{type: :string, nullable: true},
        role: %Schema{
          type: :string,
          nullable: true,
          description:
            "Its slot's name, an attached role (`source`), `worked on`, or `review` in review evidence."
        },
        target: citation_target(),
        operative: pin,
        superseded: %Schema{
          type: :array,
          items: superseded,
          description: "Its earlier pins, newest first."
        },
        attached: %Schema{type: :boolean, description: "Attached to the task (sunna#91)."},
        matched_by: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description:
            "The members holding a ready or active step on it in the task's open layer, a resident's Claude Code as her."
        }
      }
    }

    %Schema{
      title: "QueueRecords",
      description:
        "Work's Records (client#35): each task's records by group, each led by its operative pin with its superseded pins beneath; `may_move` the caller's right to add, change and detach its documents (sunna#91).",
      type: :object,
      additionalProperties: false,
      required: [:tasks],
      properties: %{
        tasks: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:number, :title, :owner, :may_move, :groups],
            properties: %{
              number: %Schema{type: :integer},
              title: %Schema{type: :string},
              owner: %Schema{type: :string},
              labels: %Schema{type: :array, items: %Schema{type: :string}},
              priority: %Schema{
                type: :integer,
                nullable: true,
                description:
                  "1 (Now) to 5 (Maybe never), or null for no priority (sunna/queue#16)."
              },
              mark: mark(),
              may_move: %Schema{type: :boolean},
              earlier: history_lines(),
              groups: %Schema{
                type: :array,
                items: %Schema{
                  type: :object,
                  additionalProperties: false,
                  required: [:group, :records],
                  properties: %{
                    group: %Schema{
                      type: :string,
                      enum: ["proposal", "review_evidence", "pr", "supporting"]
                    },
                    records: %Schema{type: :array, items: record}
                  }
                }
              }
            }
          }
        }
      }
    }
  end

  defp wait_banner do
    %Schema{
      title: "QueueWaitBanner",
      description:
        "A waiting task's banner (client#90): what its waits hold now, in words the card and the pages show as they are.",
      type: :object,
      additionalProperties: false,
      required: [:state, :words, :waits, :steps, :stuck],
      properties: %{
        state: %Schema{
          type: :string,
          enum: [
            "unstarted",
            "started",
            "close_held",
            "settled_outside",
            "release_held",
            "completion_held"
          ]
        },
        words: %Schema{type: :string},
        waits: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:number, :title, :spin_off],
            properties: %{
              number: %Schema{type: :integer},
              title: %Schema{type: :string},
              spin_off: %Schema{type: :boolean}
            }
          }
        },
        steps: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "The steps the words name."
        },
        stuck: %Schema{
          type: :array,
          description: "Each blocked or failed step, shown beside the banner and styled apart.",
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:act, :words],
            properties: %{act: %Schema{type: :string}, words: %Schema{type: :string}}
          }
        }
      }
    }
  end

  defp input do
    %Schema{
      title: "QueueInput",
      description:
        "One thing a task waits on from a person (sunna/queue#48): a step resting on its open question, a step's finish held by a filing in triage, the task's questionable mark, or its own spin-off in triage.",
      type: :object,
      additionalProperties: false,
      required: [:kind, :act, :question, :task, :who],
      properties: %{
        kind: %Schema{type: :string, enum: ["question", "triage", "mark", "spin_off"]},
        act: %Schema{
          type: :string,
          nullable: true,
          description: "The step waiting (question, triage); null for the task's own."
        },
        question: %Schema{
          type: :string,
          nullable: true,
          description: "The open question's citation (question)."
        },
        task: %Schema{
          type: :integer,
          nullable: true,
          description: "The filing holding the finish (triage) or the spin-off (spin_off)."
        },
        who: %Schema{
          type: :string,
          nullable: true,
          description:
            "Who answers: the question's or the mark's answerer; null where triage decides (a witness, or a resident, sunna/queue#12)."
        }
      }
    }
  end

  defp mark do
    %Schema{
      type: :object,
      nullable: true,
      required: ~w(marker answerer question concerns merges at)a,
      properties: %{
        marker: %Schema{type: :string},
        answerer: %Schema{type: :string},
        question: %Schema{type: :string},
        at: %Schema{type: :string},
        concerns: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            required: [:by, :at, :concern],
            properties: %{
              by: %Schema{type: :string},
              at: %Schema{type: :string},
              concern: %Schema{type: :string}
            }
          }
        },
        merges: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            properties: %{
              pr: %Schema{type: :string},
              sha: %Schema{type: :string},
              base: %Schema{type: :string, nullable: true}
            }
          }
        },
        referral: %Schema{
          type: :object,
          nullable: true,
          properties: %{
            by: %Schema{type: :string},
            note: %Schema{type: :string},
            outcome: %Schema{type: :string, nullable: true},
            recommendation: %Schema{type: :string}
          }
        }
      }
    }
  end

  defp task do
    %Schema{
      title: "QueueTask",
      description: "A task of the house queue.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(number project slug title outcome owner index_doc template template_version forked links
           status open_layer opened_by opened_at completed_at archived_at note closed source_task
           source_act resolve_conflicts bounces escalated schedule timing)a,
      properties: %{
        schedule: %Schema{
          allOf: [ref("TaskSchedule")],
          nullable: true,
          description:
            "The schedule that opened it (sunna/checkins#3): no backlog place; null for any task opened otherwise."
        },
        timing: %Schema{allOf: [ref("TaskTiming")], nullable: true},
        labels: %Schema{type: :array, items: %Schema{type: :string}},
        priority: %Schema{
          type: :integer,
          nullable: true,
          description: "1 (Now) to 5 (Maybe never), or null for no priority (sunna/queue#16)."
        },
        mark: mark(),
        input: %Schema{
          type: :array,
          description:
            "What it waits on from a person (sunna/queue#48), derived and never stored: empty when nothing.",
          items: ref("QueueInput")
        },
        blocked: %Schema{
          allOf: [ref("QueueWaitBanner")],
          nullable: true,
          description:
            "What its waits on other tasks are doing, in the server's words (client#90, sunna/queue#55): null when it waits on none."
        },
        batch: %Schema{type: :integer, nullable: true},
        batch_rule: %Schema{type: :string, nullable: true},
        number: %Schema{type: :integer},
        project: %Schema{type: :string},
        slug: %Schema{type: :string},
        title: %Schema{type: :string},
        outcome: %Schema{type: :string},
        owner: %Schema{type: :string},
        index_doc: %Schema{type: :string, nullable: true},
        template: %Schema{type: :string, nullable: true},
        template_version: %Schema{
          type: :integer,
          nullable: true,
          description:
            "The version of its template it was opened from or reset onto, on its own record (sunna#90, #205)."
        },
        resolve_conflicts: %Schema{
          type: :boolean,
          description:
            "On a doc-to-pr version with resolve-conflicts, so its pull request is the merge pass's (sunna#198, #199)."
        },
        bounces: %Schema{
          type: :integer,
          description: "Its returns for conflict or failing checks (sunna#203)."
        },
        escalated: %Schema{
          type: :boolean,
          description: "Its third return escalated it to the witness (sunna#203)."
        },
        forked: %Schema{
          type: :boolean,
          description:
            "Its layers edited since it opened: it runs its own copy of the template (sunna#90)."
        },
        links: %Schema{type: :array, items: %Schema{type: :string}},
        status: %Schema{type: :string, enum: ["open", "complete", "dropped"]},
        documents: %Schema{
          type: :array,
          items: ref("QueueDocument"),
          description:
            "What it works on and what is attached (sunna#91): an unfilled slot has no citation. On the overview and its page; not on waiting's owned tasks."
        },
        open_layer: %Schema{type: :integer, nullable: true},
        opened_by: %Schema{type: :string},
        opened_at: %Schema{type: :string, format: :"date-time"},
        completed_at: %Schema{type: :string, format: :"date-time", nullable: true},
        archived_at: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description:
            "Archived as made by mistake (sunna#120): out of every list, read still by its number."
        },
        note: %Schema{type: :string, nullable: true},
        source_task: %Schema{
          type: :integer,
          nullable: true,
          description: "The task an adjacent discovery was found in (sunna/queue#5), or null."
        },
        triage: %Schema{
          type: :string,
          nullable: true,
          description:
            "Its triage (sunna/queue#6): open (in triage), accepted, dropped, folded or withdrawn; null for a task triage never covered."
        },
        filing: %Schema{
          type: :object,
          nullable: true,
          description:
            "What its filing recorded (sunna/queue#7): conversation, surface, filer, the step it is attached to or what it named, its proposed batch and labels, whether its source waits on it."
        },
        triage_decision: %Schema{
          type: :object,
          nullable: true,
          description:
            "Its one triage decision: what, by whom, from which conversation, its note."
        },
        triage_decided_at: %Schema{type: :string, format: :"date-time", nullable: true},
        owes: %Schema{
          type: :object,
          nullable: true,
          description:
            "The folded work its steps owe (sunna/queue#10): step to the filings it owes."
        },
        source_act: %Schema{
          type: :string,
          nullable: true,
          description: "The activity it was found in (sunna#156), or null."
        },
        closed: %Schema{
          type: :string,
          nullable: true,
          description:
            "A closed task's line (sunna#147), each note from its own event: `complete: every layer done or skipped`, `dropped: <note>`, `dropped at archiving: <note>`, each with ` · archived: <note>` when archived; null while open."
        }
      }
    }
  end

  defp document do
    %Schema{
      title: "QueueDocument",
      description:
        "One of a task's documents (sunna#91): its role is a slot's name, `source`, or `worked on`.",
      type: :object,
      additionalProperties: false,
      required: [:role, :citation, :key, :attached],
      properties: %{
        role: %Schema{type: :string},
        citation: %Schema{type: :string, nullable: true},
        key: %Schema{type: :string},
        attached: %Schema{type: :boolean}
      }
    }
  end

  defp spec do
    %Schema{
      title: "QueueSpec",
      description:
        "One activity of a template's layers: a starter's as the platform ships it, a house template's as it was defined (each key present then).",
      type: :object,
      additionalProperties: false,
      required: [:type],
      properties: %{
        name: %Schema{type: :string, nullable: true},
        type: %Schema{type: :string},
        role: %Schema{type: :string, nullable: true},
        assignee: %Schema{type: :string, nullable: true},
        artifact: %Schema{type: :string, nullable: true},
        destination: %Schema{type: :string, nullable: true},
        action: %Schema{type: :string, nullable: true},
        surface_additions: %Schema{type: :array, items: %Schema{type: :string}},
        surface_additions_by: %Schema{type: :string, nullable: true},
        optional: %Schema{type: :boolean},
        throwback: %Schema{type: :string, nullable: true},
        plugin: %Schema{
          type: :string,
          nullable: true,
          description: "Its plugin, `<key>@<version>` (sunna/queue#27)."
        },
        settings: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: true,
          description: "Its settings as the template gives them (sunna/queue#36)."
        }
      }
    }
  end

  defp layers,
    do: %Schema{type: :array, items: %Schema{type: :array, items: ref("QueueSpec")}}

  defp overview do
    %Schema{
      title: "QueueOverview",
      description:
        "The house queue's overview: whether it is paused, the members, the projects, the templates (and the starters the platform ships), and the tasks open first.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(household_id me paused paused_at parallel members projects templates starters tasks)a,
      properties: %{
        labels: %Schema{
          type: :object,
          additionalProperties: %Schema{
            type: :object,
            properties: %{meaning: %Schema{type: :string}, retired: %Schema{type: :boolean}}
          }
        },
        household_id: %Schema{type: :string},
        me: %Schema{type: :string},
        paused: %Schema{
          type: :boolean,
          description: "The house queue's one switch (sunna#94): it runs unless paused."
        },
        paused_at: %Schema{type: :string, format: :"date-time", nullable: true},
        parallel: household_parallel(),
        members: %Schema{type: :array, items: ref("QueueMember")},
        projects: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: ~w(slug name owner status opened_at closed_at note)a,
            properties: %{
              slug: %Schema{type: :string},
              name: %Schema{type: :string},
              owner: %Schema{type: :string},
              status: %Schema{type: :string, enum: ["open", "closed"]},
              opened_at: %Schema{type: :string, format: :"date-time"},
              closed_at: %Schema{type: :string, format: :"date-time", nullable: true},
              note: %Schema{type: :string, nullable: true}
            }
          }
        },
        templates: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:name, :title, :layers, :defined_at],
            properties: %{
              name: %Schema{type: :string},
              title: %Schema{type: :string},
              layers: layers(),
              defined_at: %Schema{type: :string, format: :"date-time"}
            }
          }
        },
        starters: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:name, :title, :layers],
            properties: %{
              name: %Schema{type: :string},
              title: %Schema{type: :string},
              layers: layers()
            }
          }
        },
        tasks: %Schema{type: :array, items: ref("QueueTask")},
        waiting_on_input: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:count, :tasks],
          description:
            "The open tasks waiting on someone's input (sunna/queue#48): how many, and their numbers in the tasks' order.",
          properties: %{
            count: %Schema{type: :integer},
            tasks: %Schema{type: :array, items: %Schema{type: :integer}}
          }
        }
      }
    }
  end

  # The household's M and its bounds (sunna#265, #179); null on a
  # succession workspace's queue, which has none.
  defp household_parallel do
    %Schema{
      type: :object,
      nullable: true,
      additionalProperties: false,
      required: ~w(m platform_ceiling residents house_max household_live)a,
      description:
        "The household's M, the most work runs live at once across its residents, with its bounds (sunna#162, #179); null on a succession workspace's queue.",
      properties: %{
        m: %Schema{
          type: :integer,
          nullable: true,
          description:
            "M, its witness's; null when unset, each resident's line running on its own."
        },
        platform_ceiling: %Schema{
          type: :integer,
          description:
            "The platform's default (SUNNA_WORK_PARALLEL_RUNS): the least M may be, and the ceiling on N while M is unset."
        },
        residents: %Schema{
          type: :integer,
          description: "The household's resident count: the least M may be."
        },
        house_max: %Schema{
          type: :integer,
          description: "The most M may be (SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX)."
        },
        household_live: %Schema{
          type: :integer,
          description: "The household's live runs now, across its residents."
        }
      }
    }
  end

  defp sort_preview do
    number = %Schema{type: :integer}
    path = %Schema{type: :array, items: number}
    paths = %Schema{type: :array, items: path}

    leftover = %Schema{
      type: :object,
      additionalProperties: false,
      required: [:task, :on, :reason],
      properties: %{
        task: number,
        on: number,
        reason: %Schema{type: :string, enum: ~w(complete dropped release)}
      }
    }

    %Schema{
      title: "QueueSortPreview",
      type: :object,
      additionalProperties: false,
      required: ~w(batch members waits leftovers proposed cycles reasons)a,
      properties: %{
        batch: number,
        members: path,
        waits: paths,
        leftovers: %Schema{type: :array, items: leftover},
        proposed: %{path | nullable: true},
        cycles: paths,
        reasons: paths
      }
    }
  end

  defp last_sort do
    path = %Schema{type: :array, items: %Schema{type: :integer}}

    %Schema{
      type: :object,
      nullable: true,
      additionalProperties: false,
      required: ~w(batch before after actor at)a,
      properties: %{
        batch: %Schema{type: :integer},
        before: path,
        after: path,
        actor: %Schema{type: :string},
        at: %Schema{type: :string}
      }
    }
  end

  defp backlog_entry do
    %Schema{
      title: "BacklogEntry",
      description:
        "An entry of the backlog (sunna#103), in priority order, open or closed, the top always open: a batch with its tasks in order, or a task in no batch.",
      oneOf: [
        %Schema{
          type: :object,
          additionalProperties: false,
          required: ~w(kind number name open top tasks)a,
          properties: %{
            last_sort: last_sort(),
            batch_kind: %Schema{type: :string},
            rule: %Schema{type: :string, nullable: true},
            retired: %Schema{type: :array, items: %Schema{type: :string}},
            saved_by: %Schema{type: :string, nullable: true},
            saved_at: %Schema{type: :string, nullable: true},
            kind: %Schema{type: :string, enum: ["batch"]},
            number: %Schema{type: :integer},
            name: %Schema{type: :string, nullable: true},
            open: %Schema{type: :boolean},
            top: %Schema{type: :boolean},
            tasks: %Schema{type: :array, items: %Schema{type: :integer}}
          }
        },
        %Schema{
          type: :object,
          additionalProperties: false,
          required: ~w(kind number open top)a,
          properties: %{
            kind: %Schema{type: :string, enum: ["task"]},
            number: %Schema{type: :integer},
            open: %Schema{type: :boolean},
            top: %Schema{type: :boolean}
          }
        }
      ]
    }
  end

  defp backlog_finished do
    %Schema{
      title: "BacklogFinished",
      description:
        "What finished (sunna#234), a task done or dropped with its batch at the time.",
      type: :object,
      additionalProperties: false,
      required: ~w(kind number status batch at)a,
      properties: %{
        batch_deleted: %Schema{type: :boolean},
        kind: %Schema{type: :string, enum: ["task"]},
        number: %Schema{type: :integer},
        status: %Schema{type: :string, enum: ["complete", "dropped"]},
        batch: %Schema{type: :integer, nullable: true},
        at: %Schema{type: :string, format: :"date-time"}
      }
    }
  end

  defp backlog do
    %Schema{
      title: "QueueBacklog",
      description:
        "The backlog (sunna#103): the open entries in priority order, and what finished, newest first.",
      type: :object,
      additionalProperties: false,
      required: [:entries, :finished, :revision],
      properties: %{
        revision: %Schema{type: :string},
        entries: %Schema{type: :array, items: ref("BacklogEntry")},
        finished: %Schema{type: :array, items: ref("BacklogFinished")}
      }
    }
  end

  defp arranged do
    %Schema{
      title: "QueueArranged",
      description:
        "An arrangement or a sort's Apply, answered with the backlog it wrote (sunna/backlog#14): its entries in the order and its revision, the one the next arrangement names. What finished is not in it: no arrangement changes it.",
      type: :object,
      additionalProperties: false,
      required: [:ok, :backlog],
      properties: %{
        ok: %Schema{type: :boolean, enum: [true]},
        backlog: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:entries, :revision],
          properties: %{
            revision: %Schema{type: :string},
            entries: %Schema{type: :array, items: ref("BacklogEntry")}
          }
        }
      }
    }
  end

  defp waiting do
    %Schema{
      title: "QueueWaiting",
      description:
        "Waiting on me (§2.2): who's ready and active activities in the one order (sunna#143); those ready in a closed backlog entry, not scheduled; the later ones, those of a task waiting on another (sunna#144) and the blocked ones; and the tasks who owns with their next action.",
      type: :object,
      additionalProperties: false,
      required: [:who, :now, :questions, :ready, :not_scheduled, :later, :owned],
      properties: %{
        marks: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            required: [:number, :title, :mark],
            properties: %{
              number: %Schema{type: :integer},
              title: %Schema{type: :string},
              mark: mark()
            }
          }
        },
        who: %Schema{type: :string},
        questions: %Schema{
          type: :array,
          items: ref("QueueQuestionListed"),
          description:
            "The open questions who answers (sunna#191, #197): in the first group with `now`, counted once each, the longest open first."
        },
        now: %Schema{
          type: :array,
          items: ref("QueueCard"),
          description:
            "Needs who's decision or action now (sunna#191), the only group counted with `questions`: their ready or active steps in an open layer, a review only while it can be decided, a resident's Claude Code's counting as hers; in the one order."
        },
        ready: %Schema{
          type: :array,
          items: ref("QueueCard"),
          description: "Kept until the screens move to `now`: who's own ready and active steps."
        },
        not_scheduled: %Schema{type: :array, items: ref("QueueCard")},
        later: %Schema{
          type: :array,
          items: ref("QueueLaterCard"),
          description:
            "Will come to who later (sunna#191), never counted: later layers, a task waiting on another (sunna#144), and the blocked, failed and those waiting on a merge or a release."
        },
        owned: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:task, :next],
            properties: %{
              task: ref("QueueTask"),
              next: %Schema{allOf: [ref("QueueActivity")], nullable: true}
            }
          }
        }
      }
    }
  end

  defp task_page do
    %Schema{
      title: "QueueTaskPage",
      description:
        "One task's page (§2.4): the task (its closed line, sunna#147), its layers of activities in order, the tasks it waits on and those waiting on it (sunna#144), and its history oldest first.",
      type: :object,
      additionalProperties: false,
      required: [
        :task,
        :layers,
        :waits_on,
        :waiting_tasks,
        :history,
        :frozen,
        :successors,
        :waivers,
        :counts,
        :thread,
        :resets,
        :merge,
        :questions,
        :gates
      ],
      properties: %{
        task: ref("QueueTask"),
        actions: %Schema{
          allOf: [ref("QueueActions")],
          nullable: true,
          description:
            "What the caller may do on the task, its steps and its questions (sunna/queue#22), each action from the one check its command runs; absent or null, the page shows no actions and says so (client#53)."
        },
        folders: %Schema{
          type: :object,
          additionalProperties: %Schema{
            type: :array,
            items: %Schema{
              type: :object,
              additionalProperties: true,
              required: [:path],
              properties: %{
                path: %Schema{type: :string},
                title: %Schema{type: :string, nullable: true},
                bytes: %Schema{type: :integer, nullable: true}
              }
            }
          },
          description:
            "Each step whose artifact is a folder citation, by its act id: the folder's listing at its pin, path, title and bytes (A45)."
        },
        gates: %Schema{
          allOf: [ref("GateSheet")],
          nullable: true,
          description: "Its gate sheet (sunna/queue#29, #30), as the viewer may act on it."
        },
        priority: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:offered, :reason],
          description:
            "Whether the task's page offers the viewer its priority control (client#59, sunna/queue#46), by the check task_priority itself runs, and why not; null on a succession's queue.",
          properties: %{
            offered: %Schema{type: :boolean},
            reason: %Schema{type: :string, nullable: true}
          }
        },
        restore: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:offered, :reason],
          description:
            "Whether a dropped task's page offers Restore to the viewer (client#59, sunna/queue#19), and why not; null for a task not dropped and on a succession's queue.",
          properties: %{
            offered: %Schema{type: :boolean},
            reason: %Schema{type: :string, nullable: true}
          }
        },
        resets: %Schema{
          type: :array,
          items: ref("QueueReset"),
          description: "Its resets by a witness, oldest first (sunna#205, #206)."
        },
        merge: %Schema{
          allOf: [ref("QueueMerge")],
          nullable: true,
          description:
            "Its merge pass (sunna#201 to #204); null for a task not on doc-to-pr's resolve-conflicts version."
        },
        questions: %Schema{
          type: :array,
          items: ref("QueueQuestion"),
          description:
            "Every question of the task (sunna#197), in asking order: each beside its asking step (`asks`), never a row in the layers."
        },
        thread: %Schema{
          type: :string,
          description:
            "The task's one thread's path (seshat#128), opened on its first reply when not yet."
        },
        counts: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:chat_unread, :open_questions],
          description:
            "What the task's links carry (client#85): the caller's unread in its threads, and its open questions.",
          properties: %{
            chat_unread: %Schema{type: :integer},
            open_questions: %Schema{type: :integer}
          }
        },
        waivers: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description:
            "Who holds a standing waiver on the task (sunna#181, #184): each reviewer whose reviews on it are waived as they become ready."
        },
        frozen: %Schema{
          type: :object,
          nullable: true,
          description:
            "A task with a decision transfer: its frozen proposal (sunna#152), the approval nearest before the transfer, its review, document and pin; null when there is none yet.",
          additionalProperties: false,
          required: [:act, :artifact, :pin],
          properties: %{
            act: %Schema{type: :string},
            artifact: %Schema{type: :string, nullable: true},
            pin: %Schema{type: :string}
          }
        },
        successors: %Schema{
          type: :object,
          nullable: true,
          description:
            "Its decision transfer's successor documents (sunna#152): the transfer's finish note naming them and its pull request; null until the transfer is done.",
          additionalProperties: false,
          required: [:act, :note, :pr],
          properties: %{
            act: %Schema{type: :string},
            note: %Schema{type: :string, nullable: true},
            pr: %Schema{type: :string, nullable: true}
          }
        },
        layers: %Schema{type: :array, items: %Schema{type: :array, items: ref("QueueActivity")}},
        waits_on: %Schema{type: :array, items: ref("QueueTaskWait")},
        waiting_tasks: %Schema{type: :array, items: ref("QueueTaskWait")},
        history:
          history_lines(%{
            id: %Schema{type: :integer},
            event_number: %Schema{type: :integer, nullable: true},
            ordinal: %Schema{type: :integer, nullable: true}
          })
      }
    }
  end

  defp action do
    %Schema{
      title: "QueueAction",
      description:
        "One action the caller may take (sunna/queue#22): enabled when the command would be accepted now; else every reason that holds, the questionable mark first, then an open question, then the state, each the refusal the command gives, in its words. An action the caller could never take there is absent.",
      type: :object,
      additionalProperties: false,
      required: [:action, :enabled, :reasons, :needs, :returns, :ends_listen],
      properties: %{
        action: %Schema{
          type: :string,
          description:
            "On a step: take, finish, fail, block, skip, reopen, assign, hand_off, own_layer, attach_pr, approve, changes, declined, waive, unwaive, runs_back, withdraw_close. On a question: answer, route, withdraw, supersede. On the task: new_activity, wait, stop_waiting, labels, mark, mark_concern, mark_proceed, mark_revise, mark_drop, mark_refer, mark_withdraw, waive_all, unwaive_all, note, reset, reset_documents, drop, archive."
        },
        enabled: %Schema{type: :boolean},
        reasons: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:kind, :site, :words],
            properties: %{
              kind: %Schema{type: :string},
              site: %Schema{type: :string},
              words: %Schema{type: :string}
            }
          }
        },
        needs: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description:
            "The inputs the command needs: note, reason, assignee, artifact, answer, task, question, labels, outcome."
        },
        returns: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "The later steps it sends back to waiting (sunna#116, sunna#131), by id."
        },
        ends_listen: %Schema{
          type: :boolean,
          description: "It ends a listening step's listen (sunna#216)."
        },
        on: %Schema{
          type: :integer,
          nullable: true,
          description: "Stop waiting: the task it stops waiting on."
        }
      }
    }
  end

  defp actions do
    %Schema{
      title: "QueueActions",
      description:
        "The caller's actions on one task (sunna/queue#22): the task's own, each step's by its id and each question's by its citation.",
      type: :object,
      additionalProperties: false,
      required: [:task, :steps, :questions],
      properties: %{
        task: %Schema{type: :array, items: ref("QueueAction")},
        steps: %Schema{
          type: :object,
          additionalProperties: %Schema{type: :array, items: ref("QueueAction")}
        },
        questions: %Schema{
          type: :object,
          additionalProperties: %Schema{type: :array, items: ref("QueueAction")}
        }
      }
    }
  end

  defp history_lines(identity \\ %{}) do
    fields = %{
      act_id: %Schema{type: :string, nullable: true},
      what: %Schema{type: :string},
      outcome: %Schema{type: :string, nullable: true},
      pin: %Schema{type: :string, nullable: true},
      note: %Schema{type: :string, nullable: true},
      actor_kind: %Schema{type: :string},
      actor_id: %Schema{type: :string, nullable: true},
      at: %Schema{type: :string, format: :"date-time"}
    }

    properties = Map.merge(fields, identity)

    %Schema{
      type: :array,
      items: %Schema{
        type: :object,
        additionalProperties: false,
        required: Map.keys(properties),
        properties: properties
      }
    }
  end

  defp merge do
    %Schema{
      title: "QueueMerge",
      description:
        "A task's merge pass as its page reads it (sunna#201 to #204): the newest fact, shown beside resolve-conflicts, every fact oldest first, the bounce count, the escalation's open question and the resolution's range-diff.",
      type: :object,
      additionalProperties: false,
      required: [:latest, :facts, :bounces, :escalated, :escalation, :range_diff],
      properties: %{
        latest: %Schema{allOf: [ref("QueueMergeFact")], nullable: true},
        facts: %Schema{type: :array, items: ref("QueueMergeFact")},
        bounces: %Schema{type: :integer},
        escalated: %Schema{type: :boolean},
        escalation: %Schema{
          type: :string,
          nullable: true,
          description:
            "The escalation question's citation (`<step>/q<n>`, sunna#197) while it is open (sunna#203): asked of the witness beside resolve-conflicts; the question whose citation this is is the escalation."
        },
        range_diff: %Schema{allOf: [ref("QueueRangeDiff")], nullable: true}
      }
    }
  end

  # The fields every read of a question carries (sunna#197).
  defp question_fields do
    str = %Schema{type: :string}
    str_null = %Schema{type: :string, nullable: true}
    at_null = %Schema{type: :string, format: :"date-time", nullable: true}

    %{
      citation: %Schema{
        type: :string,
        description:
          "`<asks>/q<n>` (`50.8/q1`), the question's id everywhere, numbered per asking step and never reused."
      },
      task: %Schema{type: :integer},
      asks: %Schema{type: :string, description: "The asking step's id."},
      n: %Schema{type: :integer, description: "Its number on its asking step, from 1."},
      alias: %Schema{
        type: :string,
        nullable: true,
        description:
          "The old question activity's id it was migrated from (sunna#157), which still opens it; null for one asked since sunna#197."
      },
      asker: %Schema{
        type: :string,
        nullable: true,
        description: "Who asked: `resident:<id>`, `witness:<id>` or `claude-code:<id>`."
      },
      answerer: str,
      owner: %Schema{
        type: :string,
        nullable: true,
        description: "The task's owner when the answerer is someone else; null otherwise."
      },
      decision: str_null,
      lean: %Schema{
        type: :string,
        nullable: true,
        description:
          "What the decision will be if it goes unanswered; null only on a migrated question that never recorded one."
      },
      lean_recorded: %Schema{
        type: :boolean,
        description: "False on a migrated question whose lean was never recorded."
      },
      subject: %Schema{
        type: :string,
        nullable: true,
        description: "A document citation at its pin."
      },
      discussion: %Schema{type: :string, nullable: true, description: "A thread's citation."},
      status: %Schema{type: :string, enum: ~w(open answered withdrawn superseded)},
      answer: str_null,
      answered_by: str_null,
      answered_at: at_null,
      note: %Schema{
        type: :string,
        nullable: true,
        description: "The withdrawal's note (a migrated skip's, verbatim)."
      },
      closed_by: %Schema{
        type: :string,
        nullable: true,
        description: "Who withdrew or superseded it; `platform` for a drop or an archive."
      },
      closed_at: at_null,
      routed: %Schema{
        type: :object,
        nullable: true,
        description:
          "Passed by its resident answerer to a witness (sunna#178): who passed it and her note.",
        additionalProperties: false,
        required: [:from, :note],
        properties: %{from: str, note: str_null}
      },
      supersedes: %Schema{type: :string, nullable: true, description: "The citation it replaces."},
      superseded_by: %Schema{
        type: :string,
        nullable: true,
        description: "The citation that replaced it."
      },
      asked_at: at_null,
      removed: %Schema{
        type: :boolean,
        description:
          "Its asking step was removed by a layer edit or a reset (sunna#205, #206); it stays citable."
      }
    }
  end

  defp merge_fact do
    %Schema{
      title: "QueueMergeFact",
      description:
        "One return, refusal, re-run or lapse the merge pass wrote on the task (sunna#200, #201, #204); `words` is the server's line, shown as given.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(kind reason pr head approved_head approved_base failed_base new_head new_base ahead bounces escalated runs words at)a,
      properties: %{
        kind: %Schema{type: :string, enum: ~w(return refusal rerun lapsed)},
        reason: %Schema{
          type: :string,
          description:
            "Why it came back or was held; `behind_staging` only on a return written before sunna/merge_pass#5, which makes none for it.",
          enum:
            ~w(conflict failing_checks behind_staging head_mismatch checks_not_green blocked mergeability_pending mergeability_unresolved rerun)
        },
        pr: %Schema{type: :string, nullable: true},
        head: %Schema{
          type: :string,
          nullable: true,
          description:
            "The head read; on a return the head that lost approval, on a lapse the new head."
        },
        approved_head: %Schema{type: :string, nullable: true},
        approved_base: %Schema{type: :string, nullable: true},
        failed_base: %Schema{type: :string, nullable: true},
        new_head: %Schema{type: :string, nullable: true},
        new_base: %Schema{type: :string, nullable: true},
        ahead: %Schema{type: :string, nullable: true},
        bounces: %Schema{type: :integer, nullable: true},
        escalated: %Schema{type: :boolean},
        runs: %Schema{type: :array, items: %Schema{type: :integer}},
        words: %Schema{type: :string, nullable: true},
        at: %Schema{type: :string, format: :"date-time"}
      }
    }
  end

  defp range_diff do
    %Schema{
      title: "QueueRangeDiff",
      description:
        "The resolution's range-diff (sunna#202), a review's main evidence after a return whose approvals did not carry: the old base and approved head against the new base and head.",
      type: :object,
      additionalProperties: false,
      required: [:old_base, :old_head, :new_base, :new_head, :command],
      properties: %{
        old_base: %Schema{type: :string, nullable: true},
        old_head: %Schema{type: :string, nullable: true},
        new_base: %Schema{type: :string, nullable: true},
        new_head: %Schema{type: :string},
        command: %Schema{type: :string}
      }
    }
  end

  defp reset do
    record = %Schema{
      type: :object,
      additionalProperties: false,
      required: ~w(act_id name type status assignee decision pin answer slot artifact)a,
      properties: %{
        act_id: %Schema{type: :string},
        name: %Schema{type: :string, nullable: true},
        type: %Schema{type: :string},
        status: %Schema{type: :string},
        assignee: %Schema{type: :string, nullable: true},
        decision: %Schema{
          type: :string,
          nullable: true,
          enum: ["approved", "waived", nil],
          description: "a review's standing decision at the click: approved (its pin) or waived"
        },
        pin: %Schema{type: :string, nullable: true},
        answer: %Schema{
          type: :string,
          nullable: true,
          description:
            "null since sunna#197: a question is no longer an activity, and the task's questions stay on its page, marked removed"
        },
        slot: %Schema{type: :string, nullable: true},
        artifact: %Schema{type: :string, nullable: true}
      }
    }

    %Schema{
      title: "QueueReset",
      description:
        "One reset of the task by a witness (sunna#205, #206): the live record at the click, the template version before and after, and what it detached, cancelled and withdrew (each open question, by the platform: sunna#197).",
      type: :object,
      additionalProperties: false,
      required:
        ~w(kind at actor_kind actor_id reason template template_before version_before version_after record slots detached cancelled closed removed)a,
      properties: %{
        kind: %Schema{type: :string, enum: ["template", "documents"]},
        at: %Schema{type: :string, format: :"date-time"},
        actor_kind: %Schema{type: :string, nullable: true},
        actor_id: %Schema{type: :string, nullable: true},
        reason: %Schema{type: :string, nullable: true},
        template: %Schema{
          type: :string,
          nullable: true,
          description: "The template the reset left the task on."
        },
        template_before: %Schema{
          type: :string,
          nullable: true,
          description:
            "The task's template before the reset: another when the witness named a template in place of its own (sunna#205), null for a task opened from no template."
        },
        version_before: %Schema{type: :integer, nullable: true},
        version_after: %Schema{type: :integer, nullable: true},
        record: %Schema{type: :array, items: record},
        slots: %Schema{type: :object, additionalProperties: %Schema{type: :string}},
        detached: %Schema{type: :array, items: %Schema{type: :string}},
        cancelled: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:act_id, :holder],
            properties: %{
              act_id: %Schema{type: :string},
              holder: %Schema{type: :string, nullable: true}
            }
          }
        },
        closed: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:question, :answerer],
            properties: %{
              question: %Schema{type: :string, description: "The withdrawn question's citation."},
              answerer: %Schema{type: :string, nullable: true}
            }
          }
        },
        removed: %Schema{type: :array, items: %Schema{type: :string}}
      }
    }
  end

  defp question do
    %Schema{
      title: "QueueQuestion",
      description:
        "A question (sunna#197): its own object attached to one step of its task, never an activity.",
      type: :object,
      additionalProperties: false,
      required: Map.keys(question_fields()),
      properties: question_fields()
    }
  end

  defp question_listed do
    props =
      Map.merge(question_fields(), %{
        labels: %Schema{type: :array, items: %Schema{type: :string}},
        priority: %Schema{
          type: :integer,
          nullable: true,
          description: "1 (Now) to 5 (Maybe never), or null for no priority (sunna/queue#16)."
        },
        mark: mark(),
        title: %Schema{type: :string, description: "Its task's title."},
        open_for: %Schema{
          type: :integer,
          nullable: true,
          description: "Seconds it has been open; null once closed."
        }
      })

    %Schema{
      title: "QueueQuestionListed",
      description:
        "A question as a list or one read carries it (sunna#197), with its task's title.",
      type: :object,
      additionalProperties: false,
      required: Map.keys(props) -- [:labels, :priority, :mark],
      properties: props
    }
  end

  defp task_wait do
    %Schema{
      title: "QueueTaskWait",
      description:
        "A task wait (sunna#144): on a task's page, a task it waits on, or one waiting on it, with the wait's reason.",
      type: :object,
      additionalProperties: false,
      required: [:number, :title, :reason],
      properties: %{
        number: %Schema{type: :integer},
        title: %Schema{type: :string},
        reason: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp task_ref do
    %Schema{
      title: "QueueTaskRef",
      description: "A task a document belongs to (sunna#91), open first.",
      type: :object,
      additionalProperties: false,
      required: [:number, :title, :project, :status],
      properties: %{
        labels: %Schema{type: :array, items: %Schema{type: :string}},
        priority: %Schema{
          type: :integer,
          nullable: true,
          description: "1 (Now) to 5 (Maybe never), or null for no priority (sunna/queue#16)."
        },
        mark: mark(),
        number: %Schema{type: :integer},
        title: %Schema{type: :string},
        project: %Schema{type: :string},
        status: %Schema{type: :string}
      }
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
end
