defmodule OneiroiWeb.ConversationJSON do
  @moduledoc """
  The shapes the conversation routes answer with, each built here beside
  its schema (apsu#45): `session/1` builds a `Session` and `schemas/0`
  says what one is, so the OpenAPI document carries it, a test holds the
  answer to it and the client's `Session` type is generated from it.
  """

  alias Oneiroi.Kumbukumbu
  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{"Session" => session_schema(), "Domain" => domain_schema()}
  end

  @doc """
  A conversation as the server names it (kumbukumbu#40): `title` is what
  it is called, `place` the folder an adapter's ran in, and `writable`
  whether it takes a message here.
  """
  @spec session(map()) :: map()
  def session(s) do
    %{
      key: s.key,
      resident_id: s.resident_id,
      kind: s.kind,
      adapter: s.adapter,
      runtime: s.runtime,
      label: s.label,
      title: Kumbukumbu.Conversation.title(s),
      place: s.label,
      writable: Kumbukumbu.Conversation.writable?(s.kind),
      participants: s.participants,
      # The conversation's current domain (kumbukumbu#72): the last one
      # named in it, carried to every message after, or null.
      domain: s |> Kumbukumbu.session_domain() |> domain(s),
      shared: s.shared,
      opened_at: s.opened_at,
      last_turn_at: s.last_turn_at,
      turns: s.turns,
      summary: s.summary,
      compacted_through: s.compacted_through
    }
  end

  # A domain as the client reads it: its slug, whose life (the
  # conversation's witness, the resident, or another), and the person.
  defp domain(nil, _session), do: nil

  defp domain(%{person: person, domain: slug}, s) do
    whose =
      cond do
        person == "resident:" <> s.resident_id -> "resident"
        is_binary(s.account_id) and person == "account:" <> s.account_id -> "witness"
        true -> "other"
      end

    %{slug: slug, person: person, whose: whose}
  end

  defp session_schema do
    %Schema{
      title: "Session",
      description:
        "A conversation as the server names it (kumbukumbu#40): what it is called, where an adapter's ran, and whether it takes a message here.",
      type: :object,
      additionalProperties: false,
      required: ~w(key resident_id kind adapter runtime label title place writable participants
                   domain shared opened_at last_turn_at turns summary compacted_through)a,
      properties: %{
        key: %Schema{type: :string},
        resident_id: %Schema{type: :string, format: :uuid},
        kind: %Schema{type: :string},
        adapter: %Schema{type: :string, nullable: true},
        runtime: %Schema{type: :string, nullable: true},
        label: %Schema{type: :string, nullable: true},
        title: %Schema{type: :string, description: "what it is called"},
        place: %Schema{
          type: :string,
          nullable: true,
          description: "the folder an adapter's ran in"
        },
        writable: %Schema{type: :boolean, description: "whether it takes a message here"},
        participants: %Schema{type: :array, items: %Schema{type: :string}, nullable: true},
        domain: %Schema{
          allOf: [%Reference{"$ref": "#/components/schemas/Domain"}],
          nullable: true,
          description:
            "the last domain named in it, which every untagged message after it takes (kumbukumbu#72); null for the common room"
        },
        shared: %Schema{type: :boolean, nullable: true},
        opened_at: %Schema{type: :string, format: :"date-time"},
        last_turn_at: %Schema{type: :string, format: :"date-time", nullable: true},
        turns: %Schema{type: :integer},
        summary: %Schema{type: :string, nullable: true},
        compacted_through: %Schema{type: :integer, nullable: true}
      }
    }
  end

  defp domain_schema do
    %Schema{
      title: "Domain",
      description:
        "A part of someone's life, by slug (P23-R1, kumbukumbu#72): `person` is whose, and `whose`, on a conversation's own reading, says it plainly; a message's domain carries no `whose`.",
      type: :object,
      additionalProperties: false,
      required: [:slug, :person],
      properties: %{
        slug: %Schema{type: :string},
        person: %Schema{type: :string, description: "account:<id> or resident:<id>"},
        whose: %Schema{type: :string, enum: ["witness", "resident", "other"]}
      }
    }
  end
end
