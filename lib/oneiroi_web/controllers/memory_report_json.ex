defmodule OneiroiWeb.MemoryReportJSON do
  @moduledoc """
  The memory door's shapes for the witness (seshat#134 to #141, gaia#67,
  #68): her filings and his, his proposals, the notices of the dyad, the
  standing consents, a filing read back whole, and a filing's answer (its
  preview, its landing or his proposal). The dyad's alone: the operator
  reads memory reports only as platform reports (`FeedbackReport`).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "MemoryReportSent" => sent_schema(),
      "MemoryLooked" => looked_schema(),
      "MemoryCorrection" => correction_schema(),
      "MemoryFiling" => filing_schema(),
      "MemoryProposal" => proposal_schema(),
      "MemoryNotice" => notice_schema(),
      "MemoryConsent" => consent_schema(),
      "MemoryReports" => list_schema(),
      "MemoryReadback" => readback_schema(),
      "MemoryFilingAnswer" => answer_schema(),
      "MemoryAnnotations" => annotations_schema()
    }
  end

  # ---- renders ----

  @doc "The platform report as it was or will be sent."
  @spec sent(map() | nil) :: map() | nil
  def sent(nil), do: nil

  def sent(r) do
    %{
      memory_kind: r["memory_kind"],
      reason: r["reason"],
      other: r["other"],
      record_kind: if(r["restricted"] == true, do: "a restricted record", else: r["record_kind"]),
      day: r["day"],
      body: r["body"],
      restricted: r["restricted"] == true
    }
  end

  @doc "One filing, both its parts."
  @spec filing(map()) :: map()
  def filing(f),
    do: %{
      number: f.number,
      kind: f.kind,
      subject: f.subject,
      record_kind: f.record_kind,
      how: f.how,
      base: f.base,
      version: f.version,
      old: f.old,
      new: f.new,
      reason: f.reason,
      other: f.other,
      account: f.account,
      what: f.what,
      looked: Enum.map(f.looked || [], &%{cited: &1["cited"], named: &1["named"]}),
      found: f.found,
      report: sent(f.report),
      notice_to: f.notice_to,
      proposal: f.proposal,
      filed_by: f.filed_by,
      filed_at: f.filed_at
    }

  @doc "One of his proposals."
  @spec proposal(map()) :: map()
  def proposal(p),
    do: Map.take(p, ~w(number subject record_kind how base old new reason other account
                     proposed_by proposed_at state filing answer_note answered_at)a)

  @doc "One notice."
  @spec notice(map() | nil) :: map() | nil
  def notice(nil), do: nil

  def notice(n),
    do: Map.take(n, ~w(id kind to filing subject record_kind reason path hash at read_at)a)

  @doc "One consent."
  @spec consent(map()) :: map()
  def consent(c), do: Map.take(c, ~w(person domain given at)a)

  @doc "A filing read back whole (seshat#141)."
  @spec readback(map()) :: map()
  def readback(r),
    do: %{
      filing: filing(r.filing),
      report_text: r.report_text,
      report_number: r.report_number,
      report_status: r.report_status,
      report_note: r.report_note,
      notice: notice(r.notice)
    }

  # ---- schemas ----

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/#{name}"}
  defp nullable(name), do: %Schema{allOf: [ref(name)], nullable: true}
  defp string, do: %Schema{type: :string}
  defp nullable_string, do: %Schema{type: :string, nullable: true}
  defp at, do: %Schema{type: :string, format: :"date-time"}
  defp nullable_at, do: %Schema{type: :string, format: :"date-time", nullable: true}

  defp sent_schema do
    %Schema{
      title: "MemoryReportSent",
      description:
        "The platform report a filing sends (gaia#67, #68): never the private part's words, a path, a citation or a traversal; a restricted subject's is the bare entry, its record kind \"a restricted record\" and no account or other.",
      type: :object,
      additionalProperties: false,
      required: ~w(memory_kind reason other record_kind day body restricted)a,
      properties: %{
        memory_kind: %Schema{type: :string, enum: ~w(correction not_found)},
        reason: string(),
        other: nullable_string(),
        record_kind: string(),
        day: %Schema{type: :string, description: "YYYY-MM-DD"},
        body: %Schema{type: :string, nullable: true, description: "the filer's account"},
        restricted: %Schema{type: :boolean}
      }
    }
  end

  defp looked_schema do
    %Schema{
      title: "MemoryLooked",
      description:
        "One place a not-found looked (seshat#140): a citation, or a search named by hand; the private part's alone.",
      type: :object,
      additionalProperties: false,
      required: [:cited, :named],
      properties: %{
        cited: %Schema{type: :string, nullable: true, description: "a citation"},
        named: %Schema{type: :string, nullable: true, description: "a search named by hand"}
      }
    }
  end

  @doc "His correction's request body (seshat#135, #137), for the route's operation."
  @spec correction_schema() :: Schema.t()
  def correction_schema do
    %Schema{
      title: "MemoryCorrection",
      description:
        "His correction (seshat#135, #137): the subject, the version he was shown (`MemoryAnnotations.version`), the exact old words and the new, a closed reason with other's text, his account for the platform report, and the preview's confirm code to file it.",
      type: :object,
      required: [:subject, :version, :old, :new, :reason, :account],
      properties: %{
        subject: %Schema{
          type: :string,
          description:
            "a library path, or a record: bookmark/<n>, letter/<n>, transcript/<key>#<turn>, journal/<day>#<n>, scenes/<day>#<n>"
        },
        version: %Schema{type: :string, description: "the version he was shown"},
        old: %Schema{type: :string, description: "the exact words, as shown"},
        new: %Schema{type: :string},
        reason: %Schema{type: :string},
        other: %Schema{type: :string},
        account: %Schema{type: :string, description: "his account for the platform report"},
        confirm: %Schema{type: :string, description: "the preview's code"}
      }
    }
  end

  defp filing_schema do
    %Schema{
      title: "MemoryFiling",
      description:
        "One filing (seshat#134): its private part (a correction's subject, old and new words; a not-found's what, where she looked and where it turned up) and the platform report as it was sent.",
      type: :object,
      additionalProperties: false,
      required: ~w(number kind subject record_kind how base version old new reason other account
                   what looked found report notice_to proposal filed_by filed_at)a,
      properties: %{
        number: %Schema{type: :integer},
        kind: %Schema{type: :string, enum: ~w(correction not_found)},
        subject: %Schema{
          type: :string,
          nullable: true,
          description:
            "the record corrected (a library path or a record's form: bookmark/12, letter/4, transcript/<key>#<turn>, journal/<day>#<n>, scenes/<day>#<n>); a not-found's, where it turned up"
        },
        record_kind: nullable_string(),
        how: %Schema{
          type: :string,
          nullable: true,
          enum: ["in_place", "annotation", "revision", nil],
          description:
            "a correction's: in place, beside the record, or a bookmark's fact revision"
        },
        base: %Schema{type: :string, nullable: true, description: "the version it corrected"},
        version: %Schema{type: :string, nullable: true, description: "the version it made"},
        old: nullable_string(),
        new: nullable_string(),
        reason: string(),
        other: nullable_string(),
        account: string(),
        what: nullable_string(),
        looked: %Schema{type: :array, items: ref("MemoryLooked")},
        found: nullable_string(),
        report: ref("MemoryReportSent"),
        notice_to: %Schema{type: :string, nullable: true, enum: ["witness", "resident", nil]},
        proposal: %Schema{
          type: :integer,
          nullable: true,
          description: "the proposal it landed from"
        },
        filed_by: %Schema{type: :string, description: "resident or witness"},
        filed_at: at()
      }
    }
  end

  defp proposal_schema do
    %Schema{
      title: "MemoryProposal",
      description:
        "His correction of what is hers (seshat#137): open until she accepts (it lands, filing names it) or declines with her note.",
      type: :object,
      additionalProperties: false,
      required: ~w(number subject record_kind how base old new reason other account proposed_by
                   proposed_at state filing answer_note answered_at)a,
      properties: %{
        number: %Schema{type: :integer},
        subject: string(),
        record_kind: string(),
        how: string(),
        base: string(),
        old: string(),
        new: string(),
        reason: string(),
        other: nullable_string(),
        account: string(),
        proposed_by: string(),
        proposed_at: at(),
        state: %Schema{type: :string, enum: ~w(open accepted declined)},
        filing: %Schema{type: :integer, nullable: true},
        answer_note: nullable_string(),
        answered_at: nullable_at()
      }
    }
  end

  defp notice_schema do
    %Schema{
      title: "MemoryNotice",
      description:
        "A durable notice (seshat#139): `filing:<n>` for a correction, to the other party; `write:<n>` for a write of his to a document of hers (seshat#137), to her. Unread (read_at null) until its recipient opens it or the filing it names.",
      type: :object,
      additionalProperties: false,
      required: ~w(id kind to filing subject record_kind reason path hash at read_at)a,
      properties: %{
        id: string(),
        kind: %Schema{type: :string, enum: ~w(correction write)},
        to: %Schema{type: :string, enum: ~w(witness resident)},
        filing: %Schema{type: :integer, nullable: true},
        subject: nullable_string(),
        record_kind: nullable_string(),
        reason: nullable_string(),
        path: nullable_string(),
        hash: nullable_string(),
        at: at(),
        read_at: nullable_at()
      }
    }
  end

  defp consent_schema do
    %Schema{
      title: "MemoryConsent",
      description:
        "A domain owner's standing consent (gaia#68): given, a restricted subject's filing in that domain sends its account; read when a filing is made.",
      type: :object,
      additionalProperties: false,
      required: ~w(person domain given at)a,
      properties: %{
        person: %Schema{type: :string, description: "account:<id> or resident:<id>"},
        domain: string(),
        given: %Schema{type: :boolean},
        at: at()
      }
    }
  end

  defp list_schema do
    %Schema{
      title: "MemoryReports",
      description:
        "The memory door for the dyad (seshat#141): the filings newest first, his proposals, the notices (both directions, unread first), the consents and the closed reasons (seshat#138).",
      type: :object,
      additionalProperties: false,
      required: ~w(filings proposals notices consents reasons)a,
      properties: %{
        filings: %Schema{type: :array, items: ref("MemoryFiling")},
        proposals: %Schema{type: :array, items: ref("MemoryProposal")},
        notices: %Schema{type: :array, items: ref("MemoryNotice")},
        consents: %Schema{type: :array, items: ref("MemoryConsent")},
        reasons: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:correction, :not_found],
          properties: %{
            correction: %Schema{type: :array, items: string()},
            not_found: %Schema{type: :array, items: string()}
          }
        }
      }
    }
  end

  defp readback_schema do
    %Schema{
      title: "MemoryReadback",
      description:
        "One filing whole (seshat#141): both parts, the report exactly as sent, its number and status as the platform moved it, and its notice with its read state.",
      type: :object,
      additionalProperties: false,
      required: ~w(filing report_text report_number report_status report_note notice)a,
      properties: %{
        filing: ref("MemoryFiling"),
        report_text: %Schema{type: :string, description: "the report as the platform reads it"},
        report_number: %Schema{type: :integer, nullable: true},
        report_status: %Schema{
          type: :string,
          description: "new, in_work, resolved, closed, or \"not sent yet\""
        },
        report_note: nullable_string(),
        notice: nullable("MemoryNotice")
      }
    }
  end

  defp answer_schema do
    %Schema{
      title: "MemoryFilingAnswer",
      description:
        "A correction's answer (gaia#67, seshat#137): state preview (nothing filed; send confirm back to file it exactly as shown), filed (it landed: the readback), or proposed (his correction of hers, waiting on her answer).",
      type: :object,
      additionalProperties: false,
      required: ~w(state how preview filing proposal)a,
      properties: %{
        state: %Schema{type: :string, enum: ~w(preview filed proposed)},
        how: %Schema{
          type: :string,
          nullable: true,
          enum: ["in_place", "annotation", "revision", "proposal", nil]
        },
        preview: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:report, :text, :confirm],
          properties: %{
            report: ref("MemoryReportSent"),
            text: %Schema{type: :string, description: "the report exactly as it will be read"},
            confirm: %Schema{type: :string, description: "send back to file this report"}
          }
        },
        filing: nullable("MemoryReadback"),
        proposal: %Schema{type: :integer, nullable: true}
      }
    }
  end

  defp annotations_schema do
    %Schema{
      title: "MemoryAnnotations",
      description:
        "The corrections beside one record (seshat#136, #141), oldest first: each shown beside the record's own words, which stay as they are; and the version a correction of it binds to now.",
      type: :object,
      additionalProperties: false,
      required: [:subject, :version, :annotations],
      properties: %{
        subject: string(),
        version: %Schema{
          type: :string,
          nullable: true,
          description:
            "the version a correction of it binds to now (seshat#135), sent back as version; null when it is not correctable"
        },
        annotations: %Schema{type: :array, items: ref("MemoryFiling")}
      }
    }
  end
end
