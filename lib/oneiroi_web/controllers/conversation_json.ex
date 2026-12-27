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
    %{
      "Session" => session_schema(),
      "Domain" => domain_schema(),
      "ActorKind" => actor_kind_schema(),
      "Actor" => actor_schema(),
      "Transcript" => transcript_schema(),
      "Message" => message_schema(),
      "Turn" => turn_schema(),
      "Injection" => injection_schema(),
      "PreviewSection" => preview_section_schema(),
      "ContextPreview" => context_preview_schema()
    }
  end

  @doc """
  A conversation as the server names it (kumbukumbu#40): `title` is what
  it is called, `place` the folder an adapter's ran in, and `writable`
  whether it takes a message here.
  """
  @spec session(map()) :: map()
  # A private session she has not shared (kumbukumbu#28; her work
  # sessions before her yes, sunna/work#3) is a locked row to the account:
  # listed, with no words of it (its compaction summary withheld) and no
  # message box.
  def session(%{private: true, shared: shared} = s) when shared != true,
    do: %{open_session(s) | writable: false, summary: nil}

  def session(s), do: open_session(s)

  defp open_session(s) do
    %{
      key: s.key,
      resident_id: s.resident_id,
      kind: s.kind,
      adapter: s.adapter,
      runtime: s.runtime,
      label: s.label,
      title: Kumbukumbu.session_title(s),
      place: s.label,
      writable: Kumbukumbu.writable_kind?(s.kind),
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

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/#{name}"}

  defp actor_kind_schema do
    %Schema{
      title: "ActorKind",
      description: "The closed vocabulary of parties the platform knows (`Oneiroi.Actor`).",
      type: :string,
      enum: Enum.map(Oneiroi.Actor.kinds(), &Atom.to_string/1)
    }
  end

  defp actor_schema do
    %Schema{
      title: "Actor",
      description:
        "Who did a thing, and on which model (spec §3.1): `id` the party's own where it has one, `model` the slug of the model that produced the content, where a model did.",
      type: :object,
      additionalProperties: false,
      required: [:kind, :id, :model],
      properties: %{
        kind: ref("ActorKind"),
        id: %Schema{type: :string, nullable: true},
        model: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp transcript_schema do
    %Schema{
      title: "Transcript",
      description:
        "A session's transcript, whole or a page of it: `more` on a page read back with `before` or forward with `after`; `anchor`, `more_before` and `more_after` on the window `around` a spot (kumbukumbu#57).",
      type: :object,
      additionalProperties: false,
      required: [:session, :messages, :drew_on],
      properties: %{
        session: ref("Session"),
        messages: %Schema{type: :array, items: ref("Message")},
        drew_on: %Schema{
          type: :object,
          additionalProperties: %Schema{type: :integer},
          description:
            "each turn's count for \"drew on N things\", by turn ref, for the turns shown (kumbukumbu#122)"
        },
        turns: %Schema{
          type: :object,
          description:
            "an adapter's conversation's: each shown turn as recorded (kumbukumbu#169), by turn ref: `runtime`, `model` as reported or `model unreported`, `speaker` (witness or platform), `ending`, `reply_unavailable`, `stopped` and `closed` (how the turn ended)",
          additionalProperties: %Schema{
            type: :object,
            properties: %{
              runtime: %Schema{type: :string, nullable: true},
              model: %Schema{type: :string},
              speaker: %Schema{type: :string, enum: ["witness", "platform"]},
              ending: %Schema{type: :string, nullable: true},
              reply_unavailable: %Schema{type: :boolean},
              stopped: %Schema{type: :string, nullable: true},
              closed: %Schema{type: :string, nullable: true}
            }
          }
        },
        more: %Schema{
          type: :boolean,
          description: "a page's: whether earlier (`before`) or later (`after`) messages remain"
        },
        anchor: %Schema{
          type: :string,
          description: "the window's: the cursor of the message it is around"
        },
        more_before: %Schema{
          type: :boolean,
          description: "the window's: whether earlier messages remain"
        },
        more_after: %Schema{
          type: :boolean,
          description: "the window's: whether later messages remain"
        }
      }
    }
  end

  defp message_schema do
    %Schema{
      title: "Message",
      description:
        "One message of a session's record, as a transcript or a bookmark's span reads it.",
      type: :object,
      additionalProperties: false,
      required: ~w(cursor session_key turn_ref role content sent_at instant_inferred actor refusal
                   domain domain_tagged)a,
      properties: %{
        cursor: %Schema{
          type: :string,
          description:
            "`sequence:position`, the message's place in its session: what a page of the transcript reads back from"
        },
        session_key: %Schema{type: :string},
        turn_ref: %Schema{type: :string},
        role: %Schema{type: :string, description: "user, assistant, system or tool"},
        content: %Schema{type: :string},
        sent_at: %Schema{type: :string, format: :"date-time"},
        instant_inferred: %Schema{
          type: :boolean,
          description:
            "true when the record holds no instant of its own for this message (an import's untimed node, kumbukumbu#50): `sent_at` is then the one before it, a stand-in, and is never shown as a time"
        },
        actor: ref("Actor"),
        refusal: %Schema{type: :boolean},
        use_citations: %Schema{type: :array, items: %Schema{type: :string}},
        domain: %Schema{
          allOf: [ref("Domain")],
          nullable: true,
          description:
            "its domain (kumbukumbu#72), null for the common room; tagged when a party named it, else carried forward from the last one named"
        },
        domain_tagged: %Schema{type: :boolean},
        thread: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:thread],
          properties: %{
            thread: %Schema{type: :string, description: "the thread's path"},
            reply: %Schema{type: :integer, nullable: true}
          },
          description:
            "the thread its turn is a reply in (kumbukumbu#146), unread there alone: her chat shows it read, minimized to one line; null, or absent outside a conversation's transcript, for a message that is no thread reply"
        }
      }
    }
  end

  defp turn_schema do
    %Schema{
      title: "Turn",
      description:
        "A turn sent and waited for, as captured: its messages and how many things it drew on. Stopped by a budget (402), `stopped` says why and what to do.",
      type: :object,
      additionalProperties: false,
      required: [:turn_ref, :messages, :drew_on],
      properties: %{
        turn_ref: %Schema{type: :string},
        messages: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:role, :content, :sent_at, :actor, :refusal],
            properties: %{
              role: %Schema{type: :string},
              content: %Schema{type: :string},
              sent_at: %Schema{type: :string, format: :"date-time"},
              actor: ref("Actor"),
              refusal: %Schema{type: :boolean}
            }
          }
        },
        drew_on: %Schema{type: :integer},
        rounds_spent: %Schema{
          type: :boolean,
          description: "a turn that finished: whether it ran out of tool rounds (sunna#26)"
        },
        stopped: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:kind, :meaning, :remedy],
          description: "a budget's stop (402): what stopped it and what to do",
          properties: %{
            kind: %Schema{type: :string},
            meaning: %Schema{type: :string},
            remedy: %Schema{type: :string}
          }
        }
      }
    }
  end

  @doc "One verified context section as it appears in the inspector."
  def injection(row) do
    row
    |> Map.take([
      :label,
      :tokens,
      :reason,
      :position,
      :text,
      :chars,
      :digest,
      :cites,
      :reason_missing
    ])
    |> Map.put(
      :status,
      if(row.status == :verified_only, do: "verified-only", else: to_string(row.status))
    )
  end

  defp injection_schema do
    %Schema{
      title: "Injection",
      description:
        "One thing a turn drew on, in the order it was given: the \"drew on N things\" inspector.",
      type: :object,
      additionalProperties: false,
      required: [
        :label,
        :tokens,
        :reason,
        :position,
        :text,
        :chars,
        :digest,
        :cites,
        :reason_missing,
        :status
      ],
      properties: %{
        label: %Schema{type: :string},
        tokens: %Schema{type: :integer},
        reason: %Schema{type: :string, nullable: true},
        position: %Schema{type: :integer},
        text: %Schema{type: :string, nullable: true},
        chars: %Schema{type: :integer, nullable: true},
        digest: %Schema{type: :string, nullable: true},
        cites: %Schema{type: :array, items: %Schema{type: :string}},
        reason_missing: %Schema{type: :string, nullable: true},
        status: %Schema{type: :string, enum: ~w(stored verified-only missing differs withheld)}
      }
    }
  end

  defp preview_section_schema do
    %Schema{
      title: "PreviewSection",
      description:
        "One section of the next turn's preview (brain#41), decided and worded by the server: `text` is null where the words are withheld or there are none, and `note` says where else they are read, or why not.",
      type: :object,
      additionalProperties: false,
      required: [:label, :tokens, :reason, :text, :shown, :run, :note],
      properties: %{
        label: %Schema{type: :string},
        tokens: %Schema{type: :integer},
        reason: %Schema{type: :string},
        text: %Schema{type: :string, nullable: true},
        shown: %Schema{type: :boolean},
        run: %Schema{type: :boolean},
        note: %Schema{type: :string}
      }
    }
  end

  defp context_preview_schema do
    %Schema{
      title: "ContextPreview",
      description:
        "What the resident will see next in a session (brain#41): the next turn's assembly as a dry run, in order, with the server's own words for the rule.",
      type: :object,
      additionalProperties: false,
      required: [:description, :compacts_first, :sections],
      properties: %{
        description: %Schema{type: :string},
        compacts_first: %Schema{type: :boolean},
        sections: %Schema{type: :array, items: ref("PreviewSection")}
      }
    }
  end
end
