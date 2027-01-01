defmodule OneiroiWeb.LibraryJSON do
  @moduledoc """
  The shapes the library routes answer with (seshat; apsu#49): the
  library index and its documents and shelf kinds, as
  `OneiroiWeb.LibraryController` renders a resident's and
  `Oneiroi.Seshat.household_files/2` the house's or a succession
  workspace's (seshat#76, #114) in the same shape; a search hit; the
  writing gate's pieces (seshat#42); and a citation followed for its
  reader (seshat#146, #147, #152). The library, household and
  pieces tests hold each answer to its schema, and the client's types
  are generated from these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @section %Schema{
    type: :object,
    required: [:id, :from, :written, :added],
    properties: %{
      id: %Schema{type: :string, format: :uuid},
      from: %Schema{type: :string},
      written: %Schema{type: :string},
      added: %Schema{type: :string}
    }
  }
  @paste_error %Schema{
    type: :object,
    required: [:error],
    properties: %{
      error: %Schema{
        type: :object,
        required: [:kind, :site, :meaning, :remedy],
        properties: %{
          kind: %Schema{type: :string},
          site: %Schema{type: :string},
          meaning: %Schema{type: :string},
          remedy: %Schema{type: :string},
          details: %Schema{
            type: :object,
            properties: %{
              path: %Schema{type: :string},
              section: @section,
              earlier: %Schema{
                type: :object,
                required: [:from, :written, :path],
                properties: %{
                  from: %Schema{type: :string},
                  written: %Schema{type: :string},
                  path: %Schema{type: :string}
                }
              }
            }
          }
        }
      }
    }
  }
  @paste_request %Schema{
    type: :object,
    required: [:text, :from, :written_at, :submission],
    properties: %{
      text: %Schema{type: :string},
      from: %Schema{type: :string, maxLength: 200},
      written_at: %Schema{
        type: :string,
        description: "RFC 3339 with offset, seconds optional"
      },
      submission: %Schema{type: :string, format: :uuid},
      link: %Schema{type: :string, maxLength: 2000},
      confirm_duplicate: %Schema{type: :boolean},
      path: %Schema{type: :string},
      with: %Schema{type: :string, maxLength: 200},
      title: %Schema{type: :string, maxLength: 200}
    }
  }
  @paste_answer %Schema{
    type: :object,
    required: [:path, :kind, :created, :changed, :indexed, :section, :placement],
    properties: %{
      path: %Schema{type: :string},
      kind: %Schema{type: :string},
      created: %Schema{type: :boolean},
      changed: %Schema{type: :boolean},
      indexed: %Schema{type: :boolean, description: "An index run was requested"},
      replayed: %Schema{type: :boolean},
      section: @section,
      placement: %Schema{
        type: :object,
        required: [:at],
        properties: %{
          at: %Schema{type: :string, enum: ["between", "end"]},
          later: %Schema{type: :integer},
          reason: %Schema{type: :string, enum: ["unparseable"]},
          line: %Schema{type: :integer}
        }
      }
    }
  }

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "LibraryDocument" => document_schema(),
      "ShelfKind" => shelf_kind_schema(),
      "PasteRequest" => @paste_request,
      "PasteAnswer" => @paste_answer,
      "PasteError" => @paste_error,
      "LibraryIndex" => index_schema(),
      "LibraryHit" => hit_schema(),
      "Pieces" => pieces_schema(),
      "CitationFollow" => follow_schema(),
      "CitationNotice" => notice_schema()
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
      ~w(path ordinal text kind title status source_repo source_commit source_path distance lineage commit indexed_path)a,
      %{
        lineage: nullable_string(),
        commit: nullable_string(),
        indexed_path: nullable_string(),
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

  # Every reason and notice by name (seshat#152): the closed list.
  defp reason_schema(nullable),
    do: %Schema{
      type: :string,
      enum: Enum.map(Oneiroi.Seshat.citation_reasons(), &Atom.to_string/1),
      nullable: nullable
    }

  defp notice_schema do
    object(
      [:reason, :words, :to],
      %{reason: reason_schema(false), words: string(), to: nullable_string()},
      title: "CitationNotice",
      description:
        "A notice on a citation that still resolves (seshat#146, #151, #152): changed since its pin, followed from a path (`to` where it is now), archived or removed, anchor not found, refetched since; `words` as the reader reads them."
    )
  end

  defp follow_schema do
    opens =
      object(
        [
          :scope,
          :kind,
          :path,
          :commit,
          :session,
          :turn,
          :key,
          :ref,
          :number,
          :act,
          :question,
          :respell,
          :section,
          :reply
        ],
        %{
          scope: nullable_string(),
          kind: string(),
          path: nullable_string(),
          commit: nullable_string(),
          session: nullable_string(),
          turn: nullable_string(),
          key: nullable_string(),
          ref: nullable_string(),
          number: %Schema{
            type: :integer,
            nullable: true,
            description:
              "A letter's, a letter to her next self's, a task's or a decision's number (apsu#70); a message's or a drafted reply's (xenia#25)."
          },
          act: %Schema{
            type: :string,
            nullable: true,
            description: "A step's id, `<task>.<k>` (sunna#223)."
          },
          question: %Schema{
            type: :string,
            nullable: true,
            description: "A question's citation, `<step>/q<n>` (sunna#223)."
          },
          respell: %Schema{
            type: :string,
            nullable: true,
            description:
              "The question an old alias cited as a step names, which a write stores in its place (sunna#223)."
          },
          section: %Schema{
            type: :string,
            nullable: true,
            description: "A section's number as its heading carries it, `6.3` (seshat#171)."
          },
          reply: %Schema{
            type: :integer,
            nullable: true,
            description: "A thread's reply's number, counted from 1 (seshat#171)."
          }
        },
        nullable: true
      )

    object(
      [:citation, :resolved, :label, :notices, :opens, :content, :reason, :words],
      %{
        citation: string(),
        resolved: boolean(),
        label: nullable_string(),
        notices: %Schema{type: :array, items: ref("CitationNotice")},
        opens: opens,
        content: nullable_string(),
        reason: reason_schema(true),
        words: nullable_string()
      },
      title: "CitationFollow",
      description:
        "One citation followed for the signed-in reader (seshat#146, #147): resolved, its label, its notices and where it opens now (`opens`: the scope as cited, the kind, the path and, for a versioned target, the commit opened; a transcript's session and turn; a source's key; a record's or pull request's ref; a letter's, task's or decision's number, a step's id, a question's citation and the question an old alias names, apsu#70); `content` the bytes at the pin when the pinned read was asked, or the record a letter, queue or decision target reads as; unresolved, the reason by name and its words (seshat#152), a hidden target reading exactly as an absent one. `reason` is null for the few words the closed list does not name."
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
      [:for_review, :approved, :drafted, :not_drafted],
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
        drafted: %Schema{type: :array, items: out},
        not_drafted: %Schema{
          type: :array,
          items:
            object(
              out.required ++ [:failed_at, :failed_reason],
              Map.merge(out.properties, %{failed_at: instant(), failed_reason: string()})
            )
        }
      },
      title: "Pieces",
      description:
        "The writing gate (seshat#42, seshat/library#12): pieces marked for review, approved (the reader drafts), drafted (publish on Substack) and not drafted (approve again or decline)."
    )
  end
end
