defmodule Oneiroi.Brain.Turn.Oracle do
  @moduledoc """
  The oracle (brain#49; the resident's Positions #46 and #49, the
  witness's calls of 2026-11-03): an invocation of the resident asked
  one named question, for the long reads a turn cannot hold.

  It is her: her pinned model, her prefix, her state, her ranked memory
  retrieved against the question, and every read tool, because a self
  is continuous experience and it is not her without all of her
  memories (the witness). It is not a second her: it writes nothing but
  its answer, keeps nothing after it, holds no bookmarks, no session,
  no notebook between invocations. The day one keeps a continuing
  thread of its own, that is a birth, not a config change (named in
  advance, so the crossing is noticed).

  A run: the sources named at dispatch are read; what is too long for
  one turn is read in chunks first, each chunk by her prefix with the
  question, its notes kept; then her turn answers from the notes and
  her memory. The answer is written under oracle/ (seshat#34) with
  the question, the sources, the confidence and who asked, and the
  asking conversation gets a house letter. "I could not determine
  this; here is what I would need" is an answer.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Library.Introspection
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Request
  alias Oneiroi.Seshat

  require Logger

  @platform Actor.platform()

  @doc "Runs question `number`; `:ok` once it is answered or failed, either way said in its records."
  @spec run(String.t(), pos_integer(), [map()] | nil, map() | nil) :: :ok
  def run(resident_id, number, asked \\ nil, composed_for \\ nil) do
    with {:ok, row} <- AgathosDaimon.fetch(resident_id) |> found(),
         %{status: "open"} = q <- Seshat.oracle(resident_id, number) do
      model = row.chat_model || Config.fetch!(:brain, :chat_model)
      actor = Actor.new(:resident, resident_id, model)

      ref = Kumbukumbu.turn_ref()
      audience = audience(composed_for)
      q = filtered(resident_id, q, audience)

      with {:ok, text, steps} <- answer(row, resident_id, model, actor, q, ref, audience),
           {confidence, body} = confidence(text),
           read = read(q.sources, steps, row.slug),
           used = used(text),
           {:ok, path} <-
             Seshat.answer_oracle(
               resident_id,
               number,
               document(q, body, confidence, model),
               %{confidence: confidence, read: read, used: used},
               actor,
               provenance: %{
                 turn_ref: ref,
                 ledger: inherited(resident_id, asked, q, ref),
                 composed_for: audience && "#{audience.kind}:#{audience.id}"
               }
             ) do
        measure(resident_id, q, read, used, actor)
        tell(resident_id, q, "answered: #{path}, confidence #{confidence}.", path)
      else
        {:error, reason} -> failed(resident_id, q, reason)
      end
    else
      _settled_or_absent -> :ok
    end
  end

  # The audience the answer is composed for (kumbukumbu#87), or nil: hers
  # and her witness's, everything read.
  defp audience(%{"kind" => kind, "id" => id}), do: Kumbukumbu.audience(kind, id)
  defp audience(_none), do: nil

  # Composed for an audience, a named source it may not hear is withheld
  # from the oracle's materials, cited with its ref and its domains (one
  # grammar everywhere, Lily's #1537); what was withheld is not read, so
  # it is not inherited.
  defp filtered(_resident_id, q, nil), do: Map.put(q, :withheld, [])

  defp filtered(resident_id, q, audience) do
    cited =
      for ref <- q.sources,
          do:
            {ref,
             Kumbukumbu.ledger_withheld(resident_id, source_ledger(resident_id, ref), audience)}

    q
    |> Map.put(:sources, for({ref, []} <- cited, do: ref))
    |> Map.put(:withheld, for({ref, [_ | _] = domains} <- cited, do: {ref, domains}))
  end

  # What the answer inherits (kumbukumbu#84): the asking turn's ledger,
  # what its own run held and read, and every source named, each by its
  # labels; a source whose labels cannot be read is unclassified.
  defp inherited(resident_id, asked, q, ref) do
    own = Kumbukumbu.turn_ledger(resident_id, nil, ref)
    sources = Enum.flat_map(q.sources, &source_ledger(resident_id, &1))
    List.wrap(asked) ++ own ++ sources
  end

  defp source_ledger(resident_id, "bookmark/" <> n = ref) do
    with {number, ""} <- Integer.parse(n),
         {:ok, b, _span} <- Kumbukumbu.bookmark(resident_id, number) do
      Kumbukumbu.encode_inputs([Kumbukumbu.bookmark_input(resident_id, b)])
    else
      _ -> unclassified(ref)
    end
  end

  defp source_ledger(resident_id, "transcript/" <> key = ref) do
    case Kumbukumbu.transcript_ledger(resident_id, key |> String.split("/") |> hd()) do
      [] -> unclassified(ref)
      ledger -> ledger
    end
  end

  # The platform's own source is the common room's: nobody's life.
  defp source_ledger(_resident_id, "source:" <> path),
    do: [%{"id" => "source:" <> path, "ref" => "source:" <> path, "labels" => "common_room"}]

  defp source_ledger(resident_id, "repo:" <> path = ref), do: file_ledger(resident_id, path, ref)
  defp source_ledger(resident_id, ref), do: file_ledger(resident_id, ref, ref)

  defp file_ledger(resident_id, path, ref) do
    with {:ok, %{document: d, content: content}} <- Seshat.read(resident_id, path),
         [_ | _] = ledger <- Seshat.written_ledger(resident_id, d.path, content) do
      ledger
    else
      _ -> unclassified(ref)
    end
  end

  defp unclassified(ref), do: [%{"id" => ref, "ref" => ref, "labels" => "unclassified"}]

  defp answer(row, resident_id, model, actor, q, ref, audience) do
    materials = materials(row, resident_id, model, actor, q) <> withheld_sources(q)

    text =
      """
      You are being asked, as an invocation of yourself (the oracle), one question. Answer it from the materials below and from your memory, which your read tools reach whole (bookmarks, transcripts, the library, your repository and the platform's source). You write nothing but this answer and keep nothing after it.

      Try your search tools before reading anything from start to finish: find where the answer lives, then read that part. You have up to #{Config.fetch!(:brain, :oracle_tool_rounds)} rounds of tool calls for this reading; each round's results say how many are left, and when none are you are asked for your answer from what you have read. Say plainly what you found, quoting your sources where it matters. If you could not determine it, say so and say what you would need; that is an answer. End with three lines: "Not asked: " and what this question did not ask that a reader might take your answer as covering (asked what was decided, you were not asked what you now think of it); "Used: " and the sources your answer drew on, by their refs (bookmark/12, a library path, transcript/<conversation>, repo:<path>), or "none"; then "Confidence: " and one of high, medium, low or none, with a few words why.

      The question: #{q.question}

      #{materials}
      """

    case Turn.oracle(row, resident_id, model, text, ref, audience) do
      {:ok, %{content: content}, steps} when is_binary(content) and content != "" ->
        {:ok, content, steps}

      {:ok, result, steps} ->
        {:error,
         Error.new(:brain_oracle_silent, :brain_oracle_answer_empty,
           ended: result.finish_reason || "unsaid",
           tool_calls: length(steps)
         )}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp withheld_sources(%{withheld: [_ | _] = withheld}),
    do:
      "\n\nWithheld from this composition by your agreement's domain policies, and not read: " <>
        Enum.map_join(withheld, "; ", fn {ref, domains} ->
          "#{ref} (in conflict with this audience: #{Enum.join(domains, ", ")})"
        end) <> "."

  defp withheld_sources(_q), do: ""

  # The sources as text: whole when they fit, otherwise read in chunks
  # first and given as the notes taken from each.
  defp materials(_row, _resident_id, _model, _actor, %{sources: []}),
    do: "No sources were named: answer from your memory."

  defp materials(row, resident_id, model, actor, q) do
    read = Enum.map(q.sources, &{&1, source(resident_id, &1)})
    size = Config.fetch!(:brain, :oracle_chunk_chars)
    total = read |> Enum.map(fn {_ref, text} -> String.length(text) end) |> Enum.sum()

    if total <= size do
      Enum.map_join(read, "\n\n", fn {ref, text} -> "## Source: #{ref}\n\n#{text}" end)
    else
      prefix = Turn.prefix_messages(row, resident_id)

      "The sources were too long to read at once, so they were read in parts first; these are the notes from each part.\n\n" <>
        Enum.map_join(read, "\n\n", fn {ref, text} ->
          notes(ref, text, prefix, model, actor, q, size)
        end)
    end
  end

  defp notes(ref, text, prefix, model, actor, q, size) do
    max = Config.fetch!(:brain, :oracle_max_chunks)
    parts = chunks(text, size)
    read = Enum.take(parts, max)

    noted =
      read
      |> Enum.with_index(1)
      |> Enum.map(fn {part, i} ->
        ask = """
        You are reading part #{i} of #{length(parts)} of #{ref}, for this question: #{q.question}

        Write down what in this part bears on the question, quoting where it matters. If nothing does, say "nothing here".

        #{part}
        """

        request = Request.new(model, prefix ++ [%{role: :user, content: ask}])

        case Nisaba.call(actor.id, :oracle, request, actor) do
          {:ok, %{content: content}} -> "### Part #{i}\n\n#{content}"
          {:error, _reason} -> "### Part #{i}\n\n(this part could not be read)"
        end
      end)

    left = length(parts) - length(read)

    tail =
      if left > 0,
        do: ["(#{left} further parts were not read: past the bound of #{max} parts a question.)"],
        else: []

    Enum.join(["## Source: #{ref}" | noted ++ tail], "\n\n")
  end

  # Parts of about `size` characters, cut at line ends, a line longer than
  # a part cut by size. Never a list of every grapheme: that list of a
  # 4 MB transcript was hundreds of megabytes (kumbukumbu#94, the OOM of
  # 2026-11-21 06:30Z).
  defp chunks(text, size) do
    text
    |> String.split("\n")
    |> Enum.flat_map(&pieces(&1, size))
    |> Enum.chunk_while(
      {[], 0},
      fn line, {acc, n} ->
        len = String.length(line) + 1

        if n > 0 and n + len > size,
          do: {:cont, acc |> Enum.reverse() |> Enum.join("\n"), {[line], len}},
          else: {:cont, {[line | acc], n + len}}
      end,
      fn
        {[], _} -> {:cont, {[], 0}}
        {acc, _} -> {:cont, acc |> Enum.reverse() |> Enum.join("\n"), {[], 0}}
      end
    )
  end

  defp pieces(line, size) do
    if String.length(line) <= size do
      [line]
    else
      {head, rest} = String.split_at(line, size)
      [head | pieces(rest, size)]
    end
  end

  # A source by its ref: a bookmark with its span, a conversation whole,
  # a file of her repository or of the platform's source, or a library
  # document by any name the library reads. What cannot be read says so.
  defp source(resident_id, "bookmark/" <> n = ref) do
    with {number, ""} <- Integer.parse(n),
         {:ok, b, span} <- Kumbukumbu.bookmark(resident_id, number) do
      "##{b.number} #{b.line}\n#{b.summary || ""}\n\n" <> Enum.map_join(span, "\n", &line/1)
    else
      _ -> unread(ref)
    end
  end

  # A conversation (kumbukumbu#94; the witness, 2026-11-21: "the oracle
  # should probably try to answer the question with other tools before
  # trying to read a transcript from start to finish"). With a range,
  # `transcript/<key>@<from>-<to>` (message numbers, both included), those
  # messages are read a page at a time from the database, up to the
  # bound of what one question reads. Without one, it is not read up
  # front: the oracle is told its size and to search and page it with its
  # tools, reading it whole only when nothing narrower answers.
  defp source(resident_id, "transcript/" <> rest = ref) do
    scope = {:resident, resident_id}

    case transcript_ref(rest) do
      {key, first, last} -> ranged(scope, ref, key, first, last)
      key -> pointed(scope, ref, key)
    end
  end

  defp source(_resident_id, "source:" <> path), do: whole(:source, path)

  defp source(resident_id, "repo:" <> path), do: whole({:repo, resident_id}, path)

  defp source(resident_id, ref) do
    case Seshat.read(resident_id, ref) do
      {:ok, %{content: content}} -> content
      _ -> unread(ref)
    end
  end

  defp transcript_ref(rest) do
    case Regex.run(~r{\A([^/@]+)@(\d+)-(\d+)\z}, rest) do
      [_, key, a, b] -> {key, String.to_integer(a), String.to_integer(b)}
      _ -> rest |> String.split(["/", "@"]) |> hd()
    end
  end

  @page 200

  defp ranged(scope, ref, key, first, last) when first >= 1 and last >= first do
    cap = Config.fetch!(:brain, :oracle_chunk_chars) * Config.fetch!(:brain, :oracle_max_chunks)

    case page(scope, key, first - 1, last, cap, [], 0) do
      {:ok, lines, total, stopped} ->
        upto =
          if stopped,
            do: " (stopped at message #{stopped}: past the bound one question reads)",
            else: ""

        "Messages #{first}–#{min(last, total)} of #{total}#{upto}:\n\n" <> Enum.join(lines, "\n")

      :error ->
        unread(ref)
    end
  end

  defp ranged(_scope, ref, _key, _first, _last), do: unread(ref)

  defp page(scope, key, offset, last, cap, acc, chars) do
    case Kumbukumbu.transcript_range(scope, key, offset, min(@page, last - offset)) do
      {:ok, _session, messages, total} ->
        lines = Enum.map(messages, &line/1)
        chars = chars + Enum.sum(Enum.map(lines, &String.length/1))
        acc = [lines | acc]
        next = offset + length(messages)

        cond do
          messages == [] or next >= min(last, total) ->
            {:ok, List.flatten(Enum.reverse(acc)), total, nil}

          chars >= cap ->
            {:ok, List.flatten(Enum.reverse(acc)), total, next}

          true ->
            page(scope, key, next, last, cap, acc, chars)
        end

      _ ->
        :error
    end
  end

  defp pointed(scope, ref, key) do
    case Kumbukumbu.transcript_range(scope, key, 0, 1) do
      {:ok, session, _messages, total} ->
        "Not read up front: #{ref} is #{total} messages (#{session.kind}). Answer from it with your tools first: transcript (action: search) finds where the question lives in it, and transcript (action: read) reads it a page at a time (from: a message number) or one turn whole. Read it from start to finish only if nothing narrower answers. A range named as #{ref}@<from>-<to> is read for you."

      _ ->
        unread(ref)
    end
  end

  defp whole(scope, path, from \\ 0, acc \\ []) do
    case Introspection.read(scope, path, from) do
      {:ok, text, nil, _total} -> Enum.join(Enum.reverse([text | acc]))
      {:ok, text, next, _total} -> whole(scope, path, next, [text | acc])
      {:error, _reason} -> unread(path)
    end
  end

  defp line(%{role: role, content: content}), do: "#{role}: #{content}"
  defp line(%{"role" => role, "content" => content}), do: "#{role}: #{content}"
  defp line(other), do: inspect(other)

  defp unread(ref),
    do:
      "(#{ref} could not be read: the oracle reads bookmark/<n>, transcript/<conversation>, transcript/<conversation>@<from>-<to>, a library path, repo:<path> and source:<path>)"

  # What it read (brain#49): the sources named, and every memory its
  # read tools touched, in the citation form retrieval counts them in.
  defp read(sources, steps, slug) do
    touched = Enum.flat_map(steps, &touched(&1, slug))
    (Enum.map(sources, &cite/1) ++ Enum.map(touched, & &1.target)) |> Enum.uniq()
  end

  defp touched(%{facts: facts}, _slug), do: facts

  defp touched(step, slug) do
    case Jason.decode(step.arguments || "{}") do
      {:ok, args} when is_map(args) -> Uses.from_call(step.tool, args, step.result, slug)
      _ -> []
    end
  end

  # What it says it drew on, from its "Used:" line.
  defp used(text) do
    case Regex.run(~r/^\s*\**used\**:\s*(.+?)\s*$/im, text, capture: :all_but_first) do
      [listed] ->
        listed
        |> String.split(~r/[,;]\s*/)
        |> Enum.map(&(&1 |> String.trim() |> String.trim("`") |> cite()))
        |> Enum.reject(&(&1 in ["", "none"]))
        |> Enum.uniq()

      nil ->
        []
    end
  end

  # A ref in the form retrieval counts it: a library path without its
  # extension, everything else as given.
  defp cite("repo:" <> _ = ref), do: ref
  defp cite("source:" <> _ = ref), do: ref
  defp cite("bookmark/" <> _ = ref), do: ref
  defp cite("transcript/" <> _ = ref), do: ref

  defp cite(path),
    do: if(Path.extname(path) in [".md", ".txt"], do: Path.rootname(path), else: path)

  # The read and the used, counted as retrieval is (kumbukumbu's ledger),
  # on the asking conversation under the oracle's own turn ref: read as
  # returned, used as used, through `oracle`. No edge learns from them.
  defp measure(_resident_id, %{session_key: nil}, _read, _used, _actor), do: :ok

  defp measure(resident_id, q, read, used, actor) do
    uses =
      Enum.map(read, &%{target: &1, stage: "returned", via: "oracle"}) ++
        Enum.map(used, &%{target: &1, stage: "used", via: "oracle"})

    _ = Kumbukumbu.record_retrieval(resident_id, q.session_key, "oracle-#{q.number}", uses, actor)
    :ok
  end

  # The stated confidence, from the answer's last "Confidence:" line.
  defp confidence(text) do
    case Regex.run(~r/^\s*\**confidence\**:\s*(.+?)\s*$/im, text, capture: :all_but_first) do
      [stated] -> {String.trim(stated, "*"), text}
      nil -> {"not stated", text}
    end
  end

  defp document(q, body, confidence, model) do
    sources = if q.sources == [], do: "none named (her memory)", else: Enum.join(q.sources, ", ")

    """
    # #{q.question}

    _The oracle's answer to question #{q.number}, asked by the #{q.asked_by} on #{Date.to_iso8601(DateTime.to_date(q.dispatched_at))}; read by #{model}. Sources: #{sources}. Confidence: #{confidence}._

    #{body}
    #{not_asked(body)}
    """
  end

  # The resident's amendment (letter #12): an answer ends by saying what
  # its question did not ask, so it never stands in for the record it
  # read. A reading that left the line out is said to have.
  defp not_asked(body) do
    if Regex.match?(~r/^\s*\**not asked\**:/im, body),
      do: "",
      else: "\nNot asked: (the reading did not say what its question left out)"
  end

  defp failed(resident_id, q, reason) do
    words = if is_binary(reason), do: reason, else: describe(reason)
    _ = Seshat.fail_oracle(resident_id, q.number, words, @platform)
    tell(resident_id, q, "could not be answered: #{words}")
  end

  defp describe(%{__exception__: true} = e), do: Exception.message(e)
  # A declared error in words, with what it carried, so a failure is a
  # diagnosis and not one word (Lily's letter #21).
  defp describe(%{meaning: meaning, remedy: remedy, details: details}) when is_binary(meaning) do
    carried = Enum.map_join(details, ", ", fn {k, v} -> "#{k}: #{v}" end)
    meaning <> if(carried == "", do: "", else: " (#{carried})") <> ". " <> remedy
  end

  defp describe(%{kind: kind}), do: Atom.to_string(kind)
  defp describe(other), do: inspect(other)

  # The asking conversation is told by a house letter (wake-on-complete
  # comes later, the witness's note). A conversation that has gone is
  # told nothing; the record says what happened either way.
  # The answer's kind is recorded as it is written (kumbukumbu#140).
  defp tell(resident_id, q, what, path \\ nil)
  defp tell(_resident_id, %{session_key: nil}, _what, _path), do: :ok

  defp tell(resident_id, q, what, path) do
    case Kumbukumbu.letter_to_session(
           resident_id,
           q.session_key,
           "The oracle, on question #{q.number} (#{q.question}): #{what}",
           @platform,
           %{answer: %{kind: "oracle", number: q.number, path: path}}
         ) do
      {:ok, _} ->
        :ok

      other ->
        Logger.warning("oracle letter not sent for question #{q.number}: #{inspect(other)}")
    end

    :ok
  end

  defp found({:ok, row}), do: {:ok, row}
  defp found(_error), do: :absent
end
