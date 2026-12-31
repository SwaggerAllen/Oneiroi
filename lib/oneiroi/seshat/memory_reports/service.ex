defmodule Oneiroi.Seshat.MemoryReports.Service do
  @moduledoc """
  The memory door (seshat#134 to #141, gaia#67, #68, kumbukumbu#147,
  brain#177): one door for what went wrong with her memory, a correction
  or a not-found. Every filing is one private part for the dyad and one
  platform report that describes it without the words; nobody chooses an
  audience.

  The order of a filing, each step refusing by name with nothing
  recorded, sent or noticed (a refused attempt emits nothing):

  1. Its arguments, each named when malformed, never guessed.
  2. Its subject, resolved now (`Oneiroi.Seshat.MemoryReports.MemorySubjects`), and
     whose it is (seshat#136, #137).
  3. For a correction: facts only (#136), the exact base (#135), the
     exact words, and from a turn, the words read whole in that turn
     (brain#177).
  4. The report as the platform will read it (gaia#67): refused when
     the account or an other's text holds the private part's words, a
     path, a citation or a traversal. No domain caps it (gaia#68): the
     account always goes once it passes that check.
  5. Shown before it goes: without `confirm`, the code of the report
     exactly as it will be sent, nothing is filed and the report is
     answered for her to read (gaia#67).
  6. Landed: in place through the library's write, beside the record as
     an annotation, or as a bookmark's fact revision; then the filing,
     its one notice to the other party (#139) and its one platform
     report. The same filing again is the same filing: its key records
     nothing new, and the report is keyed by it too.

  Only her retrieval reads effects (seshat#185). Neither triage nor the queue reads
  a filing; the door writes no bookmark, tag, domain, classification,
  weight or edge, and no letter goes to the triage resident (gaia#67).
  The door is not `report_file` (glitnir#9) and never touches it.

  Storage (seshat#134, spec §6.10): the stream `memory-reports-<id>`,
  whose event lines are in her repository's `records/events/` with the
  rest of her memory's (the export reads it under the `memory` prefix),
  folded for the readback; a correction's effect is in the record's own
  file (the document's Corrections line and history, the journal's and
  the scenes' rendered days).
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Journal
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.MemoryReports.Commands, as: C
  alias Oneiroi.Seshat.MemoryReports.MemoryReportCheck
  alias Oneiroi.Seshat.MemoryReports.MemoryReportsRouter
  alias Oneiroi.Seshat.MemoryReports.MemorySubjects
  alias Oneiroi.Seshat.MemoryReports.ReportMatches
  alias Oneiroi.Seshat.Provenance
  alias Oneiroi.Seshat.Store.MemoryFiling
  alias Oneiroi.Seshat.Store.MemoryNotice
  alias Oneiroi.Seshat.Store.MemoryProposal

  @correction_reasons ~w(date name number citation attribution quotation other)
  @not_found_reasons ~w(found_later never_found other)
  # Each thing a correction is not, and the door it has (seshat#136).
  @other_doors %{
    "stance" =>
      "a stance is revised with revision_add, and his proposed stance is hers to accept (kumbukumbu#30)",
    "style" => "style is not a fact: rewrite it with document_edit, or write to your witness",
    "tag" => "a tag is applied with tag_apply (brain#150)",
    "domain" =>
      "a domain is a classification: document_classify or record_classify (seshat#102, kumbukumbu#110)",
    "classification" =>
      "a document's classification is document_classify, or his proposal's classification_answer (seshat#102, #103); a record's is record_classify (kumbukumbu#110, #135)"
  }
  # Frontmatter keys that are another door's, never a fact's.
  @door_keys ~r/^\s*(domain|classification|person|labels|tags|status)\s*:/m
  @account_max 8_000

  @doc "The reasons each kind takes (seshat#138)."
  @spec reasons() :: %{String.t() => [String.t()]}
  def reasons,
    do: %{
      "correction" => @correction_reasons,
      "handling" =>
        ~w(wrong_match should_have_merged wrong_alias wrong_domain occurrence_miscomputed observation_misplaced other),
      "not_found" => @not_found_reasons
    }

  # ---- filing ----

  @doc """
  Files a correction or a not-found, or answers its preview (gaia#67).

  `attrs`: `kind` (correction or not_found), `reason`, `other` (with
  other), `account`, and `confirm` (the preview's code); a correction's
  `subject`, `old`, `new` and optional `version` (the base it read); a
  not-found's `what`, `looked_cited`, `looked_run` (splat runs,
  seshat/memory_reports#3), `looked_named` and `found`. `turn`
  is the filing turn (`%{turn_ref}`) for her, nil for his route.

  Answers `{:ok, %{filed: false, preview: report}}` when not confirmed,
  `{:ok, %{filed: true, filing: row}}` once landed, `{:ok, %{proposed:
  number, preview: report}}` for his correction of what is hers, or a
  refusal naming its check.
  """
  @spec file(String.t(), map(), Actor.t(), map() | nil) :: {:ok, map()} | {:error, Error.t()}
  def file(resident_id, attrs, %Actor{} = actor, turn \\ nil) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    case attrs["kind"] do
      "handling" -> handling(resident_id, attrs, actor, turn)
      "correction" -> correct(resident_id, attrs, actor, turn)
      "not_found" -> not_found(resident_id, attrs, actor, turn)
      other -> args("kind is handling, correction or not_found, not #{inspect(other)}")
    end
  end

  defp handling(id, a, actor, turn) do
    with :ok <- hers_to_file(actor),
         {:ok, reason} <- reason("handling", a),
         {:ok, account} <- account(a),
         {:ok, row, private} <- noun_subject(id, a["subject"], reason.reason),
         {:ok, report} <- report("handling", reason, account, "noun", private) do
      effect =
        reason.reason
        |> Annotations.effect_handling(row, room(id, turn))
        |> event_effect(id, reason.reason, row)

      p = his_part(preview(report, effect, a), row)

      if p.confirm == a["confirm"] do
        command = %C.FileMemory{
          actor: actor,
          at: Clock.now(),
          id: id,
          key: key(id, ["handling", row["id"], reason.reason, account, reason.other, p.confirm]),
          kind: "handling",
          subject: row["id"],
          record_kind: "noun",
          reason: reason.reason,
          other: reason.other,
          account: account,
          effect: filing_turn(effect, id, turn),
          report: report
        }

        filed(id, command, nil, actor)
      else
        {:ok, %{filed: false, preview: p, how: "handling"}}
      end
    end
  end

  # An event's two reasons (seshat/memory_reports#5): the effect names the
  # occurrence and the derivation filed against, or the placement.
  defp event_effect(effect, id, "occurrence_miscomputed", row) do
    Map.merge(effect, %{
      "reason" => "occurrence_miscomputed",
      "target" => row["occurrence"],
      "event" => row["noun"],
      "derivation" => Library.events_derivation(id, row["noun"], row["occurrence"])
    })
  end

  defp event_effect(effect, _id, "observation_misplaced", row),
    do:
      Map.merge(effect, %{
        "reason" => "observation_misplaced",
        "event" => row["noun"],
        "part" => row["part"]
      })

  defp event_effect(effect, _id, _reason, _row), do: effect

  # A hold on one of his statement parts or a quoted candidate acts on
  # her own reads alone (seshat/memory_reports#4): she is told so before
  # she confirms.
  defp his_part(p, %{"op" => op}) when op in ~w(state candidate),
    do:
      Map.put(
        p,
        :his_words,
        "This names his words. Held, it stays out of your own read, search and retrieval of the goal or project until you withdraw the report; the rendering of GOALS.md still shows it while it is on his list, and nothing changes his words, status or domain."
      )

  defp his_part(p, _), do: p

  defp noun_subject(id, subject, "occurrence_miscomputed") do
    {docs, _} = Library.noun_book_read(id, :resident, :outside)
    events = Enum.flat_map(docs, & &1.history)
    occurrence = subject |> to_string() |> String.split("#") |> List.last()
    row = Enum.find(events, &(&1["op"] in ~w(mint extra) and &1["occurrence"] == occurrence))

    if row,
      do: {:ok, row, private(events, row)},
      else: args("Name a held occurrence by its citation; ask for its citation first.")
  end

  defp noun_subject(id, subject, reason) do
    {docs, _} = Library.noun_book_read(id, :resident, :outside)
    events = Enum.flat_map(docs, & &1.history)
    row = Enum.find(events, &(&1["id"] == subject))

    allowed =
      case reason do
        "wrong_alias" -> ~w(alias)
        "should_have_merged" -> ~w(merge propose_merge)
        "observation_misplaced" -> ~w(place)
        # His statement part or a quoted candidate (seshat/memory_reports#4).
        _ -> ~w(create first alias observe merge propose_merge summary state candidate)
      end

    if row && row["op"] in allowed do
      {:ok, row, private(events, row)}
    else
      args("Name the noun part, alias or proposed pairing by its id for this reason.")
    end
  end

  defp private(events, row) do
    for e <- events,
        e["noun"] in [row["noun"], row["other"]],
        is_binary(e["text"]),
        do: {"the noun's words", e["text"]}
  end

  defp correct(resident_id, attrs, actor, turn) do
    with {:ok, reason} <- reason("correction", attrs),
         {:ok, account} <- account(attrs),
         {:ok, old, new} <- words(attrs),
         {:ok, s} <- MemorySubjects.resolve(resident_id, attrs["subject"], old),
         :ok <- whose(s, actor),
         :ok <- facts_only(old, new),
         {:ok, s} <- base(resident_id, s, attrs["version"], old, new, actor),
         :ok <- located(s, old),
         :ok <- read_whole(resident_id, s, old, actor, turn),
         {:ok, report} <-
           report("correction", reason, account, s.record_kind, [
             {"the correction's old words", old},
             {"the correction's new words", new}
           ]) do
      effect = Annotations.effect_correction(s, room(resident_id, turn))
      preview = preview(report, effect, attrs)

      cond do
        attrs["confirm"] != preview.confirm ->
          {:ok, %{filed: false, preview: preview, how: how(s, actor)}}

        actor.kind == :witness and s.owner == :resident ->
          propose(resident_id, s, old, new, reason, account, actor, preview)

        true ->
          land(
            resident_id,
            Map.put(s, :effect, filing_turn(effect, resident_id, turn)),
            old,
            new,
            reason,
            account,
            report,
            actor
          )
      end
    end
  end

  # His correction of what is hers waits on her (seshat#137).
  defp how(%{owner: :resident}, %Actor{kind: :witness}), do: "proposal"
  defp how(s, _actor), do: s.how

  defp propose(resident_id, s, old, new, reason, account, actor, preview) do
    command = %C.ProposeMemoryCorrection{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      subject: s.subject,
      record_kind: s.record_kind,
      how: s.how,
      base: s.base,
      old: old,
      new: new,
      reason: reason.reason,
      other: reason.other,
      account: account
    }

    with {:ok, [e]} <- MemoryReportsRouter.dispatch_recorded(command),
         do: {:ok, %{proposed: e.number, preview: preview}}
  end

  defp land(resident_id, s, old, new, reason, account, report, actor) do
    key = key(resident_id, ["correction", s.subject, s.base, old, new, reason.reason])

    case filing_by_key(resident_id, key) do
      %MemoryFiling{} = filed ->
        send_report(resident_id, filed, actor)
        {:ok, %{filed: true, filing: filed}}

      nil ->
        with {:ok, version} <- apply_correction(resident_id, s, old, new, reason, actor) do
          command = %C.FileMemory{
            actor: actor,
            at: Clock.now(),
            id: resident_id,
            key: key,
            kind: "correction",
            effect: s.effect,
            subject: s.subject,
            record_kind: s.record_kind,
            how: s.how,
            base: s.base,
            version: version,
            old: old,
            new: new,
            reason: reason.reason,
            other: reason.other,
            account: account,
            report: report,
            notice_to: other_party(actor)
          }

          filed(resident_id, command, s, actor)
        end
    end
  end

  defp filed(resident_id, command, s, actor) do
    with {:ok, _events} <- MemoryReportsRouter.dispatch_recorded(command),
         _ = after_annotation(resident_id, s, actor),
         {:ok, filing} <- filed_row(resident_id, command.key) do
      send_report(resident_id, filing, actor)

      with :ok <- Library.noun_book_archive_report(filing, actor),
           do: {:ok, %{filed: true, filing: filing}}
    end
  end

  defp not_found(resident_id, attrs, actor, turn) do
    with :ok <- hers_to_file(actor),
         {:ok, reason} <- reason("not_found", attrs),
         {:ok, account} <- account(attrs),
         {:ok, what} <- required_text(attrs["what"], "what is what you looked for, in your words"),
         {:ok, cited} <- cited_places(resident_id, attrs["looked_cited"]),
         {:ok, runs} <- run_places(resident_id, attrs["looked_run"]),
         {:ok, named} <- named_places(attrs["looked_named"]),
         :ok <- some_place(cited ++ runs, named),
         {:ok, found} <- found(resident_id, reason.reason, attrs["found"]),
         {:ok, target} <- found_target(resident_id, found),
         record_kind = if(target, do: target.record_kind, else: "record"),
         private =
           Enum.map(cited, &{"a place you looked", &1}) ++
             Enum.map(runs, &{"a splat run you looked in", &1.written}) ++
             Enum.map(named, &{"a search you named by hand", &1}) ++
             if(found, do: [{"where it turned up", found}], else: []) ++
             [{"what you looked for", what}],
         {:ok, report} <- report("not_found", reason, account, record_kind, private) do
      effect = Annotations.effect_miss(reason.reason, target, room(resident_id, turn))
      preview = preview(report, effect, attrs)

      if attrs["confirm"] != preview.confirm,
        do: {:ok, %{filed: false, preview: preview, how: nil}},
        else:
          file_not_found(resident_id, actor, %{
            effect: filing_turn(effect, resident_id, turn),
            what: what,
            looked:
              Enum.map(cited, &%{"cited" => &1}) ++
                Enum.map(runs, &%{"cited" => &1.written, "run" => &1.run}) ++
                Enum.map(named, &%{"named" => &1}),
            found: found,
            record_kind: record_kind,
            reason: reason,
            account: account,
            report: report
          })
    end
  end

  defp file_not_found(resident_id, actor, nf) do
    key =
      key(resident_id, [
        "not_found",
        nf.what,
        inspect(nf.looked),
        nf.found,
        nf.reason.reason,
        nf.account
      ])

    case filing_by_key(resident_id, key) do
      %MemoryFiling{} = filed ->
        send_report(resident_id, filed, actor)
        {:ok, %{filed: true, filing: filed}}

      nil ->
        command = %C.FileMemory{
          actor: actor,
          at: Clock.now(),
          id: resident_id,
          key: key,
          kind: "not_found",
          subject: nf.found,
          record_kind: nf.record_kind,
          reason: nf.reason.reason,
          other: nf.reason.other,
          account: nf.account,
          effect: nf.effect,
          what: nf.what,
          looked: nf.looked,
          found: nf.found,
          report: nf.report
        }

        filed(resident_id, command, nil, actor)
    end
  end

  @doc "Checks a requested move before dispatch, and again against the stream in the ledger."
  def move(id, attrs, actor, turn) do
    n = attrs["number"]
    move = attrs["move"]
    confirm = attrs["confirm"]
    f = if is_integer(n), do: filing(id, n)

    cond do
      is_nil(f) ->
        args("number: no filing #{inspect(n)}")

      move not in ~w(activate report_found withdraw restore) ->
        args("move must be activate, withdraw, restore or report_found")

      move == "report_found" ->
        add_found(f, actor, turn, confirm, attrs["found"])

      move == "activate" ->
        checked_move(f, actor, turn, move, confirm, nil)

      not is_nil(confirm) ->
        args("confirm is not an argument of #{move}")

      true ->
        immediate(f, actor, move, turn)
    end
  end

  defp face_preview(%{"family" => "face"}, f), do: " Face “#{f.what}”."
  defp face_preview(_, _), do: ""

  defp add_found(f, actor, turn, confirm, found) do
    cond do
      actor.kind != :resident -> args("report_found is the resident's alone")
      not present?(found) -> args("found must name a citation")
      true -> checked_move(f, actor, turn, "report_found", confirm, found)
    end
  end

  defp immediate(f, actor, move, turn) do
    key = Map.get(turn, :turn_ref)

    if present?(key),
      do: checked_move(f, actor, turn, move, key, nil),
      else: args("a move needs a turn ref or request id")
  end

  defp checked_move(f, actor, turn, move, key, found) do
    with :ok <- Annotations.effect_check(Annotations.effect_of(f), actor, move, key, found),
         {:ok, next} <- transition(f, move, found, turn) do
      token = code({f.resident_id, f.number, move, next})

      cond do
        is_nil(key) ->
          face = face_preview(next, f)

          text =
            Annotations.effect_preview(next) <> face <> " The platform report stays unchanged."

          {:ok, %{text: text, confirm: token}}

        move in ~w(activate report_found) and key != token ->
          args("confirm does not match this preview")

        true ->
          dispatch_move(f, actor, move, key, next)
      end
    else
      {:repeat, answer} ->
        with :ok <- Library.noun_book_archive_report(f, actor), do: {:ok, %{text: answer}}

      refusal ->
        refusal
    end
  end

  defp transition(_f, "withdraw", _, _), do: {:ok, %{"state" => "withdrawn"}}
  defp transition(_f, "restore", _, _), do: {:ok, %{"state" => "active"}}

  defp transition(%{kind: "correction"} = f, "activate", _, turn) do
    with {:ok, s} <- MemorySubjects.resolve(f.resident_id, f.subject, f.old),
         do: {:ok, Annotations.effect_correction(s, room(f.resident_id, turn))}
  end

  defp transition(f, _, found, turn) do
    with {:ok, s} <- MemorySubjects.found_target(f.resident_id, found || f.found) do
      domains = Annotations.effect_of(f)["domains"] ++ room(f.resident_id, turn)
      {:ok, Map.put(Annotations.effect_miss("found_later", s, domains), "citation", found)}
    end
  end

  defp dispatch_move(f, actor, move, key, next) do
    c = %C.MoveMemoryEffect{
      id: f.resident_id,
      actor: actor,
      at: Clock.now(),
      number: f.number,
      move: move,
      request: key,
      effect: next
    }

    with {:ok, _} <- MemoryReportsRouter.dispatch_recorded(c),
         {:ok, updated, answer} <- moved(f, actor, move, key, next) do
      with :ok <- Library.noun_book_archive_report(updated, actor), do: {:ok, %{text: answer}}
    end
  end

  # The filing once it shows the move, which is when the move answers as
  # its own repeat would: at once on time, waited for when the read copy
  # is late (seshat/memory_reports#12).
  defp moved(f, actor, move, key, next) do
    shown = fn ->
      updated = filing(f.resident_id, f.number)

      case Annotations.effect_check(
             Annotations.effect_of(updated),
             actor,
             move,
             key,
             next["target"]
           ) do
        {:repeat, answer} -> {updated, answer}
        _not_yet -> nil
      end
    end

    case late_row(shown) do
      {updated, answer} ->
        {:ok, updated, answer}

      nil ->
        {:error,
         Error.caught(:seshat_recorded_late, :seshat_memory_move_late, :consistency_timeout,
           number: f.number
         )}
    end
  end

  # A filing just recorded, waited for when its read copy is late
  # (seshat/memory_reports#12); still unread after the wait, the filing is
  # answered as recorded, and never filed again.
  defp filed_row(resident_id, key) do
    case late_row(fn -> filing_by_key(resident_id, key) end) do
      nil ->
        {:error,
         Error.caught(:seshat_recorded_late, :seshat_memory_filing_late, :consistency_timeout)}

      filing ->
        {:ok, filing}
    end
  end

  defp late_row(read), do: Oneiroi.Awaited.readable(read, Library.late_row_wait_ms())

  # ---- his proposals, her answers ----

  @doc """
  Her answer to his correction (seshat#137): accepted, it lands as hers
  with him its proposer, after its base is checked again (#135), and
  makes his notice and the report; declined, with her note, nothing.
  """
  @spec answer(String.t(), integer(), boolean(), String.t() | nil, Actor.t()) ::
          {:ok, map()} | {:error, Error.t()}
  def answer(resident_id, number, accept, note, %Actor{} = actor, turn \\ nil) do
    with :ok <- hers_to_answer(actor),
         {:ok, p} <- open_proposal(resident_id, number) do
      if accept == true,
        do: accept(resident_id, p, actor, turn),
        else: decline(resident_id, p, note, actor)
    end
  end

  defp accept(resident_id, p, actor, turn) do
    witness = proposer_actor(p)

    with {:ok, s} <- MemorySubjects.resolve(resident_id, p.subject, p.old),
         {:ok, s} <- base(resident_id, s, p.base, p.old, p.new, witness),
         :ok <- located(s, p.old),
         reason = %{reason: p.reason, other: p.other},
         {:ok, report} <-
           report("correction", reason, p.account, s.record_kind, [
             {"the correction's old words", p.old},
             {"the correction's new words", p.new}
           ]),
         {:ok, version} <- apply_correction(resident_id, s, p.old, p.new, reason, actor) do
      command = %C.AcceptMemoryProposal{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: p.number,
        effect:
          filing_turn(
            Annotations.effect_correction(s, room(resident_id, turn)),
            resident_id,
            turn
          ),
        key: key(resident_id, ["proposal", Integer.to_string(p.number)]),
        version: version,
        report: report
      }

      with {:ok, _events} <- MemoryReportsRouter.dispatch_recorded(command),
           _ = after_annotation(resident_id, s, actor),
           {:ok, filing} <- filed_row(resident_id, command.key) do
        # The report's words are his account: he is its reporter.
        send_report(resident_id, filing, witness)
        {:ok, %{filed: true, filing: filing}}
      end
    end
  end

  defp decline(resident_id, p, note, actor) do
    command = %C.DeclineMemoryProposal{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      number: p.number,
      note: note_or(note)
    }

    with {:ok, _} <- MemoryReportsRouter.dispatch_recorded(command),
         do: {:ok, %{declined: p.number}}
  end

  # ---- notices ----

  @doc """
  Opens a notice (seshat#139), its recipient's act alone: `filing:<n>` or
  `write:<n>`. Opening it again is nothing.
  """
  @spec open_notice(String.t(), String.t(), Actor.t()) :: :ok | {:error, Error.t()}
  def open_notice(resident_id, notice, %Actor{} = actor) do
    command = %C.OpenMemoryNotice{actor: actor, at: Clock.now(), id: resident_id, notice: notice}
    with {:ok, _} <- MemoryReportsRouter.dispatch_recorded(command), do: :ok
  end

  @doc "The notices for `to` (`witness` or `resident`), unread first and then newest first; listing marks nothing read."
  @spec notices(String.t(), String.t()) :: [MemoryNotice.t()]
  def notices(resident_id, to) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(n in MemoryNotice,
          where: n.resident_id == ^resident_id and n.to == ^to,
          order_by: [desc: n.at]
        )
      )
    end)
  end

  # ---- reads (seshat#141) ----

  @doc "Her filings, newest first: the dyad's alone."
  @spec list(String.t()) :: [MemoryFiling.t()]
  def list(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(f in MemoryFiling, where: f.resident_id == ^resident_id, order_by: [desc: f.number])
      )
    end)
  end

  @doc "His correction proposals, newest first."
  @spec proposals(String.t()) :: [MemoryProposal.t()]
  def proposals(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(p in MemoryProposal,
          where: p.resident_id == ^resident_id,
          order_by: [desc: p.number]
        )
      )
    end)
  end

  @doc """
  One filing whole (seshat#141): both parts, the report as it was sent,
  its status as the platform moved it, and for a correction its notice
  and whether it is read. The notice's recipient reading it opens it
  (seshat#139); the sender's reading marks nothing.
  """
  @spec get(String.t(), integer(), Actor.t(), map() | nil) :: {:ok, map()} | {:error, Error.t()}
  def get(resident_id, number, %Actor{} = actor, turn) do
    case filing(resident_id, number) do
      nil ->
        {:error,
         Error.new(:seshat_memory_no_filing, :seshat_memory_reports_get_absent,
           named: "no filing #{inspect(number)}"
         )}

      f ->
        if f.notice_to == Atom.to_string(actor.kind),
          do: open_notice(resident_id, "filing:#{f.number}", actor)

        {:ok, readback(resident_id, filing(resident_id, number), turn)}
    end
  end

  @doc "A filing as the readback shows it: the row, the report as sent with its status, and the notice."
  @spec readback(String.t(), MemoryFiling.t(), map() | nil) :: map()
  def readback(resident_id, %MemoryFiling{resident_id: resident_id} = f, turn) do
    sent = Gaia.memory_report(report_key(resident_id, f))

    notice =
      Scope.resident(resident_id, fn ->
        Repo.one(
          from(n in MemoryNotice,
            where: n.resident_id == ^resident_id and n.id == ^"filing:#{f.number}"
          )
        )
      end)

    %{
      filing: f,
      effect: effect(f, turn),
      report_text: Gaia.memory_report_text(f.report),
      report_number: sent && sent.number,
      report_status: (sent && sent.status) || "not sent yet",
      report_note: sent && sent.note,
      notice: notice
    }
  end

  @doc """
  The version a correction of `subject` binds to now (seshat#135), for a
  route to show beside the record it offers to correct: `{:ok, version}`,
  or the refusal a correction of it would meet.
  """
  @spec subject_version(String.t(), String.t()) :: {:ok, String.t()} | {:error, Error.t()}
  def subject_version(resident_id, subject) do
    with {:ok, s} <- MemorySubjects.resolve(resident_id, subject), do: {:ok, s.version}
  end

  @doc "The corrections beside a record (seshat#136, #141), oldest first."
  @spec annotations(String.t(), String.t()) :: [MemoryFiling.t()]
  def annotations(resident_id, subject), do: Annotations.of(resident_id, subject)

  # ---- the checks ----

  defp reason(kind, attrs) do
    given = attrs["reason"]
    allowed = reasons()[kind]

    cond do
      kind == "correction" and Map.has_key?(@other_doors, given) ->
        {:error,
         Error.new(:seshat_memory_other_door, :seshat_memory_reports_not_a_fact,
           named: "a #{given} is not a fact: #{@other_doors[given]}"
         )}

      given not in allowed ->
        args("reason for a #{kind} is one of #{Enum.join(allowed, ", ")}, not #{inspect(given)}")

      given == "other" ->
        with {:ok, other} <-
               required_text(attrs["other"], "other is your short text for a reason of other"),
             do: {:ok, %{reason: given, other: other}}

      present?(attrs["other"]) ->
        args("other is only for a reason of other")

      true ->
        {:ok, %{reason: given, other: nil}}
    end
  end

  defp account(attrs) do
    with {:ok, text} <-
           required_text(attrs["account"], "account is your short account for the platform") do
      if String.length(text) > @account_max,
        do: args("account is at most #{@account_max} characters"),
        else: {:ok, text}
    end
  end

  defp words(attrs) do
    with {:ok, old} <- exact(attrs["old"], "old is the exact words you replace, as you read them"),
         {:ok, new} <- exact(attrs["new"], "new is the words that replace them") do
      if old == new, do: args("old and new are the same words"), else: {:ok, old, new}
    end
  end

  defp exact(text, named) when is_binary(text),
    do: if(String.trim(text) == "", do: args(named), else: {:ok, text})

  defp exact(_text, named), do: args(named)

  defp required_text(text, named) when is_binary(text),
    do: if(String.trim(text) == "", do: args(named), else: {:ok, String.trim(text)})

  defp required_text(_text, named), do: args(named)

  defp present?(text), do: is_binary(text) and String.trim(text) != ""

  # Each surface keeps its owner (seshat#136): his words are his alone;
  # hers are hers, his corrections of them proposals (#137).
  defp whose(%{owner: :witness} = s, %Actor{kind: :resident}),
    do:
      {:error,
       Error.new(:seshat_memory_not_yours, :seshat_memory_reports_his_words,
         named:
           "#{s.subject} is your witness's own words, which he alone corrects; you can still write to him that you think it is wrong"
       )}

  defp whose(_s, %Actor{kind: kind}) when kind in [:resident, :witness], do: :ok

  defp whose(_s, _actor),
    do: {:error, Error.new(:seshat_memory_not_yours, :seshat_memory_reports_party)}

  defp facts_only(old, new) do
    if Regex.match?(@door_keys, old) or Regex.match?(@door_keys, new),
      do:
        {:error,
         Error.new(:seshat_memory_other_door, :seshat_memory_reports_frontmatter,
           named:
             "those words are a document's classification or status, not a fact: #{@other_doors["classification"]}"
         )},
      else: :ok
  end

  # The exact base (seshat#135): the version named, or for her, the one
  # her turn read; a record moved past it is refused, naming what it
  # holds now. A document already holding this very correction is the
  # same correction resumed (its write landed and its filing did not).
  defp base(resident_id, s, version, old, new, actor) do
    named = if present?(version), do: String.trim(version), else: nil

    cond do
      is_nil(named) and actor.kind == :witness ->
        args("version is the version of #{s.subject} you were shown")

      is_nil(named) or named == s.version ->
        {:ok, Map.put(s, :base, s.version)}

      s.how == "in_place" and resumed?(resident_id, s, named, old, new) ->
        {:ok, s |> Map.put(:base, named) |> Map.put(:resumed, true)}

      true ->
        moved(s)
    end
  end

  defp moved(s),
    do:
      {:error,
       Error.new(:seshat_memory_moved, :seshat_memory_reports_moved,
         named:
           "#{s.subject} has moved past the version read: it now holds version #{String.slice(s.version, 0, 12)}"
       )}

  # A write that landed before its filing did (a restart between them):
  # the file now is the base with the span replaced and a Corrections
  # line more, so filing again finishes the same correction.
  defp resumed?(resident_id, s, base, old, new) do
    case Library.versions_content(resident_id, s.path, base) do
      {:ok, words} ->
        count(words, old) == 1 and
          without_line(String.replace(words, old, new, global: false)) == without_line(s.text) and
          without_line(s.text) != String.trim_trailing(s.text)

      _none ->
        false
    end
  end

  defp without_line(text) do
    text
    |> String.trim_trailing()
    |> String.replace(~r/(\n\nCorrections: [^\n]*|; [^;\n]*)\z/, "")
    |> String.trim_trailing()
  end

  defp located(%{resumed: true}, _old), do: :ok

  defp located(s, old) do
    case count(s.text, old) do
      1 ->
        :ok

      0 ->
        {:error,
         Error.new(:seshat_memory_words_absent, :seshat_memory_reports_words_absent,
           named: "#{s.subject} does not hold those exact words in the version read"
         )}

      n when s.how == "in_place" ->
        args(
          "#{s.subject} holds those words #{n} times; quote more of them, so they name one place"
        )

      _many ->
        :ok
    end
  end

  defp count(text, words), do: length(:binary.matches(text, words))

  # Read whole first (brain#177, seshat#135): a correction from a turn
  # replaces only words the turn was shown whole. A document's pages
  # are read at its version; a record's, its words.
  defp read_whole(_resident_id, _s, _old, %Actor{kind: :witness}, _turn), do: :ok
  defp read_whole(_resident_id, %{resumed: true}, _old, _actor, _turn), do: :ok

  defp read_whole(resident_id, s, old, _actor, turn) do
    shown = Kumbukumbu.turn_shown(resident_id, turn && Map.get(turn, :turn_ref))

    if Enum.any?(s.shown, &whole?(&1, s, shown, old)),
      do: :ok,
      else: not_read(s, shown)
  end

  defp whole?("file:" <> path, s, shown, old) do
    pages = for {"file:" <> ^path <> "@" <> hash, text, from} <- shown, do: {hash, text, from}

    if s.path == path do
      # Her library document: the span's place, covered by the pages read
      # of this version.
      span_read?(s, old, for({h, t, f} <- pages, h == s.version, do: {f, f + String.length(t)}))
    else
      # A record rendered into a file (a journal day, the scenes): the
      # words, whole on one page read.
      Enum.any?(pages, fn {_h, text, _f} -> String.contains?(text, old) end)
    end
  end

  defp whole?(ref, _s, shown, old),
    do: Enum.any?(shown, fn {r, text, _f} -> r == ref and String.contains?(text, old) end)

  defp span_read?(s, old, ranges) do
    case :binary.match(s.text, old) do
      {byte, len} ->
        start = String.length(binary_part(s.text, 0, byte))
        covered?(ranges, start, start + String.length(binary_part(s.text, byte, len)))

      :nomatch ->
        false
    end
  end

  defp covered?(ranges, start, stop) do
    ranges
    |> Enum.sort()
    |> Enum.reduce_while(start, fn {from, upto}, reached ->
      cond do
        reached >= stop -> {:halt, reached}
        from <= reached and upto > reached -> {:cont, upto}
        true -> {:cont, reached}
      end
    end)
    |> Kernel.>=(stop)
  end

  defp not_read(s, shown) do
    older? =
      Enum.any?(shown, fn {ref, _t, _f} ->
        String.starts_with?(ref, "file:#{s.path}@") and ref != "file:#{s.path}@#{s.version}"
      end)

    if older? and s.how == "in_place",
      do: moved(s),
      else:
        {:error,
         Error.new(:seshat_memory_not_read, :seshat_memory_reports_not_read,
           named:
             "this turn has not read the words it would replace in #{s.subject} whole: read them first (#{read_with(s)}), then correct them"
         )}
  end

  defp read_with(%{record_kind: "bookmark"}), do: "bookmark_open"
  defp read_with(%{record_kind: "letter"}), do: "letter_list with its number"
  defp read_with(%{record_kind: "transcript"}), do: "transcript_read"
  defp read_with(%{record_kind: "journal_row"}), do: "journal_read"
  defp read_with(_s), do: "library_read, every page holding them"

  defp hers_to_file(%Actor{kind: :resident}), do: :ok

  defp hers_to_file(_actor),
    do:
      {:error,
       Error.new(:seshat_memory_not_yours, :seshat_memory_reports_not_found_hers,
         named: "a not-found is hers to file: her witness files none"
       )}

  defp hers_to_answer(%Actor{kind: :resident}), do: :ok

  defp hers_to_answer(_actor),
    do:
      {:error,
       Error.new(:seshat_memory_not_yours, :seshat_memory_reports_answer_hers,
         named: "a correction proposed to her is hers alone to answer"
       )}

  defp cited_places(_resident_id, nil), do: {:ok, []}

  defp cited_places(resident_id, places) when is_list(places) do
    Enum.reduce_while(places, {:ok, []}, fn place, {:ok, names} ->
      case is_binary(place) && cited_place(resident_id, place) do
        {:ok, name} -> {:cont, {:ok, names ++ [name]}}
        {:error, _} = refused -> {:halt, refused}
        _not_text -> {:halt, args("looked_cited is a list of citations")}
      end
    end)
  end

  defp cited_places(_resident_id, _other), do: args("looked_cited is a list of citations")

  # A place she cites (#140): one record's citation, or a traversal's
  # (kumbukumbu#148), each resolved under her own read rights.
  defp cited_place(resident_id, place) do
    if MemorySubjects.traversal?(place),
      do: MemorySubjects.traversal_place(resident_id, place),
      else: MemorySubjects.place(resident_id, place)
  end

  # A splat's run she names as where she looked (seshat/memory_reports#3),
  # resolved under her own read rights and nothing run or recorded.
  defp run_places(_resident_id, nil), do: {:ok, []}

  defp run_places(resident_id, places) when is_list(places) do
    Enum.reduce_while(places, {:ok, []}, fn place, {:ok, runs} ->
      case MemorySubjects.run_place(resident_id, place) do
        {:ok, run} -> {:cont, {:ok, runs ++ [run]}}
        refused -> {:halt, refused}
      end
    end)
  end

  defp run_places(resident_id, _other), do: MemorySubjects.run_place(resident_id, nil)

  defp named_places(nil), do: {:ok, []}

  defp named_places(places) when is_list(places) do
    if Enum.all?(places, &present?/1),
      do: {:ok, Enum.map(places, &String.trim/1)},
      else: args("looked_named is a list of your own descriptions of each search")
  end

  defp named_places(_other),
    do: args("looked_named is a list of your own descriptions of each search")

  defp some_place([], []),
    do:
      args(
        "name where you looked: looked_cited (citations), looked_run (a splat's run) or looked_named (each search as you would describe it)"
      )

  defp some_place(_cited, _named), do: :ok

  defp found(resident_id, "found_later", place) when is_binary(place),
    do: MemorySubjects.place(resident_id, place)

  defp found(_resident_id, "found_later", _none),
    do: args("found is where it turned up, a citation: a found_later names it")

  defp found(_resident_id, _reason, place) do
    if present?(place),
      do: args("found is for a reason of found_later"),
      else: {:ok, nil}
  end

  defp found_target(_, nil), do: {:ok, nil}
  defp found_target(id, place), do: MemorySubjects.found_target(id, place)

  # The room used to scope an effect may include the subject's domains
  # or omit the filing turn entirely. Keep the turn separately so consent
  # follows a later tag, without changing the effect or its preview code.
  defp filing_turn(effect, id, %{session_key: key, turn_ref: ref} = turn)
       when is_binary(key) and is_binary(ref) do
    Map.put(effect, "filing_turn", %{"session" => key, "ref" => ref, "room" => room(id, turn)})
  end

  defp filing_turn(effect, _, _), do: effect

  defp room(id, turn),
    do: Annotations.effect_room(Kumbukumbu.domain_now(id, turn && Map.get(turn, :session_key)))

  defp preview(report, effect, attrs) do
    p = preview(report)

    %{p | confirm: code({p.text, effect, Map.delete(attrs, "confirm")})}
    |> Map.put(:effect, Annotations.effect_preview(effect))
  end

  defp code(data),
    do:
      :crypto.hash(:sha256, :erlang.term_to_binary(data))
      |> Base.encode16(case: :lower)
      |> binary_part(0, 10)

  # The witness reads the whole filing through the witnessed route. In a
  # turn, check the effect's room before fetching even its acted count.
  defp effect(f, nil),
    do: Annotations.effect_readback(f, Kumbukumbu.report_acts(f.resident_id, f.number))

  defp effect(f, turn) do
    room = ReportMatches.room(turn)

    if room != :outside and Annotations.effect_visible?(Annotations.effect_of(f), room),
      do: effect(f, nil)
  end

  # ---- the report (gaia#67, #68) ----

  # The report carries her account and an other's text whenever they pass
  # the preview's check; no domain caps it (gaia#68, Andrew's answer to
  # 3.25/q6).
  defp report(kind, reason, account, record_kind, private) do
    with :ok <- clean(account, private, "the account"),
         :ok <- clean(reason.other, private, "the other text") do
      {:ok,
       %{
         "memory_kind" => kind,
         "reason" => reason.reason,
         "other" => reason.other,
         "record_kind" => record_kind,
         "day" => Clock.now() |> DateTime.to_date() |> Date.to_iso8601(),
         "body" => account
       }}
    end
  end

  defp clean(text, private, what) do
    case MemoryReportCheck.check(text, private) do
      :ok ->
        :ok

      {:boundary, boundary} ->
        {:error,
         Error.new(:seshat_memory_private_words, :seshat_memory_reports_private_words,
           named:
             "#{what} holds #{boundary}, which never leaves the two of you; nothing was filed"
         )}
    end
  end

  @doc "The report as the filer is shown it before it goes (gaia#67): the report, its text and its code."
  @spec preview(map()) :: map()
  def preview(report) do
    text = Gaia.memory_report_text(report)
    code = :crypto.hash(:sha256, text) |> Base.encode16(case: :lower) |> binary_part(0, 10)
    %{report: report, text: text, confirm: code}
  end

  @doc """
  Sends every filing's platform report that is not yet sent (seshat#134):
  a filing whose landing outran its report, the platform stopping
  between the two or the report's dispatch failing. Read across every
  resident under the platform scope, filings older than `grace_seconds`
  alone (a filing under way sends its own); each is sent with its
  reporter, keyed by the filing, so a report already sent, by a retry
  or a sweep beside this one, is never sent twice. Returns the keys sent.
  """
  @spec recover(non_neg_integer()) :: [String.t()]
  def recover(grace_seconds \\ 60) do
    before = DateTime.add(Clock.now(), -grace_seconds, :second)

    filings =
      Scope.platform(fn ->
        # oneiroi:allow tenant_predicate: the platform recovery sweep over every resident's filings
        Repo.all(from(f in MemoryFiling, where: f.filed_at <= ^before))
      end)

    sent = Gaia.memory_report_keys(Enum.map(filings, &report_key(&1.resident_id, &1)))

    for f <- filings, key = report_key(f.resident_id, f), not MapSet.member?(sent, key) do
      :ok = send_report(f.resident_id, f, reporter(f))
      key
    end
  end

  @event_reasons ~w(occurrence_miscomputed observation_misplaced)

  @doc """
  Ends, `lapsed`, each of her event effects that what she has since
  recorded overtakes (seshat/memory_reports#6): an occurrence that now
  derives from something other than what the filing named, or a
  placement she has confirmed, reattached or detached. The platform
  records it, with why; the filing stays open for handling.
  """
  @spec overtaken(String.t()) :: :ok
  def overtaken(resident_id) do
    for f <- list(resident_id),
        f.kind == "handling",
        f.reason in @event_reasons,
        e = Annotations.effect_of(f),
        e["state"] in ~w(active withdrawn),
        why = overtaken_why(resident_id, e) do
      end_effect(f, "lapse", %{"state" => "lapsed", "why" => why})
    end

    :ok
  end

  defp overtaken_why(id, %{"reason" => "occurrence_miscomputed"} = e) do
    now = Library.events_derivation(id, e["event"], e["target"])
    filed = e["derivation"] || %{}

    cond do
      is_nil(now) ->
        nil

      now["source"] != filed["source"] or now["start"] != filed["start"] ->
        "the occurrence now derives from #{now["source"]}, not what was filed"

      now["corrected"] == true and filed["corrected"] != true ->
        "the version it derives from, #{now["source"]}, was corrected"

      true ->
        nil
    end
  end

  defp overtaken_why(id, %{"reason" => "observation_misplaced"} = e) do
    if Library.events_settled?(id, e["event"], e["target"]),
      do: "she confirmed, reattached or detached the placement"
  end

  @doc """
  Ends, `resolved`, each occurrence-miscomputed effect whose platform
  report the platform's handling has marked resolved
  (seshat/memory_reports#6): the derivation it named is corrected and the
  occurrence derives afresh. Across every resident, under the platform
  scope, from the memory door's sweep.
  """
  @spec resolve_handled() :: [integer()]
  def resolve_handled do
    filings =
      Scope.platform(fn ->
        Repo.all(
          # oneiroi:allow tenant_predicate: the platform's sweep over every resident's event filings
          from(f in MemoryFiling,
            where: f.kind == "handling" and f.reason == "occurrence_miscomputed"
          )
        )
      end)

    for f <- filings,
        Annotations.effect_of(f)["state"] in ~w(active withdrawn),
        %{status: "resolved"} <- [Gaia.memory_report(report_key(f.resident_id, f))] do
      end_effect(f, "resolve", %{
        "state" => "resolved",
        "why" => "the platform corrected the derivation it named"
      })

      f.number
    end
  end

  defp end_effect(f, move, next) do
    actor = Actor.platform()
    key = "#{move}:#{f.number}"

    with :ok <- Annotations.effect_check(Annotations.effect_of(f), actor, move, key, nil) do
      dispatch_move(f, actor, move, key, next)
    end
  end

  # Who a recovered report is sent by: as the filing sent it, the
  # witness for one he filed or proposed (gaia#67), else her.
  defp reporter(%MemoryFiling{filed_by: "witness"} = f), do: witness_of(f.resident_id)
  defp reporter(%MemoryFiling{proposal: n} = f) when is_integer(n), do: witness_of(f.resident_id)
  defp reporter(%MemoryFiling{} = f), do: Actor.new(:resident, f.resident_id)

  defp witness_of(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: id}} when is_binary(id) -> Actor.new(:witness, id)
      _gone -> Actor.platform()
    end
  end

  defp send_report(_resident_id, nil, _actor), do: :ok

  defp send_report(resident_id, %MemoryFiling{} = f, actor) do
    attrs = %{
      key: report_key(resident_id, f),
      memory_kind: f.report["memory_kind"],
      reason: f.report["reason"],
      other: f.report["other"],
      record_kind: f.report["record_kind"],
      day: f.report["day"],
      body: f.report["body"]
    }

    _ = Gaia.file_memory_report(attrs, actor)
    :ok
  end

  defp report_key(resident_id, f), do: "#{resident_id}:#{f.number}"

  # ---- landing ----

  defp apply_correction(_resident_id, %{resumed: true} = s, _old, _new, _reason, _actor),
    do: {:ok, s.version}

  defp apply_correction(resident_id, %{how: "in_place"} = s, old, new, reason, actor) do
    content = corrected(s.text, old, new, reason)
    ledger = Provenance.ledger_of(resident_id, s.path, s.text)

    opts = [
      note: "A correction through the memory door (#{reason.reason})",
      provenance: if(ledger, do: %{ledger: ledger}, else: %{})
    ]

    case Library.leases_write(resident_id, s.path, content, actor, opts) do
      {:ok, %{written: false}} ->
        {:error,
         Error.new(:seshat_memory_lease, :seshat_memory_reports_lease,
           named: "#{s.path} is held by your witness's editor"
         )}

      {:ok, _written} ->
        {:ok, Library.documents_hash(content)}

      other ->
        other
    end
  end

  defp apply_correction(resident_id, %{how: "revision"} = s, old, new, reason, _actor) do
    "bookmark/" <> n = s.subject

    attrs = %{
      target_kind: "bookmark",
      target_id: String.to_integer(n),
      kind: "fact",
      text: "“#{old}” should read “#{new}”",
      note: "A correction through the memory door (#{reason.reason})"
    }

    # Her act, whoever proposed it: a proposal of his lands only on her
    # acceptance (kumbukumbu#147).
    case Kumbukumbu.revise(resident_id, attrs, Actor.new(:resident, resident_id)) do
      {:ok, _} -> {:ok, nil}
      other -> other
    end
  end

  defp apply_correction(_resident_id, _annotation, _old, _new, _reason, _actor), do: {:ok, nil}

  # The corrected words: the span replaced, and a Corrections line
  # naming each correction the document has had (seshat#136).
  defp corrected(text, old, new, reason),
    do: text |> String.replace(old, new, global: false) |> corrections_line(reason)

  defp corrections_line(text, reason) do
    day = Clock.now() |> DateTime.to_date() |> Date.to_iso8601()
    entry = "#{day}, #{String.replace(reason.reason, "_", " ")}"
    trimmed = String.trim_trailing(text)

    case Regex.run(~r/\nCorrections: [^\n]*\z/, trimmed) do
      [_line] -> trimmed <> "; " <> entry <> "\n"
      nil -> trimmed <> "\n\nCorrections: " <> entry <> "\n"
    end
  end

  # An annotation shows in a rendered day's file (seshat#22, #52).
  defp after_annotation(resident_id, %{record_kind: "journal_row", day: day}, actor),
    do: Journal.journals_rerender(resident_id, day, actor)

  defp after_annotation(resident_id, %{record_kind: "scene", day: day}, actor),
    do: Journal.scenes_rerender(resident_id, day, actor)

  defp after_annotation(_resident_id, _s, _actor), do: :ok

  # ---- helpers ----

  defp other_party(%Actor{kind: :witness}), do: "resident"
  defp other_party(_her), do: "witness"

  defp proposer_actor(%{proposed_by: "witness"} = p) do
    case AgathosDaimon.fetch(p.resident_id) do
      {:ok, %{account_id: id}} -> Actor.new(:witness, id)
      _gone -> Actor.platform()
    end
  end

  defp proposer_actor(_p), do: Actor.platform()

  defp open_proposal(resident_id, number) do
    case Enum.find(proposals(resident_id), &(&1.number == number and &1.state == "open")) do
      nil ->
        {:error,
         Error.new(:seshat_memory_no_proposal, :seshat_memory_reports_no_proposal,
           named: "no open correction proposal #{inspect(number)}"
         )}

      p ->
        {:ok, p}
    end
  end

  defp filing(resident_id, number) when is_integer(number) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(f in MemoryFiling, where: f.resident_id == ^resident_id and f.number == ^number)
      )
    end)
  end

  defp filing(_resident_id, _number), do: nil

  defp filing_by_key(resident_id, key) do
    Scope.resident(resident_id, fn ->
      Repo.one(from(f in MemoryFiling, where: f.resident_id == ^resident_id and f.key == ^key))
    end)
  end

  defp key(resident_id, parts),
    do:
      :crypto.hash(:sha256, Enum.join([resident_id | Enum.map(parts, &to_string/1)], <<0>>))
      |> Base.encode16(case: :lower)

  defp note_or(note) when is_binary(note) do
    if String.trim(note) == "", do: "declined", else: note
  end

  defp note_or(_none), do: "declined"

  defp args(named),
    do: {:error, Error.new(:seshat_memory_args, :seshat_memory_reports_args, named: named)}
end
