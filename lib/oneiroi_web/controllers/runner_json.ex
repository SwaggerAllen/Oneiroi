defmodule OneiroiWeb.RunnerJSON do
  @moduledoc """
  The runner's contract (brain#154 to #160): the shapes of a resident's
  runtime setting, which her witness reads and sets, and of every route
  the `runner` adapter calls from the witness's machine to take her
  turns and answer them. The platform and the daemon (`sdk/runner/`,
  dioscuri#12) build against one set of names; the client's types are
  generated from these.
  """

  alias OpenApiSpex.Schema

  @runtimes ~w(platform runner)
  # `codex` is reserved for a ChatGPT backend (brain#154); only
  # `claude-code` is accepted until it is built.
  @backends ~w(claude-code codex)
  # Two, the witness's ruling (brain#160): "a single setting, either
  # fallback when we don't have access or don't".
  @offline ~w(dont_accept fall_back)
  @kinds ~w(chat wake)
  @states ~w(thinking tool)
  @reasons ~w(rate_limited model_unavailable crashed)
  @outcomes ~w(requeued held fell_back refused stopped)
  @stops ~w(ouroboros)

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas,
    do: %{
      "ResidentRuntime" => runtime(),
      "ResidentRuntimeSet" => runtime_set(),
      "RunnerTurn" => turn(),
      "RunnerContext" => context(),
      "RunnerStatus" => status(),
      "RunnerComplete" => complete(),
      "RunnerFailed" => failed(),
      "RunnerOutcome" => outcome(),
      "RunnerHeartbeat" => heartbeat(),
      "RunnerAlive" => alive()
    }

  defp string(description), do: %Schema{type: :string, description: description}

  defp instant(description),
    do: %Schema{type: :string, format: :"date-time", description: description}

  defp nullable_instant(description),
    do: %Schema{type: :string, format: :"date-time", nullable: true, description: description}

  defp runtime do
    %Schema{
      title: "ResidentRuntime",
      description:
        "What a resident's turns run on (brain#154): the platform's own loop, or a runner on her witness's machine, with what happens while that runner is away, and the runner's state as the platform last heard it (brain#158).",
      type: :object,
      additionalProperties: false,
      required: ~w(runtime backend offline eligible runner)a,
      properties: %{
        runtime: %Schema{type: :string, enum: @runtimes},
        backend: %Schema{
          type: :string,
          enum: @backends,
          description: "Which command-line runtime the daemon runs her turns with."
        },
        offline: %Schema{
          type: :string,
          enum: @offline,
          description:
            "While the runner is offline or at its plan's limit: `dont_accept` refuses the witness's messages and holds every wake until it is back; `fall_back` runs them on the platform's API, metered (brain#158, #160)."
        },
        eligible: %Schema{
          type: :object,
          additionalProperties: false,
          required: ~w(runner)a,
          description:
            "Whether her pinned model can run on a runner, and why not when it cannot (an Anthropic model only, brain#154).",
          properties: %{
            runner: %Schema{type: :boolean},
            reason: %Schema{type: :string, nullable: true}
          }
        },
        runner: %Schema{
          type: :object,
          additionalProperties: false,
          required: ~w(online last_seen_at held)a,
          properties: %{
            online: %Schema{type: :boolean},
            last_seen_at: nullable_instant("its last heartbeat, null when none was ever heard"),
            held: %Schema{type: :integer, description: "turns waiting for it"},
            limited_until:
              nullable_instant(
                "a rate limit it reported, and when the backend said it resets (brain#158)"
              ),
            backend_version: %Schema{type: :string, nullable: true}
          }
        }
      }
    }
  end

  defp runtime_set do
    %Schema{
      title: "ResidentRuntimeSet",
      description:
        "Her witness sets her runtime (brain#154). `runner` is refused for a model that is not Anthropic's, by name.",
      type: :object,
      additionalProperties: false,
      required: ~w(runtime)a,
      properties: %{
        runtime: %Schema{type: :string, enum: @runtimes},
        backend: %Schema{type: :string, enum: @backends},
        offline: %Schema{type: :string, enum: @offline}
      }
    }
  end

  defp turn do
    %Schema{
      title: "RunnerTurn",
      description:
        "A turn leased to the runner (brain#156, #157): `GET …/runner/next` answers one, or 204 when none came within its wait. The lease lapses at `lease_expires_at` unless a status or heartbeat for the turn extends it; a lapsed lease puts the turn back.",
      type: :object,
      additionalProperties: false,
      required: ~w(turn_ref kind purpose session_key model backend_model lease_expires_at)a,
      properties: %{
        turn_ref: string("the turn's ref, every later call's path and every MCP tool's `turn`"),
        kind: %Schema{type: :string, enum: @kinds},
        purpose:
          string(
            "chat, or the wake's purpose as the platform names it (a check-in, a letter, a round, free time, a succession step)"
          ),
        session_key: string("the conversation the turn is captured into"),
        model:
          string(
            "the exact version that runs, as the platform names it: her pin, or the version the catalog resolves a floating pin to (brain#160)"
          ),
        backend_model: string("the same version as the backend names it (brain#154)"),
        lease_expires_at: instant("when the lease lapses unless extended"),
        answer_by:
          nullable_instant(
            "a wake answered in its job (an encounter's relay, the farewell's last ask): when the job stops waiting"
          )
      }
    }
  end

  defp context do
    %Schema{
      title: "RunnerContext",
      description:
        "`POST …/runner/turns/:ref/start` (brain#156): the turn's whole context as the platform's own turn would be given it (brain#42), prefix included since every run is fresh (brain#159), and the words that open it. Starting records what it drew on and broadcasts the turn as started.",
      type: :object,
      additionalProperties: false,
      required: ~w(turn_ref system opening)a,
      properties: %{
        turn_ref: %Schema{type: :string},
        system:
          string(
            "the prefix and every section after it, as one text for the backend's system prompt"
          ),
        opening: %Schema{
          type: :array,
          description:
            "what opens the turn, oldest first: the witness's messages (batched, brain#66) or the wake's note",
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: ~w(text at)a,
            properties: %{text: %Schema{type: :string}, at: instant("when it was sent")}
          }
        },
        left_out:
          string("sections left out for length, named, as the adapter's turn-start names them")
      }
    }
  end

  defp status do
    %Schema{
      title: "RunnerStatus",
      description:
        "What the turn is doing, for the app's indicator (brain#156); every post extends the lease.",
      type: :object,
      additionalProperties: false,
      required: ~w(state)a,
      properties: %{
        state: %Schema{type: :string, enum: @states},
        tool: %Schema{type: :string, nullable: true, description: "the tool's name, for `tool`"}
      }
    }
  end

  defp complete do
    %Schema{
      title: "RunnerComplete",
      description:
        "The turn's end (brain#159): her closing words, captured into the turn's conversation and settled by the closing-text rule (sunna#137) as the platform's turn is. Her tool calls were recorded by the MCP server as they ran.",
      type: :object,
      additionalProperties: false,
      required: ~w(reply)a,
      properties: %{
        reply: string("her last message's text, cut at her safe word when she said it"),
        said: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description:
            "her earlier texts in the turn, between tool rounds, in order, each captured as a message of its own before the reply (brain#159)"
        },
        dropped: %Schema{
          type: :object,
          required: [:name, :input],
          additionalProperties: false,
          properties: %{
            name: string("the dropped tool"),
            input: string("its input as far as it streamed")
          }
        },
        stopped: %Schema{
          type: :string,
          enum: @stops,
          nullable: true,
          description: "the daemon ended the run at her safe word"
        },
        calls: %Schema{
          type: :array,
          description:
            "every platform tool call the backend's stream emitted, in order, with its tool-use id and its raw input as assembled (brain#227); a kit that sends none is an older one, and its turns say the emitted side was not recorded",
          items: %Schema{
            type: :object,
            required: [:name, :input],
            additionalProperties: false,
            properties: %{
              id: %Schema{type: :string, nullable: true, description: "the stream's tool-use id"},
              name: string("the tool as the backend named it"),
              input: string("its raw input as the stream assembled it")
            }
          }
        },
        usage: %Schema{
          type: :object,
          additionalProperties: false,
          description:
            "what the backend reported: kept on the ledger line, and priced at the catalog's API price for the version that ran, counted against her budgets (brain#160)",
          properties: %{
            input_tokens: %Schema{type: :integer},
            output_tokens: %Schema{type: :integer},
            duration_ms: %Schema{type: :integer}
          }
        }
      }
    }
  end

  defp failed do
    %Schema{
      title: "RunnerFailed",
      description:
        "The turn could not be run here (brain#157, #158). A rate limit names when the backend said it resets.",
      type: :object,
      additionalProperties: false,
      required: ~w(reason)a,
      properties: %{
        reason: %Schema{type: :string, enum: @reasons},
        reset_at: nullable_instant("for `rate_limited`"),
        detail: string("the backend's own words, for the log; never her turn's text")
      }
    }
  end

  defp outcome do
    %Schema{
      title: "RunnerOutcome",
      description:
        "What the platform did with a failed turn (brain#157, #158): leased again, held for the runner, run on the platform's API, stopped at her safe word, or refused and recorded as a failed turn.",
      type: :object,
      additionalProperties: false,
      required: ~w(turn_ref outcome)a,
      properties: %{
        turn_ref: %Schema{type: :string},
        outcome: %Schema{type: :string, enum: @outcomes}
      }
    }
  end

  defp heartbeat do
    %Schema{
      title: "RunnerHeartbeat",
      description:
        "The runner is alive (brain#158); sent on a cadence and while a turn runs, which it extends.",
      type: :object,
      additionalProperties: false,
      required: ~w(backend)a,
      properties: %{
        backend: %Schema{type: :string, enum: @backends},
        backend_version: %Schema{type: :string},
        turn_ref: %Schema{type: :string, nullable: true, description: "the turn it is running"}
      }
    }
  end

  defp alive do
    %Schema{
      title: "RunnerAlive",
      description:
        "The heartbeat's answer: how often to send the next, whether the setting still routes her turns here, and how many of her turns the runner may run at once (brain#171). A runner that reads no `slots` runs one at a time.",
      type: :object,
      additionalProperties: false,
      required: ~w(every_seconds runtime slots)a,
      properties: %{
        every_seconds: %Schema{type: :integer},
        runtime: %Schema{type: :string, enum: @runtimes},
        slots: %Schema{
          type: :integer,
          minimum: 1,
          description:
            "her work line's places and one more for her chat, never above BRAIN_RUNNER_SLOTS_MAX; the board leases one runner no more at once (brain#173)"
        }
      }
    }
  end
end
