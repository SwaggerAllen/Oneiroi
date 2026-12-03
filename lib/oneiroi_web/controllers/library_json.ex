defmodule OneiroiWeb.LibraryJSON do
  @moduledoc """
  The shapes the library routes answer with (seshat; apsu#49): the
  library index and its documents and shelf kinds, as
  `OneiroiWeb.LibraryController` renders a resident's and
  `Oneiroi.Seshat.household_files/2` the house's or a succession
  workspace's (seshat#76, #114) in the same shape; a search hit; and
  the writing gate's pieces (seshat#42). The library, household and
  pieces tests hold each answer to its schema, and the client's types
  are generated from these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "LibraryDocument" => document_schema(),
      "ShelfKind" => shelf_kind_schema(),
      "LibraryIndex" => index_schema(),
      "LibraryHit" => hit_schema(),
      "Pieces" => pieces_schema()
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
  defp string, do: %Schema{type: :string}
  defp nullable_string, do: %Schema{type: :string, nullable: true}
  defp integer, do: %Schema{type: :integer}
  defp boolean, do: %Schema{type: :boolean}
  defp instant, do: %Schema{type: :string, format: :"date-time"}
  defp nullable_instant, do: %Schema{type: :string, format: :"date-time", nullable: true}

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

  defp document_schema do
    object(
      ~w(path kind title status bytes versions written_at created_at written_by missing_at note)a,
      %{
        path: string(),
        kind: string(),
        title: nullable_string(),
        status: nullable_string(),
        bytes: %Schema{type: :integer, nullable: true},
        versions: integer(),
        written_at: nullable_instant(),
        created_at: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description: "When it first came into the library (seshat#48)."
        },
        written_by: nullable_string(),
        missing_at: nullable_instant(),
        note: %Schema{
          type: :string,
          nullable: true,
          description: "Why a keepsake mattered, in the resident's words (seshat#32)."
        },
        # A resident's library alone: the house's rows carry none of these.
        origin: string(),
        chunks: integer(),
        indexed_at: nullable_instant(),
        published_url: nullable_string(),
        published_at: nullable_instant(),
        classification: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:person, :domain, :at],
          properties: %{person: nullable_string(), domain: nullable_string(), at: instant()},
          description: "Her classification (seshat#102); null when there is none."
        },
        proposal: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:person, :domain, :note, :at],
          properties: %{
            person: nullable_string(),
            domain: nullable_string(),
            note: nullable_string(),
            at: instant()
          },
          description:
            "The witness's classification waiting on her (seshat#103); null when there is none."
        }
      },
      title: "LibraryDocument",
      description:
        "A document the library holds (seshat): its path says its kind. A resident's carries its origin, index and publication and her classification; a house file's (seshat#76) does not."
    )
  end

  defp shelf_kind_schema do
    object(
      [:kind, :label, :position],
      %{
        kind: string(),
        label: string(),
        position: integer(),
        # A resident's shelf carries each kind's definition (seshat#51);
        # the house's names and places alone.
        folder: nullable_string(),
        cites: boolean(),
        has_status: boolean(),
        layout: nullable_string(),
        sidecar: nullable_string(),
        adoption: string(),
        access: string(),
        household: boolean(),
        removable: boolean(),
        container: boolean(),
        user: boolean(),
        approvable: boolean(),
        approval: %Schema{
          type: :object,
          nullable: true,
          description:
            "How its documents wait on the witness (seshat#49), as its definition says."
        }
      },
      title: "ShelfKind",
      description:
        "A document kind as the shelf shows it (seshat#35): its name and its place, the server's; on a resident's shelf, its definition too."
    )
  end

  defp index_schema do
    object(
      [:kinds, :documents, :unadopted],
      %{
        kinds: %Schema{type: :array, items: ref("ShelfKind")},
        documents: %Schema{type: :array, items: ref("LibraryDocument")},
        unadopted: %Schema{type: :array, items: string()},
        runs: %Schema{
          type: :array,
          description: "A resident's latest index runs.",
          items:
            object(
              ~w(at outcome reason model scanned embedded chunks missing by)a,
              %{
                at: instant(),
                outcome: string(),
                reason: nullable_string(),
                model: nullable_string(),
                scanned: integer(),
                embedded: integer(),
                chunks: integer(),
                missing: integer(),
                by: nullable_string()
              }
            )
        },
        household_id: %Schema{
          type: :string,
          nullable: true,
          description: "The house's or a workspace's files: whose household."
        },
        workspace_id: %Schema{
          type: :string,
          description: "A succession workspace's files (seshat#114): its id."
        }
      },
      title: "LibraryIndex",
      description:
        "The library: its shelf's kinds, every registered document, the files waiting to be adopted; a resident's with the latest index runs, the house's with its household."
    )
  end

  defp hit_schema do
    object(
      ~w(path ordinal text kind title status source_repo source_commit source_path distance)a,
      %{
        path: string(),
        ordinal: integer(),
        text: string(),
        kind: string(),
        title: nullable_string(),
        status: nullable_string(),
        source_repo: nullable_string(),
        source_commit: nullable_string(),
        source_path: nullable_string(),
        distance: %Schema{type: :number}
      },
      title: "LibraryHit",
      description:
        "A passage the library's search found nearest a query (seshat): the document it is in and the words."
    )
  end

  defp pieces_schema do
    out =
      object(
        ~w(path title state note draft_url decided_at)a,
        %{
          path: string(),
          title: nullable_string(),
          state: string(),
          note: nullable_string(),
          draft_url: nullable_string(),
          decided_at: instant()
        }
      )

    object(
      [:for_review, :approved, :drafted],
      %{
        for_review: %Schema{
          type: :array,
          items:
            object(
              ~w(path kind ask title written_at last)a,
              %{
                path: string(),
                kind: string(),
                ask: %Schema{
                  type: :string,
                  nullable: true,
                  description: "What its kind's approval flow asks of the witness (seshat#49)."
                },
                title: nullable_string(),
                written_at: nullable_instant(),
                last:
                  object(
                    ~w(state note decided_at)a,
                    %{state: string(), note: nullable_string(), decided_at: instant()},
                    nullable: true
                  )
              }
            )
        },
        approved: %Schema{type: :array, items: out},
        drafted: %Schema{type: :array, items: out}
      },
      title: "Pieces",
      description:
        "The writing gate (seshat#42): pieces marked for review, approved (the reader drafts) and drafted (publish on Substack)."
    )
  end
end
