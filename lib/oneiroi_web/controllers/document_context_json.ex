defmodule OneiroiWeb.DocumentContextJSON do
  @moduledoc """
  The shape the one document screen reads around a document
  (design/document-threads.md §5), as
  `OneiroiWeb.DocumentContextController.show/2` answers with it: its
  thread in her own threads and in the house, the tasks it belongs to,
  and the review of it open for the caller. Held to that answer by
  `OneiroiWeb.QueueRoutesTest` (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "DocumentContext" => context(),
      "DocThreadSummary" => thread_summary(),
      "DocThreadKind" => thread_kind(),
      "ReviewHold" => hold(),
      "ReviewControls" => controls(),
      "ReviewAuthorizes" => authorizes(),
      "ReviewBinding" => review_binding(),
      "ReviewReturns" => review_returns(),
      "ReviewEntry" => entry()
    }
  end

  defp context do
    %Schema{
      title: "DocumentContext",
      description:
        "Around one document (seshat#109, sunna#91): its thread in her own threads (mine) and in the house, the tasks it belongs to, and the review of it open for the caller.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(citation revision resident_id mine house threads tasks review binding returns merge)a,
      properties: %{
        citation: %Schema{
          type: :string,
          description: "the document's key: its citation without the pin"
        },
        revision: %Schema{
          type: :string,
          nullable: true,
          description:
            "The revision this screen shows: its pin, a pull request's head, the house's or her repository's commit; what an approval here names (sunna#110)."
        },
        resident_id: %Schema{type: :string, nullable: true},
        mine: nullable_ref("DocThreadSummary"),
        house: nullable_ref("DocThreadSummary"),
        threads: %Schema{
          type: :array,
          items: ref("DocThreadKind"),
          description:
            "every thread on it in the house (seshat#129): the house document thread and each task's work document thread"
        },
        tasks: %Schema{type: :array, items: ref("QueueTaskRef")},
        review: nullable_ref("QueueCard"),
        review_actions: %Schema{
          type: :array,
          nullable: true,
          items: ref("QueueAction"),
          description:
            "The caller's actions on the open review (sunna/queue#22, client#53), from the one check its decision runs; absent or null, the review controls show none and say so."
        },
        binding: %Schema{
          allOf: [ref("ReviewBinding")],
          nullable: true,
          description:
            "With `review` named (sunna/queue#3): that activity's binding, or no review here with the hold saying why; null when the read named no activity"
        },
        returns: %Schema{
          allOf: [ref("ReviewReturns")],
          nullable: true,
          description:
            "Where a refusal of the review this context answers (the named one's, else `review`) may go (sunna/queue#32), by the decide route's own check; null with no review"
        },
        merge: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:latest, :range_diff],
          description:
            "The open review's task's merge pass (sunna#202, #204), on doc-to-pr's resolve-conflicts version: its latest fact and the resolution's range-diff, the review's main evidence after a return; null otherwise.",
          properties: %{
            latest: nullable_ref("QueueMergeFact"),
            range_diff: nullable_ref("QueueRangeDiff")
          }
        }
      }
    }
  end

  defp thread_summary do
    %Schema{
      title: "DocThreadSummary",
      description:
        "A document's one thread (seshat#107, #109): its path, title and document; her own thread's carries its reply count.",
      type: :object,
      additionalProperties: false,
      required: [:path, :title, :doc],
      properties: %{
        path: %Schema{type: :string},
        title: %Schema{type: :string, nullable: true},
        doc: %Schema{type: :string},
        replies: %Schema{type: :integer, description: "her own thread's alone"}
      }
    }
  end

  defp thread_kind do
    %Schema{
      title: "DocThreadKind",
      description:
        "A thread on a document in the house, with its kind (seshat#129): House, or Work with its task.",
      type: :object,
      additionalProperties: false,
      required: [:path, :title, :thread_kind, :task],
      properties: %{
        path: %Schema{type: :string},
        title: %Schema{type: :string, nullable: true},
        thread_kind: %Schema{type: :string, enum: ["house", "work_doc"]},
        task: %Schema{type: :integer, nullable: true}
      }
    }
  end

  defp hold do
    %Schema{
      title: "ReviewHold",
      description:
        "What holds a review's decision, as the queue holds it (sunna/queue#3, #4): its kind and its words, with what it names",
      type: :object,
      additionalProperties: false,
      required: [:kind, :words],
      properties: %{
        kind: %Schema{
          type: :string,
          enum:
            ~w(not_a_review not_yours no_such_activity artifact_mismatch task_closed awaiting_merge waived decided skipped blocked failed in_triage task_waits layer_to_open question_open no_artifact pr_required no_revision no_return return_refused waived_ahead gated not_waived marked moved_on owed_before refused not_here no_actions)
        },
        site: %Schema{
          type: :string,
          description:
            "the refusal's site, when the hold is the one check's (sunna/queue#22): the same the action list and a refused press name"
        },
        words: %Schema{type: :string},
        outcome: %Schema{type: :string, description: "a decided review's outcome"},
        reason: %Schema{type: :string, nullable: true},
        tasks: %Schema{type: :array, items: %Schema{type: :integer}},
        layer: %Schema{type: :integer},
        waits_on: %Schema{type: :array, items: %Schema{type: :string}},
        questions: %Schema{type: :array, items: %Schema{type: :string}},
        moved: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "the later activities that finished or were decided past it"
        },
        slot: %Schema{type: :string},
        gated: %Schema{type: :array, items: %Schema{type: :string}},
        artifact: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp controls do
    %Schema{
      title: "ReviewControls",
      description:
        "Each decision move's hold (sunna/queue#3): null when the caller may make it now. The decide route checks every send again.",
      type: :object,
      additionalProperties: false,
      required: [:approve, :changes, :declined, :waive, :unwaive],
      properties:
        Map.new(~w(approve changes declined waive unwaive)a, &{&1, nullable_ref("ReviewHold")})
    }
  end

  defp authorizes do
    %Schema{
      title: "ReviewAuthorizes",
      description:
        "What an approval of the review authorizes (sunna/queue#3, sunna#82, sunna#118): gated activities, its pull request's merge, or none",
      type: :object,
      additionalProperties: false,
      required: [:kind, :gated, :words],
      properties: %{
        kind: %Schema{type: :string, enum: ["gated", "merge", "none"]},
        gated: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:act, :type, :artifact, :destination],
            properties: %{
              act: %Schema{type: :string},
              type: %Schema{type: :string},
              artifact: %Schema{type: :string, nullable: true},
              destination: %Schema{type: :string, nullable: true}
            }
          }
        },
        words: %Schema{type: :string}
      }
    }
  end

  defp binding_properties do
    %{
      activity: %Schema{type: :string, description: "the activity named, `<task>.<act>`"},
      revision: %Schema{
        type: :string,
        nullable: true,
        description:
          "the revision its decision is checked against: its approved pin while waiting on its merge, its citation's pin, else its artifact's head; null with neither"
      },
      readable: %Schema{
        type: :boolean,
        description: "whether the document screen can display the content at that revision"
      },
      unreadable: %Schema{type: :string, nullable: true, description: "why not, when not"},
      own_page: %Schema{
        type: :boolean,
        description:
          "read only on its own page (sunna/queue#52): another repository's pull request or an external page, which the screen bound to it submits at its revision without displaying it"
      },
      authorizes: nullable_ref("ReviewAuthorizes"),
      state: nullable_ref("ReviewHold"),
      controls: nullable_ref("ReviewControls")
    }
  end

  defp review_returns do
    %Schema{
      title: "ReviewReturns",
      description:
        "Where a refusal of a review may go (sunna/queue#32): each earlier activity with the decide route's hold on a return there, null when it would be taken; and the one the screen names first, null when none would be taken",
      type: :object,
      additionalProperties: false,
      required: [:targets, :initial],
      properties: %{
        targets: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:act, :hold],
            properties: %{act: %Schema{type: :string}, hold: nullable_ref("ReviewHold")}
          }
        },
        initial: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp review_binding do
    %Schema{
      title: "ReviewBinding",
      description:
        "A document read for one named review activity (sunna/queue#3): `hold` set when there is no review here (and the rest empty); else its revision, readability, what approving authorizes, its state's hold and each move's",
      type: :object,
      additionalProperties: false,
      required: [
        :activity,
        :hold,
        :revision,
        :readable,
        :unreadable,
        :own_page,
        :authorizes,
        :state,
        :controls
      ],
      properties: Map.put(binding_properties(), :hold, nullable_ref("ReviewHold"))
    }
  end

  defp entry do
    %Schema{
      title: "ReviewEntry",
      description:
        "One review of the viewer's a task's card carries (sunna/queue#52), read as the document screen reads it: its target and revision, whether readable there, where its content is read, its hold in words, and whether it is hers to submit now",
      type: :object,
      additionalProperties: false,
      required:
        ~w(task act name layer position artifact slot revision readable unreadable own_page authorizes state controls hold opens submittable)a,
      properties:
        binding_properties()
        |> Map.delete(:activity)
        |> Map.merge(%{
          task: %Schema{type: :integer},
          act: %Schema{type: :string},
          name: %Schema{type: :string, nullable: true},
          layer: %Schema{type: :integer},
          position: %Schema{type: :integer},
          artifact: %Schema{type: :string, nullable: true},
          slot: %Schema{type: :string, nullable: true},
          hold: nullable_ref("ReviewHold"),
          submittable: %Schema{
            type: :boolean,
            description:
              "hers to submit now (sunna/queue#52): her approval held by nothing the read names, on a document screen that can display its revision, or read only on its own page (own_page) and submitted on the screen bound to it at its revision; the card's one Review button goes to the first such entry"
          },
          opens: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:kind, :url],
            properties: %{
              kind: %Schema{type: :string, enum: ["document", "pull_request", "activity"]},
              url: %Schema{type: :string, nullable: true}
            }
          }
        })
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
  defp nullable_ref(name), do: %Schema{allOf: [ref(name)], nullable: true}
end
