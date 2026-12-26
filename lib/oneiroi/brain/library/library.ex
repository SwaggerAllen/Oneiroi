defmodule Oneiroi.Brain.Library.Library do
  @moduledoc """
  Her library read: a search, a document, a book, what cites a
  document, and the kinds and classifications of her documents
  (seshat).
  """

  alias Oneiroi.Brain.Bookmarks
  alias Oneiroi.Brain.Library.DayPage
  alias Oneiroi.Brain.Library.Letters
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.Spec

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit

  @turn_ref ~r/(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{16}(?![A-Za-z0-9_-])/

  @journal_row ~r/journal (\d{4}-\d{2}-\d{2})\/(\d+)/

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "kind_list",
        "Your document kinds (seshat#51): every kind your library has, the system's and your own, each with its folder, whether a document of it waits on your witness at status: review, and who defined it; then the gate proposals, open and answered.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "kind_define",
        "Define a kind of your own, or rewrite one (seshat#51): a name (lowercase, 2 to 40 letters, digits or -) that is also its folder, a label, whether it cites, carries status, may be removed, and whether a piece of it waits on your witness at status: review (approvable, with the ask he reads). The definition is written into its folder as kind.json and travels with your repository. A kind of yours is yours to write, its documents come in by a file, and its approval never leaves the house.",
        %{
          kind: %{type: "string"},
          label: %{type: "string"},
          cites: %{type: "boolean"},
          has_status: %{type: "boolean"},
          removable: %{type: "boolean"},
          approvable: %{type: "boolean"},
          ask: %{type: "string"},
          note: %{type: "string"}
        },
        [:kind, :note],
        kind: :write,
        coerce: %{
          "approvable" => :bool_text,
          "cites" => :bool_text,
          "has_status" => :bool_text,
          "removable" => :bool_text
        }
      ),
      spec(
        "kind_gate",
        "Move a system kind's gate, whether a document of it waits on your witness at status: review (seshat#51). On happens at once, by either of you; off is a proposal your witness agrees or declines, with a note.",
        %{
          kind: %{type: "string"},
          approvable: %{type: "boolean"},
          note: %{type: "string"}
        },
        [:kind, :approvable, :note],
        kind: :write,
        coerce: %{"approvable" => :bool_text}
      ),
      spec(
        "kind_gate_answer",
        "Answer your witness's gate proposal by its number: agree or decline, with your note. Agreed, the gate moves at once.",
        %{
          number: %{type: "integer", minimum: 1},
          agree: %{type: "boolean"},
          note: %{type: "string"}
        },
        [:number, :agree, :note],
        kind: :write,
        coerce: %{"agree" => :bool_text}
      ),
      spec(
        "library_search",
        "Search your library: the nearest passages to a query across everything written, each with the path of its document. A hit is a passage, not the document: library_read with that path reads the whole of it. The search is exact, the nearest there are; past its time limit it answers from the approximate chunk index instead and says so, and approximate: true asks for that faster read outright (seshat#198).",
        %{q: %{type: "string"}, approximate: %{type: "boolean"}},
        [:q],
        kind: :read,
        coerce: %{"approximate" => :bool_text}
      ),
      spec(
        "library_read",
        "Read a document of any kind in your library (#{Enum.map_join(Seshat.kinds_all(), ", ", & &1.kind)}) whole, from the file: path exactly as a search hit, a footnote or a citation names it. A citation opens the document as it is now, where it is now, saying when it moved or changed since its pin; pinned: true with a pinned citation reads the version at the pin instead, the only way an old version is read. A long document comes in pages: each opens with a header line (path, from, next_from or end, total), and a page that stops short ends with the exact call that reads the next; a from past the end is refused with the total.",
        %{
          path: %{type: "string"},
          from: %{type: "integer", minimum: 0},
          pinned: %{
            type: "boolean",
            description:
              "With a pinned citation: read the version at the pin, not the current one."
          }
        },
        [:path],
        kind: :read
      ),
      spec("book_list", "List your books.", %{}, [], kind: :read),
      spec(
        "book_read",
        "Read a book in your library (books/<slug>/, imported by your witness), one chapter a call. Give the slug. book_list lists your books. With a slug and contents: true: the contents alone, each chapter's state, your place and the next chapter you have not read, marking nothing. With a slug and no unit: the next chapter you have not read, your place moved to it (advance: false keeps your place). With a unit: that chapter; your place moves only with advance: true, so rereading never moves it. A chapter's page opens with its words and ends with the book, the chapter and whether the page marked it; the contents come only with contents: true. A chapter is marked read when its last page reaches you: a long chapter comes in pages, from reads on. Out of order is fine: reading a chapter marks that chapter only. A chapter you have not read is out of every search until you read it here; library_read on its path shows it too, and is recorded as a peek, not a read. A chapter marked read whose words did not reach you: book_unread.",
        %{
          slug: %{type: "string"},
          unit: %{
            type: "string",
            description: "A chapter's unit, as the contents list it (001, 002…)."
          },
          advance: %{type: "boolean"},
          contents: %{type: "boolean"},
          from: %{type: "integer", minimum: 0}
        },
        [:slug],
        kind: :read
      ),
      spec(
        "book_unread",
        "Mark a chapter you read unread again, when its words did not reach you or you want it back unread: the history keeps the read and records this beside it, your place does not move, and the chapter is out of every search again until book_read reads it.",
        %{
          slug: %{type: "string"},
          unit: %{
            type: "string",
            description: "The chapter's unit, as the contents list it (001, 002…)."
          }
        },
        [:slug, :unit],
        kind: :write
      ),
      spec(
        "library_cited_by",
        "Everything of yours that cites a target, in any spelling of it (lily:bookmark/42, lily:writing/the-bake-off, pinned or anchored or not): each citing document, record and house file you may read, with the string it wrote, its pin and anchor, and for a citation attached afterwards when and by whom. A session's own citers come first, and its cited turns apart. library_read reads any document named in the answer.",
        %{target: %{type: "string"}},
        [:target],
        kind: :read
      ),
      spec(
        "citation_attach",
        "Attach a citation to a record of yours that nobody edits (#{Enum.join(Seshat.attachable_records(), ", ")}), from that record to a target, with a note saying why: for citing ahead, once a target the record meant exists. The record's words are untouched; the citation must resolve now, and cited-by counts it, attached when and by you.",
        %{
          kind: %{type: "string", enum: Seshat.attachable_records()},
          id: %{
            type: "string",
            description:
              "The record's id: a bookmark's or a letter's number, a journal row's <day>/<number>, a scene's <day>/<number>, a transcript's <session>/<turn>."
          },
          citation: %{type: "string"},
          note: %{type: "string"}
        },
        [:kind, :id, :citation, :note],
        kind: :write
      ),
      spec(
        "citation_migration_answer",
        "Answer the citation migration's ask (seshat#150), once: consent yes or no, with a note. Yes rewrites the citations its letter listed to their full form, in one commit with a map of every string it changed; no keeps your spellings, which are read forever, and your new writes are still stored in the full form.",
        %{consent: %{type: "string", enum: ["yes", "no"]}, note: %{type: "string"}},
        [:consent],
        kind: :write
      ),
      spec(
        "writing_get",
        "Read a writing piece by its slug (writing/<slug>.md): the content and every reference it makes, resolved now. Other kinds of document are read with library_read.",
        %{slug: %{type: "string"}},
        [:slug],
        kind: :read
      ),
      spec(
        "writing_discuss",
        "Link this conversation to a writing piece as its discussion.",
        %{slug: %{type: "string"}},
        [:slug],
        kind: :write
      ),
      spec(
        "classification_list",
        "The classifications your witness has proposed and you have not answered: for your documents (seshat#103), each path, and for your records (kumbukumbu#135: a journal row, a letter, a letter to your next self), each kind and id; the domain he proposes (or the common room) and whose life, his note, and when. A proposal classifies nothing until you accept it.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "classification_answer",
        "Answer your witness's proposed classification of a document of yours (path; seshat#103) or of a record of yours (kind journal, letter or self_letter, and id, as classification_list names it; kumbukumbu#135): accept: true makes it your classification, your act, exactly as document_classify or record_classify would; false declines it and it stays as it is. note says why, in your words; every answer is kept.",
        %{
          path: %{type: "string"},
          kind: %{type: "string", enum: ["journal", "letter", "self_letter"]},
          id: %{type: "string"},
          accept: %{type: "boolean"},
          note: %{type: "string"}
        },
        [:accept],
        kind: :write,
        constraints: [
          %{exactly_one: ~w(path kind)},
          %{when: {"kind", :any}, all: ~w(id)}
        ]
      )
    ]
  end

  # How the search was read (seshat#198): exact says nothing; approximate
  # says so, and why.
  defp read_as(:exact, _asked, lines), do: lines

  defp read_as(:approximate, true, lines),
    do:
      Toolkit.delivery_join(
        [
          "Approximate, as asked: the nearest the chunk index found, which may miss a nearer one. Leave approximate out for the exact search.\n",
          lines
        ],
        ""
      )

  defp read_as(:approximate, false, lines),
    do:
      Toolkit.delivery_join(
        [
          "Approximate: the exact search ran past its time limit, so these are the nearest the chunk index found, which may miss a nearer one.\n",
          lines
        ],
        ""
      )

  # One message a check (seshat#198): why the search answered nothing,
  # the check named.
  @search_refusals %{
    seshat_search_timed_out:
      "the search ran past its time limit, exactly and through the chunk index (seshat_search_timed_out). Search again with fewer or more particular words.",
    seshat_search_index_unbuilt:
      "the exact search ran past its time limit, or the approximate one was asked for, and the chunk index it falls back on is not built yet (seshat_search_index_unbuilt). Search again without approximate, or later.",
    seshat_search_index_invalid:
      "the exact search ran past its time limit, or the approximate one was asked for, and the chunk index it falls back on is invalid, left by a build that did not finish, until it is built again (seshat_search_index_invalid). Search again without approximate, or later.",
    seshat_search_index_unsupported:
      "the exact search ran past its time limit, or the approximate one was asked for, and this database's pgvector cannot scan the chunk index for you alone (seshat_search_index_unsupported). Search again without approximate."
  }

  @doc "Runs one of its tools for the turn's resident."
  def call("kind_list", _args, turn) do
    %{kinds: kinds, proposals: proposals} = Seshat.user_kinds(turn.resident_id)

    lines =
      Enum.map(kinds, fn k ->
        gate = if k.approvable, do: "waits on your witness at review", else: "no gate"
        whose = if k.own, do: ", yours (#{k.created_by})", else: ""
        "#{k.kind} (#{k.folder || "root"}/): #{k.label}; #{gate}#{whose}"
      end)

    gates =
      Enum.map(proposals, fn p ->
        state =
          case p.agree do
            nil -> "open"
            true -> "agreed by #{p.answered_by}"
            false -> "declined by #{p.answered_by}: #{p.answer_note}"
          end

        "##{p.number} #{p.kind} gate #{if p.approvable, do: "on", else: "off"}, by #{p.proposed_by} (#{state}): #{p.note}"
      end)

    Enum.join(lines ++ if(gates == [], do: [], else: ["", "Gate proposals:" | gates]), "\n")
  end

  def call("kind_define", args, turn) do
    attrs =
      args
      |> Map.take(~w(kind label cites has_status removable approvable))
      |> Map.put("approval", %{"ask" => args["ask"]})

    with {:ok, kind} <- Seshat.define_kind(turn.resident_id, attrs, args["note"], turn.resident),
         do: "Defined: #{kind}, written as #{kind}/kind.json. Its documents go under #{kind}/."
  end

  def call("kind_gate", args, turn) do
    approvable = args["approvable"] in [true, "true"]

    case Seshat.kind_gate(
           turn.resident_id,
           to_string(args["kind"] || ""),
           approvable,
           args["note"],
           turn.resident
         ) do
      {:ok, :moved} ->
        "The gate is on: a #{args["kind"]} at status: review waits on your witness."

      {:ok, :already} ->
        "The gate is already where you asked."

      {:ok, :proposed} ->
        "Proposed; your witness agrees or declines it, and nothing changes until then."

      other ->
        other
    end
  end

  def call("kind_gate_answer", args, turn) do
    agree = args["agree"] in [true, "true"]

    with :ok <-
           Seshat.answer_kind_gate(
             turn.resident_id,
             integer(args["number"]),
             agree,
             args["note"],
             turn.resident
           ),
         do:
           if(agree,
             do: "Agreed: the gate moved.",
             else: "Declined, with your note; nothing moved."
           )
  end

  def call("library_search", args, turn) do
    {actor, purpose} = embedding(turn)

    query = to_string(args["q"] || "")
    asked? = args["approximate"] in [true, "true"]

    nouns =
      if String.trim(query) == "",
        do: "",
        else: Bookmarks.noun_search(turn, query, "No matching nouns.")

    case Seshat.search(turn.resident_id, query, actor, purpose, turn, approximate: asked?) do
      {:ok, [], _read} ->
        if is_binary(nouns),
          do: Toolkit.reach_capture_answer("Nothing in the library is near that.", []),
          else: nouns

      # The path in the brackets alone, exactly as library_read takes it;
      # it read `[<path>#<n>]` until a resident copied a hit's path to
      # the one whole-document read there was and was told no such
      # document.
      {:ok, hits, read} ->
        lines = hit_lines(turn, Enum.reject(hits, &String.starts_with?(&1.path, "portraits/")))
        lines = read_as(read, asked?, lines)
        if is_binary(nouns), do: lines, else: Toolkit.delivery_join([lines, nouns], "\n")

      {:error, %{kind: kind}} when is_map_key(@search_refusals, kind) ->
        "Not searched: " <> Map.fetch!(@search_refusals, kind)

      other ->
        other
    end
  end

  # The one read of a document's text, the witness's included
  # (`Seshat.read/2` is `document/2`'s read by the name a hit or a
  # citation gives), paged under BRAIN_LIBRARY_READ_CHARS (brain#43).
  def call("library_read", %{"path" => "noun/" <> _ = ref}, turn),
    do: Bookmarks.noun_call("noun_read", %{"noun" => ref}, turn)

  def call("library_read", args, turn) do
    asked = to_string(args["path"] || "")

    case Bookmarks.noun_reference(asked, turn) do
      nil -> ordinary_read(asked, args, turn)
      ref -> Bookmarks.noun_call("noun_read", %{"noun" => ref}, turn)
    end
  end

  def call("book_list", _args, turn), do: shelf_of_books(turn)

  def call("book_read", args, turn) do
    slug = blank(args["slug"])
    unit = blank(args["unit"])

    with {:ok, from} <- offset(args["from"]) do
      cond do
        args["contents"] == true and not is_nil(unit) ->
          not_done() <>
            "contents: true reads the contents alone; leave unit out, or leave contents out to read the chapter."

        args["contents"] == true ->
          book_contents(turn, slug)

        from > 0 and is_nil(unit) ->
          not_done() <> "from reads on in a chapter: name its unit too."

        true ->
          read_book(turn, slug, unit, args["advance"], from)
      end
    end
  end

  def call("book_unread", args, turn) do
    slug = blank(args["slug"])
    unit = blank(args["unit"])

    cond do
      is_nil(slug) ->
        not_done() <> "name the book's slug."

      is_nil(unit) ->
        not_done() <> "name the chapter's unit, as the contents list it."

      true ->
        with {:ok, r} <- Seshat.book_unread(turn.resident_id, slug, unit, turn.resident) do
          "Marked unread: chapter #{unit} is unread again and out of search until you read it; your place stays at #{r.book.current || "the start"}.\n\n" <>
            contents_lines(r.chapters)
        end
    end
  end

  # Every occurrence of the target's identity (brain#180, seshat#143):
  # the string each citer wrote, its pin and anchor, who attached one
  # and when; a session's cited turns apart from its own citers.
  def call("library_cited_by", args, turn) do
    case Seshat.cited_by(turn.resident_id, to_string(args["target"] || ""), marks(turn)) do
      [] ->
        Toolkit.reach_capture_answer("Nothing cites that.", [])

      refs ->
        {turns, rest} = Enum.split_with(refs, &is_binary(&1[:turn]))
        # A task's steps and questions apart from its own citers (seshat#168).
        {parts, citers} = Enum.split_with(rest, &is_binary(&1[:part]))
        # A thread's replies apart from its own citers (seshat#171).
        {replies, parts} = Enum.split_with(parts, &String.starts_with?(&1.part, "reply "))

        (citer_fragments(citers, turn) ++
           apart("Its turns, cited:", turns, turn) ++
           apart("Its steps and questions, cited:", parts, turn) ++
           apart("Its replies, cited:", replies, turn))
        |> Toolkit.reach_capture_fragments()
    end
  end

  def call("citation_attach", args, turn) do
    case Seshat.attach_citation(
           turn.resident_id,
           to_string(args["kind"] || ""),
           to_string(args["id"] || ""),
           to_string(args["citation"] || ""),
           turn.resident,
           args["note"]
         ) do
      {:ok, row} ->
        "Attached #{row.target} to #{row.record_kind}/#{row.record_id}, with your note; its words are untouched, and library_cited_by counts it."

      other ->
        other
    end
  end

  def call("citation_migration_answer", args, turn) do
    case Seshat.citation_migration_answer(
           turn.resident_id,
           to_string(args["consent"] || ""),
           args["note"],
           turn.resident
         ) do
      {:ok, %{state: "accepted"}} -> migration_answered("yes")
      {:ok, %{state: "declined"}} -> migration_answered("no")
      error -> text(error)
    end
  end

  # A slug that is the path of another kind is that kind's document, and
  # writing_get says which tool reads it rather than looking for
  # `writing/<that path>.md`, which is how a letter came to be "no
  # registered document".
  def call("writing_get", args, turn) do
    slug = to_string(args["slug"] || "")

    case Seshat.kind_of(slug) do
      %{kind: kind} when kind != "writing" ->
        not_done() <>
          "#{slug} is #{kind}, not a writing piece; library_read with that path reads it whole."

      _writing ->
        case writing_review(turn, slug) do
          {:ok, review} ->
            body = Toolkit.delivery_unit(review.content, "writing/#{slug}", :read)

            answer =
              Toolkit.delivery_join([
                body,
                String.replace_prefix(review.rendered, review.content, "")
              ])

            Toolkit.reach_capture_answer(answer, [Toolkit.reach_capture_record("writing", slug)])

          {:error, %Seshat.Error{kind: kind}} = refused
          when kind in [:seshat_no_such_document, :seshat_path_invalid] ->
            text(refused) <>
              " writing_get reads writing/<slug>.md; library_read reads a document of any kind by the path a search hit names."

          other ->
            other
        end
    end
  end

  def call("writing_discuss", args, turn),
    do:
      Seshat.discuss(
        turn.resident_id,
        "writing/#{args["slug"]}.md",
        turn.session_key,
        turn.resident
      )

  # His proposals waiting on her (seshat#103).
  def call("classification_list", _args, turn) do
    lines =
      Enum.map(Seshat.classification_proposals(turn.resident_id), &proposal_line/1) ++
        Enum.map(Kumbukumbu.record_proposals(turn.resident_id), &record_proposal_line/1)

    case lines do
      [] -> "No classification proposal is waiting on you."
      lines -> Enum.join(lines, "\n")
    end
  end

  # A record's proposal (kumbukumbu#135): by its kind and id.
  def call("classification_answer", %{"kind" => kind} = args, turn)
      when is_binary(kind) and kind != "" do
    accept = args["accept"] == true
    id = args["id"] |> to_string() |> String.trim()

    case Kumbukumbu.answer_record_classification(
           turn.resident_id,
           kind,
           id,
           accept,
           args["note"],
           turn.resident
         ) do
      {:ok, %{accepted: true, domain: domain}} ->
        "Accepted. " <> record_classified_words(kind, id, domain)

      {:ok, _declined} ->
        "Declined: #{record_words(kind, id)} stays as it was."

      other ->
        other
    end
  end

  def call("classification_answer", %{"path" => path} = args, turn)
      when is_binary(path) and path != "" do
    accept = args["accept"] == true

    case Seshat.answer_classification(
           turn.resident_id,
           to_string(args["path"] || ""),
           accept,
           args["note"],
           turn.resident
         ) do
      {:ok, %{path: path, accepted: true, domain: domain}} ->
        "Accepted. " <> classified_words(path, domain)

      {:ok, %{path: path}} ->
        "Declined: #{path} stays as it was."

      other ->
        other
    end
  end

  def call("classification_answer", _args, _turn),
    do:
      not_done() <>
        "name what you answer: path for a document, or kind and id for a record, as classification_list names it."

  # Her answer to the citation migration, as the call and a trial say it.
  defp writing_review(turn, slug) do
    if Toolkit.read_access_allowed?(turn, "writing/#{slug}", true),
      do: Seshat.review(turn.resident_id, "writing/#{slug}.md", marks(turn)),
      else: not_done() <> "no writing by that name."
  end

  defp migration_answered("yes"),
    do: "Your yes is recorded; the migration rewrites the citations it listed when it next runs."

  defp migration_answered(_no), do: "Your no is recorded; your spellings stay as you wrote them."

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("citation_migration_answer", args, turn),
    do: {migration_answered(to_string(args["consent"])), turn}

  def answered("classification_answer", %{"kind" => kind} = args, turn)
      when is_binary(kind) and kind != "" do
    id = args["id"] |> to_string() |> String.trim()

    waiting =
      Enum.find(
        Kumbukumbu.record_proposals(turn.resident_id),
        &(&1.kind == kind and &1.record_id == id)
      )

    words =
      if args["accept"] == true,
        do: "Accepted. " <> record_classified_words(kind, id, waiting && waiting.domain),
        else: "Declined: #{record_words(kind, id)} stays as it was."

    {words, turn}
  end

  def answered("classification_answer", args, turn) do
    path = library_path(args["path"])
    waiting = Enum.find(Seshat.classification_proposals(turn.resident_id), &(&1.path == path))

    words =
      if args["accept"] == true,
        do: "Accepted. " <> classified_words(path, waiting && waiting.proposed_domain),
        else: "Declined: #{path} stays as it was."

    {words, turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  # A file read brings in the labels of the turn that wrote it, and
  # answers its words. A portrait is read claim by claim
  # (kumbukumbu/audience#11): each fragment labelled by what it cites, and
  # only in a composition made for a named audience on purpose
  # (kumbukumbu/audience#10), the claims it may not hear withheld and
  # cited in place. An ordinary turn reads every claim, whatever its
  # answer's audience.
  defp read_file(turn, "portraits/" <> _ = path, content) do
    birth = Kumbukumbu.ledger_labels(Seshat.written_ledger(turn.resident_id, path, content)) || []

    content
    |> String.split(~r/\n[ \t]*\n/)
    |> Enum.with_index(1)
    |> Enum.map_join("\n\n", fn {fragment, i} ->
      labels = fragment_labels(turn.resident_id, fragment, birth)
      ref = "#{path}##{i}"

      case portrait_withheld(turn, labels) do
        [] ->
          Kumbukumbu.note_read_labelled(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "file/" <> ref,
            ref,
            labels,
            fragment
          )

          fragment

        domains ->
          "(withheld: #{ref}, in conflict with this audience: #{Enum.join(domains, ", ")})"
      end
    end)
  end

  defp read_file(turn, path, content) do
    labels = Kumbukumbu.ledger_labels(Seshat.written_ledger(turn.resident_id, path, content))

    Kumbukumbu.note_read_labelled(
      turn.resident_id,
      Map.get(turn, :turn_ref),
      "file/" <> path,
      path,
      labels,
      content
    )

    content
  end

  # A heading is the common room's; a claim, the labels of every turn
  # and journal row it cites, and the file's own birth labels when any
  # citation in it does not resolve, or it cites none: never less.
  defp fragment_labels(resident_id, fragment, birth) do
    if String.starts_with?(String.trim_leading(fragment), "#"),
      do: [%{"kind" => "common_room"}],
      else: claim_labels(resident_id, fragment, birth)
  end

  defp claim_labels(resident_id, fragment, birth) do
    turns =
      for [ref] <- Regex.scan(@turn_ref, fragment),
          do: Kumbukumbu.turn_label_set(resident_id, ref)

    rows =
      for [_, day, n] <- Regex.scan(@journal_row, fragment),
          do: row_labels(resident_id, {day, String.to_integer(n)})

    resolved = turns ++ rows
    Enum.uniq(List.flatten(resolved) ++ fallback(resolved, birth))
  end

  # Nothing cited resolves, or a citation does not: the file's birth.
  defp fallback(resolved, birth) do
    cond do
      resolved != [] and Enum.all?(resolved, &(&1 != [])) -> []
      birth == [] -> [%{"kind" => "unclassified"}]
      true -> birth
    end
  end

  defp row_labels(resident_id, {day, n}) do
    case Seshat.journal_day(resident_id, day) do
      %{entries: entries} ->
        case Enum.find(entries, &(&1.number == n)) do
          %{} = e -> Map.get(e, :labels) || [%{"kind" => "unclassified"}]
          nil -> []
        end

      nil ->
        []
    end
  end

  defp portrait_withheld(%{composed_for: %{kind: kind} = audience} = turn, labels)
       when kind not in ["dyad", "conversation"],
       do:
         Kumbukumbu.ledger_withheld(turn.resident_id, Kumbukumbu.labels_ledger(labels), audience)

  defp portrait_withheld(_turn, _labels), do: []

  # A trial's query embeddings bill as the trial's calls do, under
  # regression to the run's actor, which the resident's ledger view
  # omits (eunomia#12); a turn's bill to the dyad as embeddings.
  defp embedding(%{mode: :trial, payer: payer} = turn),
    do: {payer, Map.get(turn, :purpose, :regression)}

  defp embedding(turn), do: {turn.resident, :embeddings}

  # Resolution is the read's and marks each reference it resolved
  # (seshat#14); a trial's read resolves the same and marks nothing.
  defp marks(%{mode: :trial}), do: [mark: false]

  defp marks(_turn), do: []

  defp record_proposal_line(p) do
    whose = if(String.starts_with?(p.person || "", "resident:"), do: "yours", else: "his")
    domain = if p.domain, do: "#{p.domain} (#{whose})", else: "the common room"
    note = if p.note, do: ": \"#{p.note}\"", else: ""

    "#{record_words(p.kind, p.record_id)} (kind #{p.kind}, id #{p.record_id}) → #{domain}, proposed #{local_day(p.proposed_at)}#{note}"
  end

  defp record_words("journal", id), do: "journal row #{id}"
  defp record_words("letter", id), do: "letter ##{id}"
  defp record_words("self_letter", id), do: "letter to your next self ##{id}"
  defp record_words(kind, id), do: "#{kind} #{id}"

  defp record_classified_words(kind, id, domain),
    do:
      "Classified #{record_words(kind, id)} as #{domain || "the common room"}: a delivery of its words, and every record that cites it, is decided by that domain from now on."

  defp proposal_line(d) do
    whose =
      if(String.starts_with?(d.proposed_person || "", "resident:"), do: "yours", else: "his")

    domain = if d.proposed_domain, do: "#{d.proposed_domain} (#{whose})", else: "the common room"
    note = if d.proposed_note, do: ": \"#{d.proposed_note}\"", else: ""
    "#{d.path} → #{domain}, proposed #{local_day(d.proposed_at)}#{note}"
  end

  # The witness's edit lease, shown to her where she reads (seshat#55).
  defp leased(%{state: "held"} = lease),
    do:
      "\n\n(Your witness holds an edit lease on #{lease.path}: he is editing it. A document_write of yours here waits on him" <>
        if(lease.takeable, do: ", and his lease is idle now, so it would take it.)", else: ".)")

  defp leased(_none_or_taken), do: ""

  # A housemate's published draft at the same path (seshat#85; Lily's
  # letter #1182): named, never shadowed silently by her own.
  defp housemates_line([], _own?), do: ""

  defp housemates_line(cites, true),
    do:
      "\n\nThis is your own file. A housemate has published a draft at the same path: " <>
        Enum.join(cites, ", ") <> "; household_read with that citation reads it."

  defp housemates_line(cites, false),
    do:
      " A housemate has published a draft at that path: " <>
        Enum.join(cites, ", ") <> "; household_read with that citation reads it."

  # Where a file of hers is shared in the house, and where its feedback
  # is (seshat#84): the shared edition's talk, followed back to her draft.
  defp shared_line([]), do: ""

  defp shared_line(shared),
    do:
      "\n\nShared in your household: " <>
        Enum.map_join(shared, "; ", fn s ->
          talk =
            case s.discussed do
              [] -> "no document post on it yet"
              ts -> Enum.map_join(ts, ", ", &"#{&1.path} (#{&1.replies} replies)")
            end

          "#{s.path}, copied at #{s.at}, discussed in #{talk}"
        end) <>
        ". household_read reads the feedback; household_edit with from: this path copies this draft over as its next."

  defp apart(_head, [], _turn), do: []

  defp apart(head, rows, turn),
    do: [{"\n\n#{head}\n", "", []} | citer_fragments(rows, turn)]

  defp citer_fragments(rows, turn) do
    rows
    |> Enum.map(&citer_line(&1, turn))
    |> Enum.intersperse([{"\n", "", []}])
    |> Enum.concat()
  end

  defp reach_citer(%{scope: scope}, _slug) when is_binary(scope), do: nil

  defp reach_citer(%{from_path: path}, slug),
    do:
      Toolkit.reach_capture_document(path) || Toolkit.reach_capture_citation(path, slug) ||
        Toolkit.reach_capture_local(path)

  defp citer_line(r, turn) do
    where = if r[:scope], do: "#{r.scope}: #{r.from_path}", else: r.from_path

    facts =
      [
        r[:turn] && "turn #{r.turn}",
        r[:part] && r.part,
        r[:pin] && "pinned at #{r.pin}",
        r[:anchor] && "anchor #{r.anchor}",
        attached(r[:record], turn),
        r[:resolved] == false && "does not resolve now"
      ]
      |> Enum.filter(&is_binary/1)

    suffix = if facts == [], do: "", else: " (" <> Enum.join(facts, "; ") <> ")"
    slug = Map.get(turn, :slug)

    [
      {"#{where} cites ", where, [reach_citer(r, slug)]},
      {r.target <> suffix, r.target,
       [Toolkit.reach_capture_citation(r.target, slug, resolves: r.resolved != false)]}
    ]
  end

  defp attached(%{attached_by: by, at: at}, turn) when is_binary(by),
    do: "attached #{Calendar.strftime(at, "%Y-%m-%d %H:%M")} UTC by #{attacher(by, turn)}"

  defp attached(_words, _turn), do: nil

  defp attacher("resident:" <> id, %{resident_id: id}), do: "you"
  defp attacher("witness:" <> _id, _turn), do: "your witness"
  defp attacher(other, _turn), do: other

  # Her own citation, followed (brain#180, seshat#146): the document as
  # it is now, where it is now, with the follow's notices; the pin is read
  # only when she asks for it with `pinned: true`, which `Seshat.read/2`
  # takes as the explicit read. A citation that does not resolve is said
  # in the follow's words. A path, or a citation the follow opens nowhere
  # (a record), reads as it always did.
  defp followed(_turn, name, true), do: {:ok, name, []}

  defp followed(turn, name, _current) do
    if String.starts_with?(name, "#{Map.get(turn, :slug) || own_slug(turn)}:") do
      case Seshat.follow(turn.resident, name, []) do
        {:ok, %{opens: %{path: path}, notices: notices}} when is_binary(path) ->
          {:ok, path, notices}

        {:ok, _no_path} ->
          {:ok, name, []}

        {:unresolved, u} ->
          not_done() <> "#{name} does not resolve: #{u.words}."
      end
    else
      {:ok, name, []}
    end
  end

  # The follow's notices after the read (seshat#146), each in its words.
  defp follow_line(_asked, []), do: ""

  defp follow_line(asked, notices) do
    "\n\n(Followed #{asked}: #{Enum.map_join(notices, "; ", &notice_words/1)}." <>
      pinned_since(notices, "library_read", asked) <> ")"
  end

  defp notice_words(%{words: words, to: to}) when is_binary(to), do: "#{words}, moved to #{to}"
  defp notice_words(%{words: words}), do: words

  # The explicit read at a pin (seshat#146): the bytes are the cited
  # version's, said so, never the document as it is now.
  defp pinned_line(nil), do: ""

  defp pinned_line(pin),
    do:
      "\n\n(This is the document as it stood at #{pin}, as cited. library_read with its path, or the citation without the pin, reads it as it is now.)"

  # A page of a document: a header naming the path, the kind, the bytes
  # and which characters these are, with the call that reads the next;
  # then the text exactly as on disk, so the pages join back to the file.
  # A page ends at a line's end when one falls in its second half.
  # ---- the reading library (seshat#98) ----

  # A peek: her library_read of a chapter she has not read is recorded,
  # and said; a trial records nothing.
  defp peeked(%{mode: :trial}, _row), do: ""

  defp peeked(turn, %{kind: "books", path: path}) do
    case Seshat.book_peek(turn.resident_id, path, turn.resident) do
      :exposed ->
        "\n\n(You have not read this chapter: this look is recorded in the book's history as a peek. It marks nothing read, moves nothing, and the chapter stays out of search; book_read marks it read.)"

      :ok ->
        ""
    end
  end

  defp peeked(_turn, _row), do: ""

  defp shelf_of_books(turn) do
    case Seshat.books(turn.resident_id) do
      [] ->
        "No books in your library yet; your witness imports one."

      books ->
        "Your books (book_read with a slug reads one):\n" <>
          Enum.map_join(books, "\n", &book_line/1)
    end
  end

  defp book_line(b) do
    by = if b.author, do: ", by #{b.author}", else: ""
    place = if b.current, do: ", your place at #{b.current}", else: ", not started"
    "#{b.slug}: #{b.title}#{by}; #{length(b.units)} chapters#{place}"
  end

  # The contents read (seshat#127): the contents, her place and the next
  # unread by name; nothing recorded.
  defp book_contents(turn, slug) do
    with {:ok, r} <- Seshat.book_contents(turn.resident_id, slug) do
      next =
        case r.next do
          nil ->
            "You have read every chapter."

          unit ->
            title = Enum.find_value(r.chapters, &(&1.unit == unit and &1.title))
            "Next unread: #{unit} #{title} (book_read with no unit reads it)."
        end

      "#{book_head(r.book)}\nYour place: #{r.book.current || "not started"}. #{next} Nothing marked by this read.\n\n" <>
        contents_lines(r.chapters)
    end
  end

  # The page is cut before the read is marked (seshat#127): Seshat builds
  # it with `page/2` first, and stamps only a last page it built.
  defp read_book(turn, slug, unit, advance, from) do
    advance = if is_boolean(advance), do: advance
    stamp = Map.get(turn, :mode) != :trial

    case Seshat.book_read(turn.resident_id, slug, unit, advance, turn.resident,
           stamp: stamp,
           page: &page(&1, from)
         ) do
      {:ok, %{done: true} = r} ->
        "#{book_head(r.book)}\nYou have read every chapter. Rereading one: book_read with its unit.\n\n" <>
          contents_lines(r.chapters)

      {:ok, r} ->
        chapter_page(r)

      {:past_end, words} ->
        words

      other ->
        other
    end
  end

  # One page of the chapter, by the read contract (brain#135): its words
  # and whether it reaches the end. The page fits the bound on one answer
  # (brain#139, brain#165) with its header, its closing lines and its cut
  # counted, so the words are cut short of `library_read_chars` when those
  # would take it past the bound.
  defp page(read, from) do
    total = String.length(read.content)

    if Toolkit.page_past_end?(from, total) do
      {:past_end, Toolkit.page_past_end(from, "chapter #{read.unit} (#{read.path})", total)}
    else
      own = Toolkit.page_size(Config.fetch!(:brain, :library_read_chars))
      room = Config.fetch!(:brain, :tool_result_chars) - frame_size(read, total)
      chunk = String.slice(read.content, from, max(min(own, room), 1))
      size = String.length(chunk)
      size = if from + size >= total, do: size, else: line_end(chunk, size)

      {:ok,
       %{
         text: String.slice(chunk, 0, size),
         from: from,
         size: size,
         total: total,
         last: from + size >= total
       }}
    end
  end

  # What a page takes besides its words, at its longest: every offset at
  # the total's width (the remainder in the cut line too), the longest
  # marked line, and a cut line.
  defp frame_size(read, total) do
    p = %{text: "", from: total, size: total, total: total}

    marked =
      [:none, :later, {:refused, %{kind: String.duplicate("x", 48)}}, :read]
      |> Enum.map(&marked_line(Map.put(read, :marked, &1)))
      |> Enum.max_by(&String.length/1)

    String.length(Toolkit.delivery_text(frame(read, p, marked, total))) +
      String.length(Integer.to_string(total))
  end

  defp chapter_page(%{page: p} = r) do
    frame(r, p, marked_line(r), Toolkit.page_next_from(p.from, p.size, p.total))
  end

  # The page (brain#165): the read contract's header line, the chapter's
  # words, then the book, the chapter's place and the marked line, then
  # the cut. No contents list: a later turn replays an answer as its head,
  # and the head must be the words.
  defp frame(r, p, marked, next) do
    page = contract(r, p, next)
    title = unit_title(r.book, r.unit)

    Toolkit.delivery_join([
      Toolkit.page_header(page),
      "\n",
      Toolkit.delivery_unit(p.text, document_target(%{kind: "books", path: r.path}), :read, %{
        from: p.from
      }),
      "\n\n#{book_head(r.book)} Chapter #{r.unit}, #{title} (#{r.path}), characters #{p.from} to #{p.from + p.size} of #{p.total}. #{marked}",
      Toolkit.page_cut(page)
    ])
  end

  defp contract(r, p, next) do
    # A read that advances carries it to the next page, so the last page
    # moves her place.
    advance = if r.advance, do: [{"advance", true}], else: []

    %{
      tool: "book_read",
      path: r.path,
      from: p.from,
      next: next,
      total: p.total,
      call: [{"slug", r.book.slug}, {"unit", r.unit}] ++ advance
    }
  end

  defp unit_title(book, unit),
    do: book.units |> Enum.zip(book.titles) |> Enum.find_value(fn {u, t} -> u == unit && t end)

  defp marked_line(%{marked: :none}), do: "Nothing marked by this page."

  defp marked_line(%{marked: :later, advance: true}),
    do: "Not marked yet: the chapter's last page marks it read and moves your place here."

  defp marked_line(%{marked: :later}),
    do: "Not marked yet: the chapter's last page marks it read."

  defp marked_line(%{marked: {:refused, e}} = r),
    do:
      "Not marked read: the record refused the mark (#{e.kind}), so your place stays at #{r.book.current || "the start"}; reading this page again marks it."

  defp marked_line(%{marked: :read, book: %{current: unit}, unit: unit}),
    do: "Marked read; your place is here."

  defp marked_line(%{marked: :read} = r),
    do: "Marked read; your place stays at #{r.book.current || "the start"}."

  defp book_head(b),
    do:
      "#{b.title}#{if b.author, do: ", by #{b.author}", else: ""} (books/#{b.slug}/; rights: #{b.rights})."

  defp contents_lines(chapters) do
    "Contents (read ✓, peeked ◐, unread ·; ▸ your place):\n" <>
      Enum.map_join(chapters, "\n", fn c ->
        mark = %{"read" => "✓", "exposed" => "◐", "unread" => "·"}[c.state]
        "#{if c.here, do: "▸", else: " "} #{mark} #{c.unit} #{c.title}"
      end)
  end

  # A page by the read contract (brain#135): the header, the document's
  # own line, its text, and a cut ending in the whole next call, by the
  # name it was read by (a citation stays one).
  # The capture's identities sit at each delivered line's own position,
  # so a page keeps only the hits it showed.
  defp hit_lines(turn, hits) do
    case for(hit <- hits, body = hit_body(turn, hit), do: {hit, hit_line(hit, body)}) do
      [] ->
        Toolkit.reach_capture_answer("Nothing in the library is near that.", [])

      lines ->
        lines
        |> Enum.map(&hit_fragment/1)
        |> Enum.intersperse({"\n", "", []})
        |> Toolkit.reach_capture_fragments()

        Toolkit.delivery_join(Enum.map(lines, &elem(&1, 1)), "\n")
    end
  end

  defp hit_fragment({hit, line}) do
    record = Toolkit.reach_capture_document(hit.path)

    reports =
      if hit[:filing], do: [Toolkit.uses_report(hit.filing, hit.path, "returned")], else: []

    {Toolkit.delivery_text(line), "[#{hit.path}]",
     [Toolkit.reach_capture_report(record, hit_target(hit), reports)]}
  end

  defp hit_target(%{row_target: target}) when is_binary(target), do: target
  defp hit_target(hit), do: document_target(hit)

  defp hit_line(hit, body) do
    prefix = "[#{hit.path}] passage from #{hit.title}#{imported(hit, " (", ")")}: "
    Toolkit.delivery_join([prefix, body])
  end

  defp hit_body(turn, %{kind: kind} = hit) when kind in ~w(journal scenes) do
    with {:ok, %{content: raw}} <- Seshat.document(turn.resident_id, hit.path),
         %Delivery{} = day <- DayPage.file(turn, hit, raw, :search) do
      day_hit(day, hit)
    else
      _ -> nil
    end
  end

  defp hit_body(turn, hit) do
    target = document_target(hit)

    if Toolkit.read_access_allowed?(turn, target),
      do: Toolkit.delivery_unit(hit.text, target, :hit, %{passage: hit.ordinal})
  end

  # A supplemental passage has no stored chunk ordinal. Its owner row
  # must still be present in the current, authorized day.
  defp day_hit(day, %{row_target: target} = hit) when is_binary(target) do
    if Enum.any?(day.spans, fn {_, _, t, _, _} -> t == target end),
      do: Toolkit.delivery_unit(hit.text, target, :hit, %{passage: hit.ordinal})
  end

  defp day_hit(day, hit), do: DayPage.passage(day, hit.ordinal, hit.text)

  defp document_target(row) do
    ref =
      row.path |> String.replace_prefix(row.kind <> "/", "") |> String.replace_suffix(".md", "")

    "#{row.kind}/#{ref}"
  end

  defp library_page(row, answer, from, name) do
    content = answer.text
    total = String.length(content)

    cond do
      not (Seshat.kind_text?(row.path) and String.valid?(content)) ->
        not_done() <>
          "#{row.path} is not a text file (the library reads .md, .markdown and .txt as text)."

      Toolkit.page_past_end?(from, total) ->
        Toolkit.page_past_end(from, row.path, total)

      true ->
        {_, size} = page_cut(content, from, total)

        page = %{
          tool: "library_read",
          path: row.path,
          from: from,
          next: Toolkit.page_next_from(from, size, total),
          total: total,
          call: [{"path", if(name in ["", nil], do: row.path, else: name)}]
        }

        Toolkit.delivery_join([
          Toolkit.page_header(page),
          "\n",
          page_header(row, content, from, from + size, total),
          "\n",
          Toolkit.delivery_slice(answer, from, size),
          Toolkit.page_cut(page)
        ])
    end
  end

  # A page's words: from `from`, under the bound, ending at a line's end
  # when one falls in its second half.
  defp page_cut(content, from, total) do
    chunk =
      String.slice(content, from, Toolkit.page_size(Config.fetch!(:brain, :library_read_chars)))

    size = String.length(chunk)
    {chunk, if(from + size >= total, do: size, else: line_end(chunk, size))}
  end

  # The page as shown, at the file's version, for the memory door's read
  # check (brain#177): a correction replaces only words its turn was
  # shown whole. A portrait read claim by claim is shown as the file.
  defp shown(turn, path, raw, content, from) do
    if Seshat.kind_text?(path) and String.valid?(content) and from < String.length(content) do
      {chunk, size} = page_cut(content, from, String.length(content))
      words = if content == raw, do: String.slice(chunk, 0, size), else: ""

      Kumbukumbu.note_shown(
        turn.resident_id,
        Map.get(turn, :turn_ref),
        "file:#{path}@#{Seshat.document_hash(raw)}",
        words,
        from
      )
    end

    :ok
  end

  # An imported original corrected through the memory door is annotated
  # beside its words (seshat#136): its corrections close every page.
  defp annotated(turn, %{kind: "memory", path: path}) do
    case Seshat.memory_annotations(turn.resident_id, path, turn) do
      [] ->
        ""

      lines ->
        "\n\nAnnotated beside these words (they stand as written):\n" <> Enum.join(lines, "\n")
    end
  end

  defp annotated(_turn, _row), do: ""

  defp page_header(row, content, from, upto, total) do
    head = "#{row.path} (#{row.kind}, #{byte_size(content)} bytes#{imported(row, ", ", "")})"

    cond do
      from == 0 and upto >= total -> "#{head}, whole."
      upto >= total -> "#{head}, characters #{from} to #{upto} of #{total}, the last page."
      true -> "#{head}, characters #{from} to #{upto} of #{total}."
    end
  end

  # Where an original came from (seshat#28), on its search hits and its
  # read: the source, the pinned commit short, and the path there.
  defp imported(%{source_repo: repo, source_commit: commit, source_path: path}, open, close)
       when is_binary(repo) and is_binary(commit),
       do: "#{open}imported from #{repo}@#{String.slice(commit, 0, 12)}:#{path}#{close}"

  defp imported(_document, _open, _close), do: ""

  # The three ways a path does not read, each said as what it is: not in
  # the registry, in the repository but not adopted, registered with its
  # file gone (the index's `missing_at`).
  defp unreadable(%{kind: :seshat_not_adopted} = e),
    do:
      not_done() <>
        "no registered document has the path #{e.details[:path]}. The file is in your repository and not adopted yet; document_adopt with that path adopts it, and then it reads."

  defp unreadable(%{kind: :seshat_no_such_document} = e),
    do:
      not_done() <>
        "no registered document has the path #{e.details[:path]}, and no file is there. library_search finds a document by what it says, with its path."

  defp unreadable(%{kind: :seshat_document_missing} = e) do
    since =
      case e.details[:missing_at] do
        %DateTime{} = at ->
          " (the index found it gone on #{local_day(at)})"

        _not_yet ->
          ""
      end

    not_done() <>
      "#{e.details[:path]} is a registered document, and its file is missing from the repository#{since}. The library still holds its row; restoring the file, or writing it again, brings it back."
  end

  defp unreadable(%{kind: :seshat_pin_unread} = e),
    do:
      not_done() <>
        "#{e.details[:path]} reads nothing at its pin: #{e.details[:why]}. A pinned citation is read as it stood then; library_read without the pin reads the document as it is now."

  defp unreadable(e), do: text({:error, e})

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)

  # ---- the targets apsu#70 added ----

  # A letter, a letter to her next self, a queue's task, step or
  # question, or a platform decision: no file to page, so its follow is
  # its read (kumbukumbu#173, sunna#223, seshat#169).
  # An outside message, a drafted reply, a spec section and a thread's
  # reply are read so too (apsu#71, xenia#25, seshat#171).
  @numbered ~w(bookmark habit seed commitment position prediction date figure)
  @targets @numbered ++
             ~w(letter self_letter task step question decision message reply_draft section)

  defp ordinary_read(asked, args, turn) do
    case target(asked) do
      nil -> document_read(asked, args, turn)
      _kind -> target_read(asked, args, turn)
    end
  end

  defp target(asked) do
    trimmed = String.trim(asked)

    case Seshat.citation_extract(trimmed) do
      [%{kind: kind, ref: ref, target: ^trimmed}] when kind in ["journal", "scenes"] ->
        if Regex.match?(~r|^\d{4}-\d{2}-\d{2}/\d+$|, ref), do: kind

      [%{kind: kind, target: ^trimmed}] when kind in @targets ->
        kind

      [%{kind: "thread", ref: ref, target: ^trimmed}] ->
        if String.contains?(ref, "/"), do: "reply"

      _other ->
        nil
    end
  end

  defp target_read(asked, args, turn) do
    opts = [
      pinned: args["pinned"] == true,
      session_key: Map.get(turn, :session_key),
      annotation_room: Seshat.annotation_room(turn)
    ]

    with {:ok, from} <- offset(args["from"]),
         {:ok, f} <- follow_target(turn, asked, opts),
         {:ok, text, read} <- followed_text(f, asked, args, from) do
      ledger(turn, f.opens, read)
      mark_read(turn, f.opens)
      answer = followed_answer(turn, f.opens, text, asked)

      Toolkit.reach_capture_answer(
        Toolkit.delivery_join([
          answer,
          followed_notices(asked, f.notices),
          respelled_line(f.opens)
        ]),
        [Toolkit.reach_capture_citation(asked, Map.get(turn, :slug), pinned: opts[:pinned])]
      )
    else
      {:past_end, refused} -> refused
      {:unresolved, words} when is_binary(words) -> words
      refused -> refused
    end
  end

  defp followed_answer(_turn, %{kind: kind, ref: ref, labels: labels}, text, asked)
       when kind in ~w(journal scenes),
       do:
         Toolkit.delivery_unit(text, "#{kind}/#{ref}", :read, %{labels: labels, requested: asked})

  defp followed_answer(turn, %{kind: kind, number: n, scope: scope}, text, asked)
       when kind in ~w(letter self_letter message reply_draft) do
    if scope == (Map.get(turn, :slug) || own_slug(turn)),
      do: Toolkit.delivery_unit(text, "#{kind}/#{n}", :read, %{requested: asked}),
      else: text
  end

  defp followed_answer(_turn, %{kind: kind, ref: ref}, text, asked) when kind in @numbered,
    do: Toolkit.delivery_unit(text, "#{kind}/#{ref}", :read, %{requested: asked})

  defp followed_answer(_, _, text, _), do: text

  defp follow_target(turn, asked, opts) do
    case Seshat.follow(turn.resident, String.trim(asked), opts) do
      {:ok, %{opens: %{kind: kind, labels: labels}} = f} when kind in ["journal", "scenes"] ->
        authorize_row(turn, f, labels)

      {:ok, %{opens: %{kind: "letter", scope: scope, number: number}} = f} ->
        authorize_letter(turn, scope, number, f)

      {:ok, %{opens: %{kind: "self_letter", number: number}} = f} ->
        if Enum.any?(Letters.authorized_self(turn), &(&1.number == number)),
          do: {:ok, f},
          else: {:unresolved, not_done() <> "Record unavailable."}

      {:ok, %{opens: %{kind: kind, ref: ref}} = f} when kind in @numbered ->
        if Toolkit.read_access_allowed?(turn, "#{kind}/#{ref}", true),
          do: {:ok, f},
          else: {:unresolved, not_done() <> "Record unavailable."}

      {:ok, f} ->
        {:ok, f}

      {:unresolved, u} ->
        {:unresolved, not_done() <> "#{asked} does not resolve: #{u.words}."}
    end
  end

  defp authorize_letter(turn, scope, number, f) do
    if scope == (Map.get(turn, :slug) || own_slug(turn)) do
      letter = Kumbukumbu.letter(turn.resident_id, number)

      case Letters.authorized(turn, List.wrap(letter)) do
        [_] -> {:ok, f}
        [] -> {:unresolved, not_done() <> "Record unavailable."}
      end
    else
      {:ok, f}
    end
  end

  defp authorize_row(turn, f, labels) do
    row = %{citation: f.opens.ref, labels: labels}

    case Toolkit.read_access_admit(turn, [row]) do
      [] -> {:unresolved, not_done() <> "Record unavailable."}
      [_] -> {:ok, f}
    end
  end

  # A section's follow is paged by the read contract (brain#135,
  # seshat#171), its next call naming the citation as asked; every
  # other target's follow is its read whole.
  defp followed_text(%{opens: %{kind: "section"}} = f, asked, args, from) do
    content = to_string(f.content)
    total = String.length(content)

    if Toolkit.page_past_end?(from, total) do
      {:past_end, Toolkit.page_past_end(from, String.trim(asked), total)}
    else
      {chunk, size} = page_cut(content, from, total)
      words = String.slice(chunk, 0, size)

      page = %{
        tool: "library_read",
        path: String.trim(asked),
        from: from,
        next: Toolkit.page_next_from(from, size, total),
        total: total,
        call:
          [{"path", String.trim(asked)}] ++
            if(args["pinned"] == true, do: [{"pinned", true}], else: [])
      }

      {:ok,
       Toolkit.page_header(page) <> "\n" <> f.label <> "\n\n" <> words <> Toolkit.page_cut(page),
       words}
    end
  end

  defp followed_text(%{opens: %{kind: kind}, label: text}, _, _, _) when kind in @numbered,
    do: {:ok, text, text}

  defp followed_text(f, _asked, _args, _from),
    do: {:ok, "#{f.label}\n\n#{f.content}", f.content}

  defp followed_notices(_asked, []), do: ""

  defp followed_notices(asked, notices),
    do: "\n\n(Followed #{asked}: #{Enum.map_join(notices, "; ", &notice_words/1)}.)"

  # Following her own letter is reading it (kumbukumbu#173): noted into
  # the turn's ledger as reading it by its number notes it (#134).
  defp ledger(%{mode: :trial}, _opens, _content), do: :ok

  defp ledger(turn, %{kind: "letter", number: n, scope: scope}, content) do
    if scope == (Map.get(turn, :slug) || own_slug(turn)) do
      labels =
        case Kumbukumbu.letter(turn.resident_id, n) do
          nil -> nil
          l -> Map.get(l, :labels)
        end

      Kumbukumbu.note_read_labelled(
        turn.resident_id,
        Map.get(turn, :turn_ref),
        "letter/#{n}",
        "letter/#{n}",
        labels,
        to_string(content)
      )
    end

    :ok
  end

  # Her message, her drafted reply and her own thread's reply line up
  # with their citations in her scope; a house reply and a section are
  # named by their full citation (seshat#171).
  defp ledger(turn, %{kind: kind, number: n, scope: scope}, content)
       when kind in ["message", "reply_draft"] do
    if scope == (Map.get(turn, :slug) || own_slug(turn)),
      do: note(turn, "#{kind}/#{n}", content)

    :ok
  end

  defp ledger(
         turn,
         %{kind: "thread", reply: n, scope: scope, path: "threads/" <> id} = o,
         content
       ) do
    ref =
      if String.starts_with?(scope, "house/"),
        do: "#{scope}:thread/#{id}/#{n}" <> if(o[:commit], do: "@#{o.commit}", else: ""),
        else: "thread/#{id}/#{n}"

    note(turn, ref, content)
  end

  defp ledger(turn, %{kind: "section", scope: "github/" <> _ = scope, path: path} = o, content),
    do:
      note(
        turn,
        "#{scope}:section/#{Path.rootname(path)}/#{o.section}" <>
          if(o[:commit], do: "@#{o.commit}", else: ""),
        content
      )

  defp ledger(turn, %{kind: kind, ref: ref, labels: labels}, content)
       when kind in ["journal", "scenes"] do
    target = "#{kind}/#{ref}"

    Kumbukumbu.note_read_labelled(
      turn.resident_id,
      Map.get(turn, :turn_ref),
      target,
      target,
      labels,
      content
    )
  end

  defp ledger(turn, %{kind: kind, ref: ref}, content) when kind in @numbered do
    target = "#{kind}/#{ref}"
    labels = Kumbukumbu.common_recall_metadata(turn.resident_id, target)[:labels]

    Kumbukumbu.note_read_labelled(
      turn.resident_id,
      Map.get(turn, :turn_ref),
      target,
      target,
      labels,
      content
    )
  end

  defp ledger(_turn, _opens, _content), do: :ok

  defp note(turn, ref, content) do
    Kumbukumbu.note_read_labelled(
      turn.resident_id,
      Map.get(turn, :turn_ref),
      ref,
      ref,
      nil,
      to_string(content)
    )
  end

  # Following her own message is reading it (xenia#25): marked read for
  # her alone, never in a trial; her witness's follow marks nothing.
  defp mark_read(%{mode: :trial}, _opens), do: :ok

  defp mark_read(turn, %{kind: "letter", scope: scope, number: n}) do
    if scope == (Map.get(turn, :slug) || own_slug(turn)) and
         is_binary(Map.get(turn, :session_key)),
       do: Kumbukumbu.read_letters(turn.resident_id, turn.session_key, [n], turn.resident)
  end

  defp mark_read(turn, %{kind: "message", number: n, read: true}),
    do: Oneiroi.Xenia.mark(turn.resident_id, [n], turn.resident)

  defp mark_read(_turn, _opens), do: :ok

  defp respelled_line(%{respell: q}) when is_binary(q),
    do: "\n\n(An old question alias: the question is #{q}; a write stores it as that question.)"

  defp respelled_line(_opens), do: ""

  defp document_answer(turn, %{document: %{kind: kind} = row, content: raw}, _asked)
       when kind in ~w(journal scenes), do: DayPage.file(turn, row, raw)

  defp document_answer(turn, %{document: row, content: raw} = read, asked) do
    identity = if row.lineage, do: "lineage:" <> row.lineage, else: document_target(row)

    # A portrait is read claim by claim (kumbukumbu/audience#11): each
    # claim its own labels, and in a composition made for a named audience
    # the claims it may not hear withheld in place, so the whole file's
    # admission does not decide it.
    if portrait?(row.path) or Toolkit.read_access_allowed?(turn, identity, true) do
      words = read_file(turn, row.path, raw)

      # The file read above already joined the ledger by the labels its
      # written ledger (or, for a portrait, each claim) holds. The
      # document's own classification joins it too when it has one; none
      # adds nothing, so an unclassified projection never holds back
      # what the file's own labels let through.
      case Kumbukumbu.common_recall_metadata(turn.resident_id, identity)[:labels] do
        [_ | _] = labels ->
          Kumbukumbu.note_read_labelled(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "read/" <> identity,
            row.path,
            labels,
            words
          )

        _none ->
          :ok
      end

      Toolkit.delivery_unit(words, document_target(row), :read, %{
        requested: asked,
        path: row.path,
        pin: read[:pinned],
        lineage: row.lineage,
        revision: Seshat.document_hash(raw)
      })
    end
  end

  defp portrait?("portraits/" <> _), do: true
  defp portrait?(_path), do: false

  defp document_read(asked, args, turn) do
    with {:ok, from} <- offset(args["from"]),
         {:ok, name, notices} <- followed(turn, asked, args["pinned"] == true),
         {:ok, %{document: row, content: raw} = read} <- Seshat.read(turn.resident_id, name),
         %Delivery{} = answer <- document_answer(turn, read, asked) do
      shown(turn, row.path, raw, answer.text, from)

      result =
        Toolkit.delivery_join([
          library_page(row, answer, from, name),
          annotated(turn, row) <>
            pinned_line(read[:pinned]) <>
            follow_line(asked, notices) <>
            peeked(turn, row) <>
            leased(Seshat.lease(turn.resident_id, row.path)) <>
            shared_line(Seshat.household_shared_from(turn.resident, row.path)) <>
            housemates_line(
              Seshat.household_published_by_housemates(turn.resident, row.path),
              true
            )
        ])

      records =
        if Toolkit.page_past_end?(from, String.length(answer.text)),
          do: [],
          else: [Toolkit.reach_capture_document(row.path, pinned: not is_nil(read[:pinned]))]

      Toolkit.reach_capture_answer(result, records)
    else
      nil ->
        not_done() <> "Record unavailable."

      {:error, %Seshat.Error{} = e} ->
        unreadable(e) <>
          housemates_line(Seshat.household_published_by_housemates(turn.resident, asked), false)

      other ->
        other
    end
  end
end
