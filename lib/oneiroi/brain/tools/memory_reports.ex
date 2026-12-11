defmodule Oneiroi.Brain.Tools.MemoryReports do
  @moduledoc """
  The memory door (seshat#134 to #141, gaia#67, #68): one door for what
  went wrong with her memory, a correction or a not-found, its readback,
  her answers to his proposals and her standing consents.
  """

  alias Oneiroi.Brain.Tools.Spec
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Tools.Args
  import Oneiroi.Brain.Tools.Common

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    reasons = Seshat.memory_reasons()

    [
      spec(
        "memory_report",
        "The memory door (seshat#134): one door for what went wrong with your memory. kind correction fixes a fact in a record (a date, a name, a number, a citation, an attribution, a quotation) that you read whole this turn: subject is the record (a library path, or your own record as bookmark/12, letter/4, transcript/<key>#<turn>, journal/<day>#<n>, scenes/<day>#<n>), old is the exact words as you read them, new what they should read. kind not_found says you looked for something and could not find it: what you looked for, where you looked (looked_cited, citations, or a memory_traverse expression you ran, as you wrote it; looked_named, each search as you would describe it), and with found_later where it turned up (found). reason is one of #{Enum.join(reasons["correction"], ", ")} for a correction, #{Enum.join(reasons["not_found"], ", ")} for a not-found; other is your words when the reason is other. account is your short account for the platform, which reads it without your record's words: never quote them, a path, a citation or a chain of moves in it. The first call files nothing: it answers the report exactly as the platform will read it and a confirm code; call again with confirm to file. Corrections never erase: the old words stay in the record's history beside the correction. Not this door: report_file (your witness, a protected rail), platform_report (the machinery), memory_feedback (retrieval's ranking); a stance, a tag, a domain or a classification each has its own tool, and the door names it.",
        %{
          kind: %{type: "string", enum: ["correction", "not_found"]},
          subject: %{type: "string"},
          old: %{type: "string"},
          new: %{type: "string"},
          version: %{type: "string"},
          reason: %{type: "string"},
          other: %{type: "string"},
          account: %{type: "string"},
          what: %{type: "string"},
          looked_cited: %{type: "array", items: %{type: "string"}},
          looked_named: %{type: "array", items: %{type: "string"}},
          found: %{type: "string"},
          confirm: %{type: "string"}
        },
        [:kind, :reason, :account],
        kind: :write
      ),
      spec(
        "memory_report_list",
        "Your memory door (seshat#141): your filings, newest first, your witness's correction proposals waiting on your answer, and the notices to you (a correction he made, a write of his to a document of yours), unread first. With number, one filing whole: both its parts, the report as the platform was sent it and its status, and its notice; reading a filing whose notice is yours opens it. With notice (filing:<n> or write:<n>), opens that notice. Nothing in retrieval, ranking or triage reads any of this.",
        %{number: %{type: "integer"}, notice: %{type: "string"}},
        [],
        kind: :read
      ),
      spec(
        "memory_report_answer",
        "Answer your witness's correction of a record of yours (seshat#137), by its proposal number: accept lands it as yours with him its proposer, once its base is checked again; decline, with your note, changes nothing.",
        %{number: %{type: "integer"}, accept: %{type: "boolean"}, note: %{type: "string"}},
        [:number, :accept],
        kind: :write
      ),
      spec(
        "memory_report_consent",
        "Your standing consent (gaia#68) for a domain of your own life the agreement declares: given, a filing whose subject is in it sends the platform its account and other words; without it, the report is the bare entry. Read when a filing is made, never applied to a report already sent; give false to take it back.",
        %{domain: %{type: "string"}, give: %{type: "boolean"}},
        [:domain, :give],
        kind: :write
      )
    ]
  end

  @doc "Runs one of its tools."
  def call("memory_report", args, turn) do
    attrs =
      Map.take(
        args,
        ~w(kind subject old new version reason other account what looked_cited looked_named found confirm)
      )

    case Seshat.memory_report(turn.resident_id, attrs, turn.resident, turn) do
      {:ok, %{filed: false, preview: p, how: how}} ->
        "Not filed yet. The platform will read exactly this:\n#{p.text}\n" <>
          how_line(how) <>
          "To file it, call memory_report again with the same arguments and confirm: \"#{p.confirm}\"."

      {:ok, %{filed: true, filing: f}} ->
        "Filed as memory report #{f.number}" <>
          if(f.kind == "correction", do: " (#{f.how})", else: "") <>
          "; the platform has its report, and memory_report_list(number: #{f.number}) reads it back."

      {:ok, %{proposed: n}} ->
        "Proposed as correction #{n}; it waits on her answer."

      refused ->
        text(refused)
    end
  end

  def call("memory_report_list", %{"notice" => notice}, turn) when is_binary(notice) do
    with :ok <- Seshat.memory_open_notice(turn.resident_id, notice, turn.resident),
         do: "Notice #{notice} is open."
  end

  def call("memory_report_list", %{"number" => n}, turn) when not is_nil(n) do
    case integer(n) do
      nil ->
        not_done() <> "number is a filing's number."

      number ->
        case Seshat.memory_filing(turn.resident_id, number, turn.resident) do
          {:ok, r} -> readback_text(r)
          refused -> text(refused)
        end
    end
  end

  def call("memory_report_list", _args, turn) do
    filings = Seshat.memory_filings(turn.resident_id)
    waiting = Enum.filter(Seshat.memory_proposals(turn.resident_id), &(&1.state == "open"))
    notices = Seshat.memory_notices(turn.resident_id, "resident")

    Enum.join(
      [
        section("Filings", filings, &filing_line/1, "none yet"),
        section("His proposals waiting on you", waiting, &proposal_line/1, "none"),
        section(
          "Notices to you",
          Enum.sort_by(notices, &(&1.read_at != nil)),
          &notice_line/1,
          "none"
        )
      ],
      "\n\n"
    )
  end

  def call("memory_report_answer", args, turn) do
    case integer(args["number"]) do
      nil ->
        not_done() <> "number is a proposal's number."

      number ->
        case Seshat.memory_answer(
               turn.resident_id,
               number,
               args["accept"],
               args["note"],
               turn.resident
             ) do
          {:ok, %{filed: true, filing: f}} ->
            "Accepted: proposal #{number} landed as memory report #{f.number}."

          {:ok, %{declined: n}} ->
            "Declined proposal #{n}; nothing changed."

          refused ->
            text(refused)
        end
    end
  end

  def call("memory_report_consent", args, turn) do
    with :ok <-
           Seshat.memory_consent(turn.resident_id, args["domain"], args["give"], turn.resident),
         do:
           if(args["give"],
             do: "Consent given for #{args["domain"]}: from now, its filings send their account.",
             else:
               "Consent taken back for #{args["domain"]}: from now, its filings send the bare entry."
           )
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp how_line("proposal"), do: "Filed, it is a proposal: she answers it.\n"

  defp how_line("annotation"),
    do: "Filed, it is noted beside the record; the record's words stay.\n"

  defp how_line("in_place"), do: "Filed, it corrects the document in place, its history kept.\n"
  defp how_line("revision"), do: "Filed, it is the bookmark's fact revision.\n"
  defp how_line(_none), do: ""

  defp section(title, [], _line, none), do: "#{title}: #{none}."
  defp section(title, rows, line, _none), do: "#{title}:\n" <> Enum.map_join(rows, "\n", line)

  defp filing_line(%{kind: "correction"} = f),
    do:
      "##{f.number} correction (#{f.reason}, #{f.how}) of #{f.subject}: “#{f.old}” should read “#{f.new}”"

  defp filing_line(f),
    do:
      "##{f.number} not-found (#{f.reason}): #{f.what}" <>
        if(f.found, do: ", found at #{f.found}", else: "")

  defp proposal_line(p),
    do:
      "proposal #{p.number} (#{p.reason}) on #{p.subject}: “#{p.old}” should read “#{p.new}”. His account: #{p.account}"

  defp notice_line(n) do
    what =
      if n.kind == "write",
        do: "your witness wrote to #{n.path}",
        else: "your witness corrected #{n.subject} (#{n.reason}), filing #{n.filing}"

    "#{n.id}: #{what}" <> if(n.read_at, do: " (read)", else: " (unread)")
  end

  defp readback_text(r) do
    f = r.filing

    Enum.join(
      [
        filing_line(f),
        "Your account: #{f.account}" <> if(f.other, do: " (other: #{f.other})", else: ""),
        "Filed by #{f.filed_by}" <> if(f.proposal, do: ", from proposal #{f.proposal}", else: ""),
        "The report as sent: #{r.report_text}",
        "Its status: #{r.report_status}" <> if(r.report_note, do: " (#{r.report_note})", else: ""),
        case r.notice do
          nil -> "No notice."
          n -> "Notice #{n.id} to the #{n.to}: " <> if(n.read_at, do: "read.", else: "unread.")
        end
      ],
      "\n"
    )
  end

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end
