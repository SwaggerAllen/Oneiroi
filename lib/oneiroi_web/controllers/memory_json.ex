defmodule OneiroiWeb.MemoryJSON do
  @moduledoc """
  What the memory routes answer with (apsu#45, apsu#49): a bookmark, a
  tag, the index as it stands and retrieval's counts. `OneiroiWeb.MemoryController`
  builds each; `schemas/0` says what each is, so the OpenAPI document
  carries it, a test holds the answer to it and the client's type is
  generated from it.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas the memory routes answer with, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "Bookmark" => bookmark_schema(),
      "Tag" => tag_schema(),
      "IndexNow" => index_now_schema(),
      "RetrievalCount" => retrieval_count_schema(),
      "TurnLearning" => turn_learning_schema()
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/#{name}"}

  defp party(description),
    do: %Schema{
      type: :object,
      nullable: true,
      additionalProperties: false,
      required: [:kind, :id],
      description: description,
      properties: %{
        kind: %Schema{type: :string},
        id: %Schema{type: :string, nullable: true}
      }
    }

  defp bookmark_schema do
    %Schema{
      title: "Bookmark",
      description:
        "A moment with a span (spec §6.3) as the witness reads it: one made in a private session she has not shared is `private: true`, its `line`, `summary` and `register` null (kumbukumbu#62).",
      type: :object,
      additionalProperties: false,
      required: ~w(number line summary session_key anchor_ref anchor_at turns_back tags added_by
                   proposed_by pinned_by pin_evidences register private pinned_at weight
                   last_indexed_at created_at)a,
      properties: %{
        number: %Schema{type: :integer},
        line: %Schema{
          type: :string,
          nullable: true,
          description:
            "withheld (null) when it was made in a private session she hasn't shared (kumbukumbu#62)"
        },
        citation_revocations: %Schema{
          description:
            "Revoked authored citations, on a readable bookmark's detail only (seshat#174).",
          type: :array,
          items: %Schema{
            type: :object,
            required: [:ordinal, :citation, :at, :note],
            additionalProperties: false,
            properties: %{
              ordinal: %Schema{type: :integer, minimum: 1},
              citation: %Schema{type: :string},
              at: %Schema{type: :string, format: :"date-time"},
              note: %Schema{type: :string}
            }
          }
        },
        summary: %Schema{type: :string, nullable: true},
        session_key: %Schema{type: :string},
        anchor_ref: %Schema{type: :string},
        anchor_at: %Schema{type: :string, format: :"date-time"},
        turns_back: %Schema{type: :integer},
        tags: %Schema{type: :array, items: %Schema{type: :string}},
        added_by: ref("Actor"),
        proposed_by: party("who proposed it, when someone did"),
        pinned_by: party("who pinned it, while it is pinned"),
        pin_evidences: %Schema{
          type: :integer,
          nullable: true,
          description: "the soul line it was pinned as leaf-evidence of (spec §6.17)"
        },
        register: %Schema{type: :string, nullable: true},
        private: %Schema{type: :boolean},
        pinned_at: %Schema{type: :string, format: :"date-time", nullable: true},
        weight: %Schema{type: :number},
        last_indexed_at: %Schema{type: :string, format: :"date-time", nullable: true},
        created_at: %Schema{type: :string, format: :"date-time"}
      }
    }
  end

  defp tag_schema do
    %Schema{
      title: "Tag",
      description:
        "One tag of the closed set: proposed, active, retired or rejected, who proposed it, and when it was made and decided.",
      type: :object,
      additionalProperties: false,
      required: [:slug, :state, :note, :proposed_by, :created_at, :decided_at],
      properties: %{
        slug: %Schema{type: :string},
        state: %Schema{type: :string, description: "proposed, active, retired or rejected"},
        note: %Schema{type: :string, nullable: true},
        proposed_by: party("who proposed it"),
        created_at: %Schema{type: :string, format: :"date-time"},
        decided_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp index_now_schema do
    %Schema{
      title: "IndexNow",
      description:
        "What the index holds now (kumbukumbu#38): the numbers listed, in the index's order, and the server's own words for the rule. The client renders these and restates nothing of how the index is built.",
      type: :object,
      additionalProperties: false,
      required: [:listed, :private, :left_out, :elsewhere, :description],
      properties: %{
        listed: %Schema{type: :array, items: %Schema{type: :integer}},
        private: %Schema{
          type: :array,
          items: %Schema{type: :integer},
          description:
            "the listed numbers made in a private session she has not shared (kumbukumbu#62)"
        },
        left_out: %Schema{type: :integer},
        elsewhere: %Schema{type: :integer},
        description: %Schema{type: :string}
      }
    }
  end

  defp array(schema), do: %Schema{type: :array, items: schema}

  defp object(fields) do
    %Schema{
      type: :object,
      additionalProperties: false,
      required: Map.keys(fields),
      properties: fields
    }
  end

  defp hop_schema do
    word = %Schema{type: :string}
    endpoint = %Schema{oneOf: [%Schema{type: :integer}, word]}

    %Schema{
      type: :object,
      properties: %{from: endpoint, to: endpoint, label: word, type: word}
    }
  end

  # Evidence is versioned by its recorder. Older records and individual
  # tools may lack any of these fields. An absent path is distinct from [].
  defp evidence_schema do
    int = %Schema{type: :integer}
    word = %Schema{type: :string}
    optional = %{word | nullable: true}

    origin = %Schema{
      type: :object,
      required: [:origin],
      properties: %{
        origin: word,
        anchor: optional,
        pin: optional,
        topic: optional,
        alias: optional,
        target: optional,
        path: %{array(hop_schema()) | nullable: true},
        person: word,
        weight: %Schema{type: :number}
      }
    }

    %Schema{
      type: :object,
      nullable: true,
      properties: %{
        revision: %Schema{oneOf: [int, word]},
        pin: optional,
        anchor: optional,
        requested: optional,
        path: optional,
        span: array(optional),
        pinned_at: optional,
        lineage: optional,
        pinned: %Schema{type: :boolean},
        deduplicated: %Schema{type: :boolean},
        score: %Schema{type: :number, nullable: true},
        origins: array(origin),
        budget: object(%{lines: int, tokens: int, spent: int, outcome: word})
      }
    }
  end

  defp turn_learning_schema do
    word = %Schema{type: :string}
    instant = %Schema{type: :string, format: :"date-time"}

    evidence = evidence_schema()
    route = object(%{via: word, at: word, evidence: evidence})
    merged = %{evidence | properties: Map.put(evidence.properties, :routes, array(route))}
    fact = object(%{target: word, stage: word, via: word, at: instant, evidence: merged})

    source = object(%{target: word, source: word})
    endpoint = %Schema{oneOf: [word, %Schema{type: :integer}]}
    weight = %Schema{type: :number, nullable: true}
    change = object(%{from: endpoint, to: endpoint, step: word, before: weight, after: weight})

    %Schema{
      title: "TurnLearning",
      type: :object,
      additionalProperties: false,
      required: [:turn_ref, :facts],
      properties: %{
        turn_ref: word,
        facts: array(fact),
        session_key: word,
        identity: %{word | nullable: true},
        reading: word,
        provenance: %{word | nullable: true},
        used: array(source),
        cited: array(source),
        changes: array(change),
        at: instant,
        duplicates: %Schema{type: :integer},
        returned: %Schema{type: :object, additionalProperties: word},
        paths: %Schema{type: :object, additionalProperties: array(array(hop_schema()))},
        refused: array(%Schema{type: :object}),
        missing:
          array(%Schema{
            type: :object,
            required: [:kind],
            properties: %{kind: word, target: word, targets: array(word)}
          })
      }
    }
  end

  defp retrieval_count_schema do
    %Schema{
      title: "RetrievalCount",
      description:
        "What retrieval did with one target (kumbukumbu#43): the target in citation form, how often it was considered, returned, read and used, and when last returned, read and used. The resident reads the same numbers.",
      type: :object,
      additionalProperties: false,
      required: [
        :target,
        :considered,
        :carried,
        :returned,
        :read,
        :used,
        :last_turn_ref,
        :last_returned_at,
        :last_read_at,
        :last_used_at
      ],
      properties: %{
        target: %Schema{type: :string},
        considered: %Schema{type: :integer},
        carried: %Schema{type: :integer},
        returned: %Schema{type: :integer},
        used: %Schema{type: :integer},
        read: %Schema{type: :integer},
        last_read_at: %Schema{type: :string, format: :"date-time", nullable: true},
        last_turn_ref: %Schema{type: :string, nullable: true},
        last_returned_at: %Schema{type: :string, format: :"date-time", nullable: true},
        last_used_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end
end
