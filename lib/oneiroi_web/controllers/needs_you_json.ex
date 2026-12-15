defmodule OneiroiWeb.NeedsYouJSON do
  @moduledoc """
  The shapes the bell's two lists answer with (spec §5, brain#65, #76;
  apsu#49): what waits on the witness (`Oneiroi.Brain.NeedsYou`) and
  what waits on her (`Oneiroi.Brain.WaitingOnHer`), which
  `OneiroiWeb.NeedsYouController` renders whole. An entry's `about`
  carries what its kind's source says of it, so each key in it is
  present on some kinds alone. The needs-you routes test holds each
  answer to its schema, and the client's types are generated from these.
  """

  alias OpenApiSpex.Schema

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas,
    do: %{"NeedsYouEntry" => needs_you_schema(), "WaitingOnHerEntry" => waiting_schema()}

  # The witness's kinds, by their source (brain#72), and the screens
  # each is decided on.
  @needs_you_kinds ~w(reply_to_approve reply_to_send ask piece_to_review piece_to_publish
                      plugin_proposal kind_gate_proposal theme_proposal notifications
                      provider_credits turn_failed contract_to_answer remote_public activity
                      work_stopped succession_envelope succession_backup succession_ready
                      succession_judge succession_results succession_room succession_question
                      succession_goodbye succession_screening_failed runner task_post
                      memory_notice coder_limit secondary_limited secondary_reset
                      limit_reset_due binding_ended delegation_orphaned work_check_disagreed coder_permission
                      truss_offline truss_wrong_target truss_start_needed)
  @needs_you_screens ~w(inbox agreement kinds theme settings chat queue succession work
                        records bell)

  @waiting_kinds ~w(contract_proposal soul_edit bookmark_proposal revision plugin_proposal
                    classification_proposal letter lease_wait memory_proposal
                    memory_notice)
  @waiting_screens ~w(agreement soul memory chat library records)

  defp string, do: %Schema{type: :string}
  defp nullable_string, do: %Schema{type: :string, nullable: true}
  defp boolean, do: %Schema{type: :boolean}
  defp instant, do: %Schema{type: :string, format: :"date-time"}

  defp ref, do: %Schema{oneOf: [%Schema{type: :integer}, %Schema{type: :string}]}

  # Every key optional: each kind's source says its own few.
  defp about(properties, description) do
    %Schema{
      type: :object,
      additionalProperties: false,
      properties: properties,
      description: description
    }
  end

  defp needs_you_schema do
    %Schema{
      title: "NeedsYouEntry",
      description:
        "One entry of what waits on the witness (spec §5 `needs_you`, brain#65): oldest first from the server, a succession's first, each naming the screen it is decided on. It only shows; `long` is a mark past two days, and nothing more.",
      type: :object,
      additionalProperties: false,
      required: ~w(kind ref since screen long counted about)a,
      properties: %{
        kind: %Schema{type: :string, enum: @needs_you_kinds},
        counted: %Schema{
          type: :boolean,
          description:
            "Whether it counts toward the bell's badge (brain#174): false for a post's or platform line's notice on a task (sunna#189, #190), which is pushed and listed but never counted."
        },
        ref: ref(),
        since: instant(),
        screen: %Schema{type: :string, enum: @needs_you_screens},
        section: %Schema{
          type: :string,
          enum: ["backlog"],
          nullable: true,
          description:
            "The house queue's backlog section (brain#161), in the queue's own order after the time-sorted entries; null for those."
        },
        long: boolean(),
        about:
          about(
            %{
              page: %Schema{
                type: :string,
                description: "A succession entry's: the page under `#/r/<slug>/succession/`."
              },
              words: %Schema{type: :string, description: "a short phrase"},
              dry_run: boolean(),
              task: %Schema{
                type: :integer,
                nullable: true,
                description: "A queue activity's or a stopped run's task (sunna#109)."
              },
              household: nullable_string(),
              act: nullable_string(),
              by: %Schema{type: :string, nullable: true, description: "who stopped the run"},
              session_key: nullable_string(),
              kind: string(),
              to: string(),
              platform: string(),
              account: string(),
              subject: string(),
              ask: nullable_string(),
              title: nullable_string(),
              what: string(),
              retry: string(),
              reason: string(),
              conversation: nullable_string(),
              failures: %Schema{
                type: :array,
                items: %Schema{
                  type: :object,
                  additionalProperties: false,
                  required: [:session_key, :turn_ref, :failed_at],
                  properties: %{session_key: string(), turn_ref: string(), failed_at: instant()}
                }
              },
              key: string(),
              change: string(),
              note: nullable_string(),
              approvable: boolean(),
              seeds: %Schema{
                type: :object,
                additionalProperties: false,
                required: [:ground, :resident, :witness],
                properties: %{ground: string(), resident: string(), witness: string()}
              },
              task_title: string(),
              runs: %Schema{
                type: :array,
                description:
                  "A stop's entry (brain#167): every run the stops paused, each by its task, activity and title; its one Resume takes them all up.",
                items: %Schema{
                  type: :object,
                  additionalProperties: false,
                  required: [:task, :act, :title],
                  properties: %{
                    task: %Schema{type: :integer, nullable: true},
                    act: string(),
                    title: string()
                  }
                }
              },
              stopped: %Schema{
                type: :array,
                description:
                  "A stop's entry (brain#167): every run a stop failed while the line rests, oldest first, a later stop joining the same entry.",
                items: %Schema{
                  type: :object,
                  additionalProperties: false,
                  required: [:task, :act, :title, :by],
                  properties: %{
                    task: %Schema{type: :integer, nullable: true},
                    act: nullable_string(),
                    title: string(),
                    by: nullable_string()
                  }
                }
              },
              project: string(),
              type: string(),
              artifact: nullable_string(),
              merge_gate: %Schema{
                type: :string,
                nullable: true,
                description:
                  "A merge's review into staging: why the platform has not merged its pull request yet (sunna#182), in words."
              },
              place: %Schema{
                type: :string,
                nullable: true,
                description:
                  "A backlog step's place in the queue's one order, in words (sunna#143)."
              },
              thread: %Schema{
                type: :string,
                description: "A task notice's: the thread the post is in (sunna#189)."
              },
              reply: %Schema{type: :integer, description: "A task notice's: the post's number."},
              poster: %Schema{
                type: :string,
                nullable: true,
                description: "A task notice's: who posted, as a member."
              },
              line: %Schema{
                type: :string,
                description: "A task notice's: a platform line's words (sunna#190)."
              },
              rings: %Schema{
                type: :boolean,
                description:
                  "A backlog step's: whether it rings this resident's bell (brain#112, #161); the house's section is on every bell, a step rings on one."
              },
              runtime: %Schema{
                type: :string,
                nullable: true,
                description:
                  "Her coder's and the truss's entries: the runtime it concerns (`claude-code`, `codex`)."
              },
              step: %Schema{
                type: :string,
                nullable: true,
                description: "Her coder's and the truss's entries: the step it concerns."
              },
              turn_ref: %Schema{
                type: :string,
                nullable: true,
                description: "A coder limit's: the turn that reported it (sunna#219)."
              },
              reset: %Schema{
                type: :string,
                nullable: true,
                description: "A coder limit's: its reset time as reported, if one was given."
              },
              blocked: %Schema{
                type: :array,
                items: %Schema{type: :string},
                description: "A coder limit's: the steps it blocked (sunna#219)."
              },
              refused: %Schema{
                type: :array,
                description: "A coder limit's: the steps it did not block, each with why.",
                items: %Schema{
                  type: :object,
                  properties: %{step: string(), reason: nullable_string()}
                }
              },
              delegation_id: %Schema{
                type: :string,
                nullable: true,
                description: "A delegated run's (sunna#218, truss#6)."
              },
              outcome: %Schema{
                type: :string,
                nullable: true,
                description: "An orphaned delegation's: how its run ended."
              },
              request_id: %Schema{
                type: :string,
                description: "A permission prompt's (truss#6): its id, answered by it."
              },
              role: %Schema{
                type: :string,
                nullable: true,
                description: "A permission prompt's: primary or secondary."
              },
              tool: %Schema{
                type: :string,
                nullable: true,
                description: "A permission prompt's: the tool asking."
              },
              summary: %Schema{
                type: :string,
                nullable: true,
                description: "A permission prompt's: what the tool would do."
              },
              expires_at: %Schema{
                type: :string,
                format: :"date-time",
                nullable: true,
                description: "A permission prompt's: when it is settled expired and denied."
              },
              machine: %Schema{
                type: :string,
                nullable: true,
                description: "The truss daemon's entries: the machine it is registered on."
              },
              since: %Schema{
                type: :string,
                format: :"date-time",
                nullable: true,
                description: "An offline daemon's: offline since when."
              },
              held_letters: %Schema{
                type: :integer,
                description:
                  "An offline daemon's, and a start needed's: the letters held for her coder."
              },
              slug: %Schema{
                type: :string,
                nullable: true,
                description: "A wrong-target wake's, and a start needed's: the coder's slug."
              },
              command: %Schema{
                type: :string,
                description:
                  "A start needed's (truss#10): the command that starts her primary coder on the machine."
              }
            },
            "What its kind's source says of it; each key on some kinds alone."
          )
      }
    }
  end

  defp waiting_schema do
    %Schema{
      title: "WaitingOnHerEntry",
      description:
        "What waits on her (brain#76): the witness's proposals she hasn't answered, his letters she hasn't read, the files his lease holds her from; oldest first.",
      type: :object,
      additionalProperties: false,
      required: ~w(kind ref title since screen long about)a,
      properties: %{
        kind: %Schema{type: :string, enum: @waiting_kinds},
        ref: ref(),
        title: string(),
        since: instant(),
        screen: %Schema{type: :string, enum: @waiting_screens},
        long: boolean(),
        about:
          about(
            %{
              note: nullable_string(),
              file: string(),
              session_key: string(),
              anchor_ref: string(),
              target_kind: string(),
              target_id: string(),
              revision: string(),
              key: string(),
              change: string(),
              path: string(),
              domain: nullable_string(),
              person: nullable_string(),
              to: string(),
              takeable_at: instant(),
              takeable: boolean()
            },
            "What its kind says of it; each key on some kinds alone."
          )
      }
    }
  end
end
