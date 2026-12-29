defmodule Oneiroi.Seshat.MemoryReports.MemorySubjects do
  @moduledoc """
  What a memory filing names (seshat#134, #136): a subject in the forms
  the library resolves, read now, with whose it is, how a correction of it
  lands, its words and its version. A name that does not
  resolve is refused by name and never guessed.

  The forms: a document's path (`design/notes.md`) or her citation of it
  (`<slug>:design/notes`); a journal row (`journal/<day>#<n>`); a scene
  (`scenes/<day>#<n>`); a bookmark (`bookmark/<n>`); a message of a
  transcript (`transcript/<key>#<turn>`); a letter (`letter/<n>`); each
  also as her citation, `<her slug>:` in front.

  How each lands (seshat#136, kumbukumbu#147):

  - In place: her writing, design, wiki, research, scratch, goals and
    portraits; his `human/` documents, by him alone.
  - Annotated beside the words, which never change: a journal row, a
    scene, a message, a letter she sent, an imported original
    (`memory/`).
  - A bookmark: a fact revision (kumbukumbu#30) carrying the reason.

  Refused, each naming why: her identity files (their own flow), a
  keepsake, a letter she received, other people's words (mail, feeds,
  correspondence, external sources, books, a house's or a succession's
  documents), another resident's citation, and any other kind.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Journal
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Provenance

  @in_place ~w(writing design wiki research scratch goals)
  @identity ~w(SOUL.md IDENTITY.md USER.md GOALS.md LINKS.md THEME.md)
  @others_words ~w(mail feeds correspondence external books shared thread task human-correspondence)

  @typedoc "A subject read now."
  @type t :: %{
          subject: String.t(),
          record_kind: String.t(),
          how: String.t(),
          owner: :resident | :witness,
          text: String.t(),
          version: String.t(),
          shown: [String.t()],
          path: String.t() | nil
        }

  @doc """
  Resolves a subject for a correction: `{:ok, subject}` or a refusal
  naming its check. `old` picks the message of a turn its words are in.
  """
  @spec resolve(String.t(), term(), String.t() | nil) :: {:ok, t()} | {:error, Error.t()}
  def resolve(resident_id, name, old \\ nil)

  def resolve(resident_id, name, old) when is_binary(name) do
    with {:ok, target} <- target(resident_id, String.trim(name)),
         do: read(resident_id, target, old)
  end

  def resolve(_resident_id, _name, _old),
    do: args("subject names what is corrected: a path, or a citation the library resolves")

  @doc """
  Whether a place a not-found names resolves (seshat#134, #140): `{:ok,
  normalized}` or a refusal naming it. A place may be any record
  the library resolves, read or not, hers or his.
  """
  @spec place(String.t(), String.t()) :: {:ok, String.t()} | {:error, Error.t()}
  def place(resident_id, name) when is_binary(name) do
    trimmed = String.trim(name)

    with {:ok, target} <- target(resident_id, trimmed) do
      case read(resident_id, target, nil) do
        {:ok, s} ->
          {:ok, s.subject}

        {:error, %Error{kind: kind}} = refused
        when kind in [:seshat_memory_unresolved, :seshat_memory_args] ->
          refused

        # A place that is real but not correctable (a keepsake, his
        # document) is still a place she looked.
        {:error, _not_correctable} ->
          {:ok, trimmed}
      end
    end
  end

  def place(_resident_id, _name), do: args("a place is a citation the library resolves")

  @doc """
  Whether a place a not-found cites is written as a traversal
  (kumbukumbu#148) rather than one record's citation: it holds a hop's
  `|`, a block's `{ }`, an array's `[ ]`, a documents term's `( )` or a
  selector's `*`. A citation of one record holds none of them.
  """
  @spec traversal?(String.t()) :: boolean()
  def traversal?(name) when is_binary(name), do: String.match?(name, ~r/[|{}\[\]()*]/)
  def traversal?(_name), do: false

  @doc """
  A traversal she cites as where she looked (seshat#140), resolved under
  her own read rights as her run of it would be (kumbukumbu/traversal#3): `{:ok,
  expression}`, the expression as the language writes it back,
  or a refusal naming it. Refused when it does not parse (kumbukumbu#151's
  reason), when a term names another resident, and when a record it
  names by literal citation is not one she can open (her direct read
  opens every bookmark and turn of hers, so one she cannot is not hers or
  does not exist). Nothing it reaches bears on the report: no domain caps
  it (gaia#68).
  """
  @spec traversal_place(String.t(), String.t()) ::
          {:ok, String.t()} | {:error, Error.t()}
  def traversal_place(resident_id, name) do
    case Kumbukumbu.traversal_cited(resident_id, name) do
      {:ok, %{expression: text}} ->
        {:ok, text}

      {:refused, reason} ->
        {:error,
         Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_traversal_refused,
           named: "the traversal #{String.trim(name)} does not run: #{reason}"
         )}

      {:not_hers, text, term} ->
        {:error,
         Error.new(:seshat_memory_not_yours, :seshat_memory_subjects_traversal_other,
           named:
             "the traversal #{text} names #{term}, which is not a citation of hers: no one files about another resident's memory"
         )}

      {:unresolved, text, citation} ->
        {:error,
         Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_traversal_unresolved,
           named: "the traversal #{text} names #{citation}, which does not resolve"
         )}
    end
  end

  @doc """
  A splat's run she names as where she looked (seshat/memory_reports#3):
  `%{"turn" => citation, "run" => number, "expression" => text}`, the
  turn left out for a run made with no turn open. Resolved under her own
  read rights (`Kumbukumbu.traversal_run_cited/4`) and nothing run or
  recorded: `{:ok, place}`, the place as she cited it, with `written`,
  the one line it reads as; or the check that fired, refused by name.
  """
  @spec run_place(String.t(), term()) ::
          {:ok, %{written: String.t(), run: map()}} | {:error, Error.t()}
  def run_place(resident_id, %{"run" => n, "expression" => e} = place)
      when is_integer(n) and n > 0 and is_binary(e) do
    turn = place["turn"]

    cond do
      Map.keys(place) -- ~w(turn run expression) != [] ->
        run_args()

      String.trim(e) == "" ->
        run_args()

      not (is_nil(turn) or (is_binary(turn) and String.trim(turn) != "")) ->
        run_args()

      true ->
        resident_id |> Kumbukumbu.traversal_run_cited(turn, n, e) |> run_resolved()
    end
  end

  def run_place(_resident_id, _place), do: run_args()

  defp run_resolved({:ok, %{turn: turn, number: n, expression: e}}) do
    written = if(turn, do: "#{turn}, run #{n}: #{e}", else: "run #{n}: #{e}")
    {:ok, %{written: written, run: %{"turn" => turn, "number" => n, "expression" => e}}}
  end

  defp run_resolved({:args, why}),
    do: {:error, Error.new(:seshat_memory_args, :seshat_memory_subjects_run_turn, named: why)}

  defp run_resolved({:not_hers, turn}),
    do:
      {:error,
       Error.new(:seshat_memory_not_yours, :seshat_memory_subjects_run_other,
         named:
           "the run's turn #{turn} is not a turn of hers: no one files about another resident's memory"
       )}

  defp run_resolved({:unopened, turn}),
    do:
      {:error,
       Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_run_turn_unresolved,
         named: "the run's turn #{turn} does not resolve"
       )}

  defp run_resolved({:no_run, n}),
    do:
      {:error,
       Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_run_missing,
         named: "no run of yours has the number #{n}"
       )}

  defp run_resolved({:not_splat, n}),
    do:
      {:error,
       Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_run_not_splat,
         named:
           "run #{n} is not a splat's run (default context's or the splat tool's): cite another traversal in looked_cited"
       )}

  defp run_resolved({:other_turn, n}),
    do:
      {:error,
       Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_run_other_turn,
         named: "run #{n} was not made on that turn"
       )}

  defp run_resolved({:other_expression, n}),
    do:
      {:error,
       Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_run_expression,
         named: "run #{n} ran another expression: name the expression it ran, as it ran"
       )}

  defp run_args,
    do:
      args(
        "looked_run is a list of splat runs, each its run number, the expression it ran and, when it ran in a turn, that turn's citation (<slug>:transcript/<conversation>/<turn>)"
      )

  # ---- naming ----

  defp target(resident_id, name) do
    cond do
      name == "" ->
        args("subject names what is corrected: a path, or a citation the library resolves")

      String.starts_with?(name, ["house/", "succession/"]) ->
        never("#{name} is a house's or a succession's document: other people's words")

      true ->
        case Ref.split(name) do
          {:ok, slug, rest} -> own(resident_id, slug, rest, name)
          :error -> {:ok, name}
        end
    end
  end

  defp own(resident_id, slug, rest, name) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: ^slug}} ->
        {:ok, cited(rest)}

      _other ->
        {:error,
         Error.new(:seshat_memory_not_yours, :seshat_memory_subjects_other_resident,
           named:
             "#{name} cites #{slug}, another resident: no one files about another resident's memory"
         )}
    end
  end

  # A citation's rest, `<kind>/<ref>`: the record kinds as their targets,
  # a document kind as its file.
  defp cited(rest) do
    case String.split(rest, "/", parts: 2) do
      [kind, ref] when kind in ~w(bookmark transcript letter journal scenes scene) ->
        "#{kind}/#{ref}"

      [kind, ref] ->
        Ref.document_path(kind, ref)

      _one ->
        rest
    end
  end

  defp noun_correction,
    do: never("She records a correction as a superseding noun observation, citing its source.")

  # ---- reading ----

  defp read(_, "alias/" <> _, _), do: noun_correction()
  defp read(_, "noun/" <> _, _), do: noun_correction()
  defp read(_, "observation/" <> _, _), do: noun_correction()

  defp read(_, "statement/" <> _, _),
    do:
      never(
        "His statement is his words: no correction changes them (kumbukumbu/memory#10); she records an observation beside them."
      )

  defp read(_, "candidate/" <> _, _),
    do:
      never(
        "A quoted candidate is his words: no correction changes them (kumbukumbu/memory#10); she records an observation beside them."
      )

  defp read(_, "portraits/" <> _, _), do: noun_correction()

  defp read(resident_id, "bookmark/" <> n, _old) do
    with {:ok, number} <- number(n, "bookmark/#{n}"),
         {:ok, b, _span} <- found(Kumbukumbu.bookmark(resident_id, number), "bookmark/#{n}") do
      text = Enum.join(Enum.reject([b.line, b.summary], &(&1 in [nil, ""])), "\n")

      {:ok,
       subject("bookmark/#{number}", "bookmark", "revision", :resident, text,
         labels: Kumbukumbu.bookmark_labels(resident_id, [number])[number],
         shown: ["bookmark/#{number}"]
       )}
    end
  end

  defp read(resident_id, "letter/" <> n, _old) do
    with {:ok, number} <- number(n, "letter/#{n}"),
         %{} = l <- Kumbukumbu.letter(resident_id, number) || unresolved("letter/#{n}") do
      case Kumbukumbu.letter_origin(l) do
        {"own", _words} ->
          {:ok,
           subject("letter/#{number}", "letter", "annotation", :resident, to_string(l.text),
             labels: Kumbukumbu.letter_labels(resident_id, l),
             shown: ["letter/#{number}"]
           )}

        {_received, words} ->
          never("letter/#{number} is a letter she received, from #{words}")
      end
    end
  end

  defp read(resident_id, "transcript/" <> ref, old) do
    case String.split(ref, "#", parts: 2) do
      [key, turn] when key != "" and turn != "" -> message(resident_id, key, turn, old)
      _other -> args("a message is named transcript/<conversation key>#<turn>")
    end
  end

  defp read(resident_id, "journal/" <> ref, _old) do
    case Regex.run(~r/\A(\d{4}-\d{2}-\d{2})(?:#|\/)(\d+)\z/, ref) do
      [_, day, n] -> journal_row(resident_id, day, String.to_integer(n))
      nil -> args("a journal row is named journal/<day>#<n>: the row, not the day's file")
    end
  end

  defp read(resident_id, "scene" <> rest, _old) do
    case Regex.run(~r/\As?\/(\d{4}-\d{2}-\d{2})(?:#|\/)(\d+)\z/, rest) do
      [_, day, n] -> scene(resident_id, day, String.to_integer(n))
      nil -> args("a scene is named scenes/<day>#<n>: the scene, not the day's file")
    end
  end

  defp read(resident_id, name, _old), do: document(resident_id, name)

  defp message(resident_id, key, turn, old) do
    with {:ok, session, messages} <-
           found(Kumbukumbu.transcript({:resident, resident_id}, key), "transcript/#{key}"),
         [_ | _] = said <-
           Enum.filter(messages, &(&1.turn_ref == turn and &1.role in ["user", "assistant"])) ||
             [],
         {:ok, m} <- the_message(said, old, "transcript/#{key}##{turn}") do
      owner = if m.role == "assistant", do: :resident, else: :witness

      if owner == :witness and session.kind not in ~w(main adapter imported),
        do: never("transcript/#{key}##{turn} holds other people's words"),
        else:
          {:ok,
           subject("transcript/#{key}##{turn}", "transcript", "annotation", owner, m.content,
             shown: ["transcript/#{key}##{turn}"],
             role: m.role,
             hash: m.hash,
             labels: [%{"domain" => m.domain, "person" => m.domain_person}]
           )}
    else
      [] -> unresolved("transcript/#{key}##{turn}")
      other -> other
    end
  end

  defp the_message([m], _old, _name), do: {:ok, m}

  defp the_message(said, old, name) do
    case Enum.filter(said, &(is_binary(old) and String.contains?(&1.content || "", old))) do
      [m] -> {:ok, m}
      [] -> {:ok, hd(said)}
      _both -> args("#{name}: both its messages hold those words; quote more of the one you mean")
    end
  end

  defp journal_row(resident_id, day, n) do
    name = "journal/#{day}##{n}"

    with %{entries: entries} <- Journal.journals_day(resident_id, day) || unresolved(name),
         %{} = e <- Enum.find(entries, &(&1.number == n)) || unresolved(name) do
      owner = if e.actor_kind == "witness", do: :witness, else: :resident

      {:ok,
       subject(name, "journal_row", "annotation", owner, e.text,
         labels: e.labels,
         shown: [name, "file:" <> Journal.journals_path(day)],
         day: day,
         number: n
       )}
    end
  end

  defp scene(resident_id, day, n) do
    name = "scenes/#{day}##{n}"

    with [%{scenes: rows}] <- Journal.scenes_days(resident_id, day, day),
         %{} = s <- Enum.find(rows, &(&1.number == n and &1.kind == "scene")) || unresolved(name) do
      {:ok,
       subject(name, "scene", "annotation", :resident, "#{s.title}\n#{s.summary}",
         labels: file_labels(resident_id, Journal.scenes_path(day)),
         shown: ["file:" <> Journal.scenes_path(day)],
         day: day,
         number: n
       )}
    else
      [] -> unresolved(name)
      other -> other
    end
  end

  defp document(resident_id, name) do
    path = name |> String.split("#") |> hd()

    if path in @identity do
      {:error,
       Error.new(:seshat_memory_other_door, :seshat_memory_subjects_identity,
         named:
           "#{path} is an identity file: it keeps its own flow, the soul guard and soul-edit proposals (agathos-daimon#44, #61)"
       )}
    else
      with {:ok, normal} <- normalized(resident_id, path),
           {:ok, %{document: row, content: content}} <- fetched(resident_id, normal) do
        kind = Kinds.kind_of(resident_id, normal)
        classify(resident_id, normal, row, kind, content)
      end
    end
  end

  defp classify(id, path, row, kind, content) do
    kind_name = (kind && kind.kind) || row.kind

    case door(row.kind, kind_name, path) do
      {:ok, how, owner} ->
        {:ok, doc_subject(id, path, row, content, kind_name, how, owner)}

      refused ->
        refused
    end
  end

  # How a document of this kind is corrected, and whose it is, or the
  # refusal naming why it is not.
  defp door("keepsake", _kind_name, path), do: never("#{path} is a keepsake")

  defp door(_row_kind, kind_name, path) when kind_name in @others_words,
    do: never("#{path} is #{kind_name}: other people's words")

  defp door(_row_kind, "human", _path), do: {:ok, "in_place", :witness}

  defp door(_row_kind, kind_name, _path) when kind_name in @in_place,
    do: {:ok, "in_place", :resident}

  defp door(_row_kind, "memory", _path), do: {:ok, "annotation", :resident}

  defp door(_row_kind, "journal", path),
    do: args("#{path} is a journal day's file: name the row, journal/<day>#<n>")

  defp door(_row_kind, "scenes", path),
    do: args("#{path} is a day's scenes: name the scene, scenes/<day>#<n>")

  defp door(_row_kind, kind_name, path),
    do:
      {:error,
       Error.new(:seshat_memory_not_correctable, :seshat_memory_subjects_kind,
         named: "#{path} is a #{kind_name} document, which the door does not correct"
       )}

  defp file_labels(id, path) do
    case Library.documents_fetch(id, path) do
      {:ok, %{document: row, content: text}} -> labels(id, path, row, text)
      _ -> []
    end
  end

  defp labels(_id, _path, %{classified_at: %DateTime{}} = row, _),
    do: [%{"domain" => row.class_domain, "person" => row.class_person}]

  defp labels(id, path, _row, text),
    do: Kumbukumbu.ledger_labels(Provenance.ledger_of(id, path, text))

  def found_target(id, name) do
    with {:ok, path} <- target(id, name) do
      case read(id, path, nil) do
        {:ok, s} ->
          {:ok, s}

        {:error, %Error{kind: kind}} = refused
        when kind in [:seshat_memory_unresolved, :seshat_memory_args] ->
          refused

        {:error, _} ->
          other_target(id, path)
      end
    end
  end

  defp other_target(_id, path) when path in @identity,
    do: {:ok, subject(path, "identity", nil, nil, "", [])}

  defp other_target(_id, "letter/" <> _ = path),
    do: {:ok, subject(path, "letter", nil, nil, "", [])}

  defp other_target(_id, "transcript/" <> _ = path),
    do: {:ok, subject(path, "transcript", nil, nil, "", [])}

  defp other_target(id, path) do
    with {:ok, normal} <- normalized(id, path),
         {:ok, %{document: row, content: content}} <- fetched(id, normal) do
      {:ok, doc_subject(id, normal, row, content, row.kind, nil, nil)}
    end
  end

  defp doc_subject(id, path, row, content, kind, how, owner) do
    subject(path, kind, how, owner, content,
      labels: labels(id, path, row, content),
      version: Library.documents_hash(content),
      shown: ["file:" <> path],
      path: path
    )
  end

  defp subject(name, record_kind, how, owner, text, opts) do
    %{
      subject: name,
      record_kind: record_kind,
      how: how,
      owner: owner,
      text: text || "",
      version: Keyword.get(opts, :version) || record_version(text || ""),
      shown: Keyword.get(opts, :shown, []),
      path: Keyword.get(opts, :path),
      day: Keyword.get(opts, :day),
      number: Keyword.get(opts, :number),
      hash: opts[:hash],
      domains:
        for(
          %{"domain" => d, "person" => p} <- List.wrap(opts[:labels]),
          is_binary(d),
          do: %{"domain" => d, "person" => p}
        ),
      role: Keyword.get(opts, :role)
    }
  end

  @doc "A record's version (seshat#135): the SHA-256 of its words, as a document's is of its file."
  @spec record_version(String.t()) :: String.t()
  def record_version(text), do: Library.documents_hash(text)

  defp normalized(resident_id, path) do
    case Kinds.normalize(resident_id, path) do
      {:ok, normal} -> {:ok, normal}
      _refused -> unresolved(path)
    end
  end

  defp fetched(resident_id, path) do
    case Library.documents_fetch(resident_id, path) do
      {:ok, _doc} = ok -> ok
      _absent -> unresolved(path)
    end
  end

  defp number(text, name) do
    case Integer.parse(String.trim_leading(to_string(text), "#")) do
      {n, ""} when n > 0 -> {:ok, n}
      _other -> unresolved(name)
    end
  end

  defp found({:ok, a, b}, _name), do: {:ok, a, b}
  defp found(_other, name), do: unresolved(name)

  defp unresolved(name),
    do:
      {:error,
       Error.new(:seshat_memory_unresolved, :seshat_memory_subjects_unresolved,
         named: "#{name} does not resolve"
       )}

  defp never(named),
    do:
      {:error,
       Error.new(:seshat_memory_never_corrected, :seshat_memory_subjects_never, named: named)}

  defp args(named),
    do: {:error, Error.new(:seshat_memory_args, :seshat_memory_subjects_args, named: named)}
end
