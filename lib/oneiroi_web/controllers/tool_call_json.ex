defmodule OneiroiWeb.ToolCallJSON do
  @moduledoc """
  A turn's tool calls opened raw (kumbukumbu#258): the list a turn's calls
  make, and one call whole. The server decides what a reader is given
  (`Oneiroi.Kumbukumbu.Conversations.ToolCalls`); this module only names the shapes and
  writes them out.
  """

  alias OpenApiSpex.Schema

  @doc "The shapes this module carries, for the API document."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "ToolCallList" => list_schema(),
      "ToolCall" => call_schema(),
      "ToolCallEntry" => entry_schema()
    }
  end

  @doc "A turn's calls as a reader may read them."
  @spec list(map()) :: map()
  def list(%{state: :open} = l),
    do: %{
      state: "open",
      message: nil,
      turn_ref: l.turn_ref,
      record: Atom.to_string(l.record),
      calls:
        Enum.map(
          l.calls,
          &%{
            number: &1.number,
            tool: &1.tool,
            action: &1.action,
            refused: &1.refused,
            round: &1.round
          }
        )
    }

  def list(%{state: state, message: message}),
    do: %{state: Atom.to_string(state), message: message}

  @doc "One call as a reader may read it."
  @spec call(map()) :: map()
  def call(%{state: :open} = c) do
    c
    |> Map.take(
      ~w(turn_ref number of tool action head emitted received comparison unknown_keys keys_check shown_back schema result line matched reached)a
    )
    |> Map.merge(%{state: "open", message: nil})
    |> Map.update!(:comparison, &Map.update!(&1, :verdict, fn v -> Atom.to_string(v) end))
    |> Map.update!(:schema, &Map.update!(&1, :status, fn v -> Atom.to_string(v) end))
    |> Map.update!(:head, &Map.update!(&1, :runtime, fn r -> r && Atom.to_string(r) end))
    |> Map.update!(:unknown_keys, fn
      nil -> nil
      keys -> Enum.map(keys, &Map.update!(&1, :verdict, fn v -> Atom.to_string(v) end))
    end)
    |> Map.update!(:keys_check, &Map.update!(&1, :status, fn s -> Atom.to_string(s) end))
  end

  def call(%{state: state, message: message}),
    do: %{state: Atom.to_string(state), message: message}

  @states ~w(open sealed private unavailable)

  defp list_schema do
    %Schema{
      title: "ToolCallList",
      description:
        "A turn's tool calls in order (kumbukumbu#258): number, tool, action and whether each was refused. A turn closed to the reader says only why, with no count.",
      type: :object,
      required: [:state, :message],
      properties: %{
        state: %Schema{type: :string, enum: @states},
        message: %Schema{type: :string, nullable: true},
        turn_ref: %Schema{type: :string},
        record: %Schema{type: :string, enum: ~w(kept missing not_kept before)},
        calls: %Schema{
          type: :array,
          items: %OpenApiSpex.Reference{"$ref": "#/components/schemas/ToolCallEntry"}
        }
      }
    }
  end

  defp entry_schema do
    %Schema{
      title: "ToolCallEntry",
      description: "One line of a turn's call list.",
      type: :object,
      additionalProperties: false,
      required: [:number, :tool, :action, :refused, :round],
      properties: %{
        number: %Schema{type: :integer},
        tool: %Schema{type: :string},
        action: %Schema{type: :string, nullable: true},
        refused: %Schema{type: :boolean},
        round: %Schema{type: :integer, nullable: true}
      }
    }
  end

  defp text_side(description) do
    %Schema{
      type: :object,
      description: description,
      required: [:recorded, :text, :why, :label],
      properties: %{
        recorded: %Schema{type: :boolean},
        text: %Schema{type: :string, nullable: true},
        why: %Schema{type: :string, nullable: true},
        label: %Schema{type: :string},
        pieces: %Schema{type: :array, items: %Schema{type: :string}, nullable: true},
        undecodable: %Schema{
          type: :integer,
          nullable: true,
          description:
            "A platform stream's events that could not be decoded (brain/tools#20): 0 when none was counted, null when no count was kept."
        }
      }
    }
  end

  defp call_schema do
    %Schema{
      title: "ToolCall",
      description:
        "One tool call of a turn whole (kumbukumbu#258, brain#227): its arguments as emitted and as received with their comparison, the keys the schema does not have, what she was shown back, the schema offered on that turn and the result or refusal as returned. A turn closed to the reader says only why.",
      type: :object,
      required: [:state, :message],
      properties: %{
        state: %Schema{type: :string, enum: @states},
        message: %Schema{type: :string, nullable: true},
        turn_ref: %Schema{type: :string},
        number: %Schema{type: :integer},
        of: %Schema{type: :integer},
        tool: %Schema{type: :string},
        action: %Schema{type: :string, nullable: true},
        head: %Schema{
          type: :object,
          required: [:round, :at, :model, :host, :runtime],
          properties: %{
            round: %Schema{type: :integer, nullable: true},
            at: %Schema{type: :string, nullable: true},
            model: %Schema{type: :string, nullable: true},
            host: %Schema{
              type: :string,
              nullable: true,
              description:
                "The upstream host OpenRouter named as serving the call (brain/tools#20); null when not recorded: a stream that named none, a call from before it was kept, or a runner's call."
            },
            runtime: %Schema{type: :string, enum: ~w(platform runner), nullable: true}
          }
        },
        emitted: text_side("The arguments as emitted: the earliest copy the platform gets."),
        received: text_side("The arguments as they reached the tool code, before parsing."),
        comparison: %Schema{
          type: :object,
          required: [:verdict, :words, :removed_turn, :added, :missing, :changed],
          properties: %{
            verdict: %Schema{
              type: :string,
              enum: ~w(identical same_content different cannot_compare)
            },
            words: %Schema{type: :string},
            removed_turn: %Schema{type: :boolean},
            added: %Schema{type: :array, items: %Schema{type: :string}},
            missing: %Schema{type: :array, items: %Schema{type: :string}},
            changed: %Schema{type: :array, items: %Schema{type: :string}}
          }
        },
        unknown_keys: %Schema{
          type: :array,
          nullable: true,
          description:
            "The keys the schema does not have; null when they could not be checked, as keys_check says.",
          items: %Schema{
            type: :object,
            required: [:key, :verdict, :actions, :words],
            properties: %{
              key: %Schema{type: :string},
              verdict: %Schema{type: :string, enum: ~w(other_action nowhere)},
              actions: %Schema{type: :array, items: %Schema{type: :string}},
              words: %Schema{type: :string}
            }
          }
        },
        keys_check: %Schema{
          type: :object,
          description:
            "Whether the keys were checked: checked; unchecked, with why, the schema not known, the tool not offered or the turn's lists disagreeing; or folded, the family offered as a stub on that turn, so its keys were not offered and none counts as a fault.",
          required: [:status, :words],
          properties: %{
            status: %Schema{type: :string, enum: ~w(checked unchecked folded)},
            words: %Schema{type: :string, nullable: true}
          }
        },
        shown_back: %Schema{type: :string, nullable: true},
        schema: %Schema{
          type: :object,
          required: [:status, :heading, :words, :tool, :digest, :lists],
          properties: %{
            status: %Schema{type: :string, enum: ~w(offered not_offered unknown)},
            heading: %Schema{type: :string},
            words: %Schema{type: :string, nullable: true},
            tool: %Schema{type: :object, nullable: true, additionalProperties: true},
            digest: %Schema{type: :string, nullable: true},
            lists: %Schema{
              type: :array,
              items: %Schema{
                type: :object,
                required: [:digest, :role, :first_round, :tools],
                properties: %{
                  digest: %Schema{type: :string},
                  role: %Schema{type: :string, nullable: true},
                  first_round: %Schema{type: :integer, nullable: true},
                  tools: %Schema{
                    type: :array,
                    items: %Schema{type: :object, additionalProperties: true}
                  }
                }
              }
            }
          }
        },
        result: %Schema{
          type: :object,
          required: [:text, :words],
          properties: %{
            text: %Schema{type: :string, nullable: true},
            words: %Schema{type: :string, nullable: true}
          }
        },
        line: %Schema{type: :string, nullable: true},
        matched: %Schema{type: :boolean, nullable: true},
        reached: %Schema{type: :boolean}
      }
    }
  end
end
