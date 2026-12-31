defmodule Oneiroi.Brain.Bookmarks.MemoryReports do
  @moduledoc """
  The memory door (seshat#134 to #141, gaia#67, #68): one door for what
  went wrong with her memory, a correction or a not-found, its readback
  and her answers to his proposals.
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    reasons = Seshat.memory_reasons()

    [
      spec(
        "memory_report",
        "The memory door (seshat#134): one door for what went wrong with your memory. kind handling names a noun part id in subject and a reason (wrong_match, wrong_alias, should_have_merged for a merge or proposal, wrong_domain or other). Withdraw to release a hold. She corrects a noun fact with a superseding observation. kind correction fixes a fact in a record (a date, a name, a number, a citation, an attribution, a quotation) that you read whole this turn: subject is the record (a library path, or your own record as bookmark/12, letter/4, transcript/<key>#<turn>, journal/<day>#<n>, scenes/<day>#<n>), old is the exact words as you read them, new what they should read. kind not_found says you looked for something and could not find it: what you looked for, where you looked (looked_cited, citations, or a memory_traverse expression you ran, as you wrote it; looked_run, a splat run you looked in: its run number, the expression it ran and, when it ran in a turn, that turn as <slug>:transcript/<conversation>/<turn>; looked_named, each search as you would describe it), and with found_later where it turned up (found). reason is one of #{Enum.join(reasons["correction"], ", ")} for a correction, #{Enum.join(reasons["not_found"], ", ")} for a not-found; other is your words when the reason is other. account is your short account for the platform, which reads it without your record's words: never quote them, a path, a citation or a chain of moves in it. Check the effect and its domain before confirming. The first filing call files nothing: it answers the report exactly as the platform will read it and a confirm code; call again with confirm to file. Corrections never erase: the old words stay in the record's history beside the correction. Not this door: report_file (your witness, a protected rail), platform_report (the machinery), memory_feedback (retrieval's ranking); a stance, a tag, a domain or a classification each has its own tool, and the door names it.",
        %{
          kind: %{type: "string", enum: ~w(correction not_found handling)},
          subject: %{type: "string"},
          old: %{type: "string"},
          new: %{type: "string"},
          version: %{type: "string"},
          reason: %{type: "string"},
          other: %{type: "string"},
          account: %{type: "string"},
          what: %{type: "string"},
          looked_cited: %{type: "array", items: %{type: "string"}},
          looked_run: %{
            type: "array",
            items: %{
              type: "object",
              properties: %{
                turn: %{type: "string"},
                run: %{type: "integer"},
                expression: %{type: "string"}
              },
              required: [:run, :expression]
            }
          },
          looked_named: %{type: "array", items: %{type: "string"}},
          found: %{type: "string"},
          confirm: %{type: "string"}
        },
        [:kind, :reason, :account],
        kind: :write,
        constraints: [
          %{when: {"kind", ~w(handling)}, all: ~w(subject)},
          %{when: {"kind", ~w(correction)}, all: ~w(subject old new)},
          %{when: {"kind", ~w(not_found)}, all: ~w(what)},
          %{
            when: {"kind", ~w(not_found)},
            at_least_one: ~w(looked_cited looked_run looked_named)
          },
          %{when: {"reason", ~w(other)}, all: ~w(other)},
          %{when: {"reason", ~w(found_later)}, all: ~w(found)}
        ]
      ),
      spec(
        "memory_report_found",
        "Add where a never_found turned up to your original filing. Give its number and a citation in found. Read the effect and domain, then repeat with confirm. The platform report stays unchanged.",
        %{number: %{type: "integer"}, found: %{type: "string"}, confirm: %{type: "string"}},
        [:number, :found],
        kind: :write
      ),
      spec(
        "memory_report_consent",
        "Decide whether to show the operator one filing's whole private part beside its report. Set decision to give for an exact preview, then repeat with confirm to consent. Take back your consent with revoke, say no to an ask with decline, or ask your witness once on your own filing with ask. This is not report_file, an effect's withdrawal, or a domain or contract change.",
        %{
          number: %{type: "integer"},
          decision: %{
            type: "string",
            enum: ~w(give revoke decline ask),
            description:
              "Use give to preview or grant consent, revoke to take it back, decline to say no to an ask, or ask to request your witness’s consent."
          },
          confirm: %{type: "string"}
        },
        [:number, :decision],
        kind: :write
      ),
      spec(
        "memory_report_effect",
        "Move your own filing’s effect by number. Withdraw stops it and restore resumes it immediately. Activate a filing from before effects by previewing it and repeating with confirm. Record changes stand.",
        %{
          number: %{type: "integer"},
          move: %{type: "string", enum: ~w(activate withdraw restore)},
          confirm: %{type: "string"}
        },
        [:number, :move],
        kind: :write
      ),
      spec(
        "memory_report_list",
        "Your memory door (seshat#141): your filings, newest first, your witness's correction proposals waiting on your answer, and the notices to you (a correction he made, a write of his to a document of yours), unread first. With number, one filing whole: both its parts, the report as the platform was sent it and its status, and its notice; reading a filing whose notice is yours opens it. With notice (filing:<n> or write:<n>), opens that notice. Read its effect, active periods, moves and turns it acted in. Read each owner's consent state separately. The triage resident sees only the report and whether the operator has a consented part.",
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
      )
    ]
  end

  @doc "Runs one of its tools."
  def call(_, %{"number" => n}, _) when not is_integer(n),
    do: not_done() <> "number must be an integer."

  def call(_, %{"confirm" => code}, _) when not is_binary(code),
    do: not_done() <> "confirm must be a string."

  def call("memory_report_list", %{"notice" => _, "number" => _}, _),
    do: not_done() <> "Give either notice or number."

  def call("memory_report_list", %{"notice" => n}, _) when not is_binary(n),
    do: not_done() <> "notice must be a string."

  def call("memory_report_answer", args, _)
      when not is_map_key(args, "accept") or not is_boolean(:erlang.map_get("accept", args)),
      do: not_done() <> "accept must be a boolean."

  def call("memory_report_consent", %{"confirm" => _, "decision" => d}, _) when d != "give",
    do: not_done() <> "confirm is only for decision give."

  def call("memory_report_consent", args, turn) do
    case Seshat.memory_consent(turn.resident_id, args, turn.resident, turn) do
      {:ok, %{text: line, body: body, confirm: code}} ->
        "Preview only. #{line}\n#{Toolkit.delivery_stored(body)}\nRepeat with confirm: \"#{code}\"."

      {:ok, %{text: line}} ->
        line

      {:error, %{details: [named: line]}} ->
        not_done() <> consent_hints(line)

      refusal ->
        text(refusal)
    end
  end

  def call(name, args, turn) when name in ~w(memory_report_found memory_report_effect) do
    move = if name == "memory_report_found", do: "report_found", else: args["move"]

    case invalid_move(name, move, args) do
      nil ->
        case Seshat.memory_move(
               turn.resident_id,
               Map.put(args, "move", move),
               turn.resident,
               turn
             ) do
          {:ok, %{text: line, confirm: code}} ->
            "Preview only. #{line} Repeat with confirm: \"#{code}\"."

          {:ok, %{text: line}} ->
            line

          refusal ->
            text(refusal)
        end

      why ->
        not_done() <> why
    end
  end

  def call("memory_report", args, turn) do
    allowed =
      case args["kind"] do
        "handling" ->
          ~w(kind subject reason other account confirm)

        "correction" ->
          ~w(kind subject old new version reason other account confirm)

        "not_found" ->
          ~w(kind reason other account what looked_cited looked_run looked_named found confirm)

        _ ->
          Map.keys(args)
      end

    case Map.keys(args) -- allowed do
      [key | _] -> not_done() <> "#{key} is not an argument of #{args["kind"]}."
      [] -> file(args, turn)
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
        case Seshat.memory_filing(turn.resident_id, number, turn.resident, turn) do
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
               turn.resident,
               turn
             ) do
          {:ok, %{filed: true, filing: f}} ->
            "Accepted: proposal #{number} landed as memory report #{f.number}.#{effect_suffix(turn, f)}"

          {:ok, %{declined: n}} ->
            "Declined proposal #{n}; nothing changed."

          refused ->
            text(refused)
        end
    end
  end

  # Use canonical family calls so Runtime can spell these in the turn’s
  # own grammar (brain/tools#10). Only the server's remedy names a tool.
  defp consent_hints(line) do
    Regex.replace(
      ~r/— use record_classify (journal|letter|self_letter)\/([0-9\/-]+)/,
      line,
      fn _, kind, id ->
        ~s|— use memory (action: "record_classify", kind: "#{kind}", id: "#{id}", domain)|
      end
    )
    |> String.replace(
      "— use domain_tag",
      ~s|— use memory (action: "domain_tag", session, turn, domain)|
    )
    |> String.replace(
      "— use record_classify",
      ~s|— use memory (action: "record_classify", kind, id, domain)|
    )
    |> String.replace(
      "— use noun_record",
      ~s|— use noun (action: "record", op: "narrow", noun, part, domain)|
    )
    |> String.replace("— use contract_propose", ~s|— use contract (action: "propose")|)
    |> String.replace("— use classify", ~s|— use document (action: "classify", path, domain)|)
  end

  defp file(attrs, turn) do
    case Seshat.memory_report(turn.resident_id, attrs, turn.resident, turn) do
      {:ok, %{filed: false, preview: p, how: how}} ->
        "Not filed yet. The platform will read exactly this:\n#{p.text}\n" <>
          how_line(how) <>
          "Effect: #{p.effect}\n" <>
          "To file it, repeat the report action with the same arguments and confirm: \"#{p.confirm}\"."

      {:ok, %{filed: true, filing: f}} ->
        if f.kind == "not_found", do: Toolkit.reach_capture_filing(f.number)

        "Filed as memory report #{f.number}" <>
          if(f.kind == "correction", do: " (#{f.how})", else: "") <>
          "; the platform has its report, and report_list with number #{f.number} reads it back.#{effect_suffix(turn, f)}"

      {:ok, %{proposed: n}} ->
        "Proposed as correction #{n}; it waits on her answer."

      refused ->
        text(refused)
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp invalid_move(kind, move, args) do
    extras = Map.keys(args) -- allowed(kind, move)

    cond do
      extras != [] ->
        "#{hd(extras)} is not an argument of #{kind}."

      not is_integer(args["number"]) ->
        "number must be a filing number."

      kind == "memory_report_effect" and move not in ~w(withdraw restore activate) ->
        "move must be withdraw, restore or activate."

      true ->
        nil
    end
  end

  defp allowed("memory_report_found", _), do: ~w(number found confirm)
  defp allowed("memory_report_effect", "activate"), do: ~w(number move confirm)
  defp allowed("memory_report_effect", _), do: ~w(number move)

  defp how_line("proposal"), do: "Filed, it is a proposal: she answers it.\n"

  defp how_line("annotation"),
    do: "Filed, it is noted beside the record; the record's words stay.\n"

  defp how_line("in_place"), do: "Filed, it corrects the document in place, its history kept.\n"
  defp how_line("revision"), do: "Filed, it is the bookmark's fact revision.\n"
  defp how_line(_none), do: ""

  defp section(title, [], _line, none), do: "#{title}: #{none}."
  defp section(title, rows, line, _none), do: "#{title}:\n" <> Enum.map_join(rows, "\n", line)

  defp filing_line(f),
    do:
      summary(f) <> "\nConsent: " <> consent_hints(Seshat.memory_consent_state(f, :resident).text)

  defp summary(%{kind: "correction"} = f),
    do:
      "##{f.number} correction (#{f.reason}, #{f.how}) of #{f.subject}: “#{f.old}” should read “#{f.new}”"

  defp summary(%{kind: "handling"} = f),
    do: "##{f.number} handling (#{f.reason}) of #{f.subject}"

  defp summary(f),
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

  defp effect_suffix(turn, f) do
    case Seshat.memory_readback(turn.resident_id, f, turn).effect do
      nil -> ""
      effect -> "\n" <> effect.text
    end
  end

  defp readback_text(r) do
    f = r.filing

    Enum.join(
      [
        filing_line(f) <> if(r.effect, do: "\nEffect: #{r.effect.text}", else: ""),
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
    do: Toolkit.spec_new(name, description, params, required, rules)
end
