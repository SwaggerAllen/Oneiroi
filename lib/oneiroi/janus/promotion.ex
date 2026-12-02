defmodule Oneiroi.Janus.Promotion do
  @moduledoc """
  C0 by promotion (janus#103; the witness, 2026-12-01, and Lily's
  design/succession-workspace.md, fifth revision, "C0 by promotion"):
  a record she selects, or a proposal she accepts, is copied into her
  succession's workspace as her act, and the item's citation becomes
  the pinned copy, `succession/<slug>-<n>:doc/shared/<slug>/<path>@<sha>`.
  Judges read C0 there through the workspace's ordinary reads, domain
  and audience policy applying.

  **What needs no promotion.** A thread or document of her house keeps
  its house citation (janus#43), and a citation of her succession's
  workspace is a copy already: each is checked to read for her and kept.

  **What is promoted.** Whole files of hers: a document, a journal day
  (`journal/<day>`), a scene day (`scene/<day>`, the scene clause), an
  identity file whole (`SOUL.md`), and the records rendered as files on
  their write (sima-qian#78): a session (`transcript/<key>`), one turn
  (`transcript/<key>/<turn ref>`), a bookmark, a house letter
  (`letter/<n>`), a letter to her next self (`self_letter/<n>`). A record
  file is rendered first, so a turn captured a moment ago is there.

  **What is refused, at the moment it is chosen and by name.** A
  citation that resolves for nobody (`janus_c0_unresolved`: the 12-01
  dry run's message number where a turn ref belongs among them); what is
  not a whole file (`janus_c0_not_promotable`: a single journal entry, a
  soul line, a position, a habit and the other rows); what her
  repository holds no words of (`janus_c0_withheld`: a private session
  she has not shared, a sealed turn or letter); and a record her policy
  withholds from the workspace's audience, its roster, refused with the
  disclosure pattern (kumbukumbu#85's file check) and never copied.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Roster
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @cite ~r{\A(?<slug>[a-z0-9][a-z0-9-]*):(?<rest>.+)\z}
  # The rows a citation names that are no file of hers (seshat#14's
  # record kinds): C0 promotes whole files.
  @rows ~w(position prediction habit seed commitment date figure web doc memory)

  @doc "Her episode's workspace id (janus#102)."
  defdelegate workspace_id(resident_id, episode), to: Roster

  @doc """
  What a citation is, resolved for her now: `{:keep, citation}` (her
  house's, or her succession's, read as she reads it), `{:file, path}`
  or `{:record, kind, args, path}` in her repository, or a named
  refusal. Nothing is written.
  """
  @spec resolve(String.t(), pos_integer(), String.t()) ::
          {:keep, String.t()}
          | {:identity, String.t()}
          | {:file, String.t()}
          | {:record, String.t(), map(), String.t()}
          | {:error, term()}
  def resolve(resident_id, _episode, citation) when is_binary(citation) do
    citation = String.trim(citation)
    her = Actor.new(:resident, resident_id)

    cond do
      match?({:ok, _}, Seshat.house_citation(citation)) ->
        kept(her, Seshat.house_citation(citation), citation)

      match?({:ok, _}, Seshat.succession_citation(citation)) ->
        kept(her, Seshat.succession_citation(citation), citation)

      true ->
        hers(resident_id, citation)
    end
  end

  def resolve(_resident_id, _episode, _citation),
    do:
      {:error,
       Error.new(:janus_c0_unresolved, :janus_c0_cite_text, named: "a citation is a text")}

  @doc """
  Whether a citation resolves for her now (a judge's proposal, janus#103):
  `:ok`, or the refusal its selection would meet. Nothing is copied: a
  proposal is promoted when she accepts it.
  """
  @spec check(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  def check(resident_id, episode, citation) do
    case resolve(resident_id, episode, citation) do
      {:error, _} = refused ->
        refused

      {:keep, _} ->
        :ok

      {:identity, file} ->
        with {:ok, _words} <- identity(resident_id, file, citation), do: :ok

      {:file, path} ->
        present(resident_id, path, citation)

      {:record, kind, args, path} ->
        with :ok <- SimaQian.render_record(resident_id, kind, args),
             do: present(resident_id, path, citation, {kind, args})
    end
  end

  @doc """
  Promotes the record into her episode's workspace as her act: `{:ok,
  nil}` when it needs none (a house or succession citation), `{:ok,
  copy}` with the copy's pinned citation, or a named refusal; the
  policy's refusal is Kumbukumbu's own, the disclosure pattern.
  """
  @spec promote(String.t(), pos_integer(), String.t()) ::
          {:ok, String.t() | nil} | {:error, term()}
  def promote(resident_id, episode, citation) do
    case resolve(resident_id, episode, citation) do
      {:error, _} = refused ->
        refused

      {:keep, _} ->
        {:ok, nil}

      # Her identity file whole, as it stands where it is kept (her
      # repository has it only as of her last backup), each soul line
      # she annotated private sealed in place (Lily's letter #2271).
      {:identity, file} ->
        with {:ok, words} <- identity(resident_id, file, citation),
             {:ok, %{citation: copy}} <-
               Seshat.succession_promote(
                 Actor.new(:resident, resident_id),
                 Roster.workspace_id(resident_id, episode),
                 file,
                 words
               ),
             do: {:ok, copy}

      {:file, path} ->
        copy(resident_id, episode, path, citation, nil)

      {:record, kind, args, path} ->
        with :ok <- SimaQian.render_record(resident_id, kind, args),
             do: copy(resident_id, episode, path, citation, {kind, args})
    end
  end

  # ---- resolving ----

  defp kept(her, {:ok, cite}, citation) do
    case Seshat.household_read_cited(her, cite) do
      {:ok, _doc} ->
        {:keep, citation}

      {:error, _} ->
        {:error, Error.new(:janus_c0_unreadable, :janus_c0_house_unreadable)}
    end
  end

  defp hers(resident_id, citation) do
    with {:ok, %{slug: slug}} <- AgathosDaimon.fetch(resident_id),
         %{"slug" => ^slug, "rest" => rest} <- Regex.named_captures(@cite, citation) do
      rest |> String.split("#") |> hd() |> String.split("/", trim: true) |> by_kind()
    else
      %{"slug" => other} ->
        {:error,
         Error.new(:janus_c0_unresolved, :janus_c0_cite_other,
           named:
             "#{citation} cites #{other}, not her: a record of another resident is not hers to put in C0"
         )}

      _shape ->
        {:error,
         Error.new(:janus_c0_unresolved, :janus_c0_cite_shape,
           named:
             "#{citation} is not a citation: hers is <her slug>:<kind>/<ref>, her house's house/<name>:thread/<id> or :doc/<path>"
         )}
    end
  end

  defp by_kind(["transcript", key]),
    do: {:record, "transcript", %{"key" => key}, SimaQian.record_path(:transcript, key)}

  defp by_kind(["transcript", key, turn]),
    do:
      {:record, "turn", %{"key" => key, "turn" => turn}, SimaQian.record_path(:turn, {key, turn})}

  defp by_kind([kind, n]) when kind in ["bookmark", "letter", "self_letter", "self-letter"] do
    record = if kind == "self-letter", do: "self_letter", else: kind

    case Integer.parse(n) do
      {number, ""} when number > 0 ->
        {:record, record, %{"number" => number},
         SimaQian.record_path(String.to_existing_atom(record), number)}

      _not ->
        {:error,
         Error.new(:janus_c0_unresolved, :janus_c0_cite_number,
           named: "#{kind}/#{n}: a #{kind} is cited by its number"
         )}
    end
  end

  defp by_kind(["journal", day]), do: {:file, "journal/#{Path.rootname(day)}.md"}

  defp by_kind(["journal", day, n]),
    do:
      {:error,
       Error.new(:janus_c0_not_promotable, :janus_c0_journal_entry,
         named:
           "journal/#{day}/#{n} is one entry of a day: C0 promotes the day whole, journal/#{day}"
       )}

  # The scene clause: a scene day is promotable and the reader names it.
  defp by_kind([kind, day]) when kind in ["scene", "scenes"],
    do: {:file, "scenes/#{Path.rootname(day)}.md"}

  defp by_kind(["soul", n]),
    do:
      {:error,
       Error.new(:janus_c0_not_promotable, :janus_c0_soul_line,
         named: "soul/#{n} is one line of her soul: C0 promotes SOUL.md whole, never a line"
       )}

  defp by_kind([kind | _]) when kind in @rows,
    do:
      {:error,
       Error.new(:janus_c0_not_promotable, :janus_c0_row,
         named: "a #{kind} is a row of hers, not a file: C0 promotes whole files"
       )}

  defp by_kind([file]) do
    if file in AgathosDaimon.identity_files(),
      do: {:identity, file},
      else: {:file, md(file)}
  end

  defp by_kind([kind | rest]) when kind in ["keepsake", "root", "goals"],
    do: {:file, md(Enum.join(rest, "/"))}

  defp by_kind(parts) when parts != [], do: {:file, md(Enum.join(parts, "/"))}

  defp by_kind([]),
    do:
      {:error,
       Error.new(:janus_c0_unresolved, :janus_c0_cite_empty,
         named: "a citation names a record after its colon"
       )}

  defp md(path), do: if(Path.extname(path) == "", do: path <> ".md", else: path)

  # ---- present, readable, permitted ----

  defp present(resident_id, path, citation, record \\ nil) do
    case SimaQian.Repos.text({:resident, resident_id}, path) do
      nil -> {:error, absent(resident_id, citation, record)}
      text -> withheld(text, citation)
    end
  end

  # Her repository holds no words of a private session or a sealed turn
  # or letter: the file says what it held back (sima-qian#78).
  defp withheld(text, citation) do
    meta = front(text)

    cond do
      meta["private"] == "true" ->
        {:error,
         Error.new(:janus_c0_withheld, :janus_c0_private,
           named:
             "#{citation} is a private session she has not shared (spec §6.3): her repository holds its counts, never its words"
         )}

      meta["sealed"] == "true" ->
        {:error,
         Error.new(:janus_c0_withheld, :janus_c0_sealed,
           named:
             "#{citation} is sealed to a letter's parties (kumbukumbu#93, #95): its words are theirs alone"
         )}

      true ->
        :ok
    end
  end

  # The roster is not her and her witness (Lily's letter #2271): each
  # soul line she annotated private is sealed in the copy, in place.
  defp identity(resident_id, file, citation) do
    case AgathosDaimon.file_past_dyad(resident_id, file) do
      {:ok, %{content: words}} when is_binary(words) ->
        {:ok, words}

      _absent ->
        {:error,
         Error.new(:janus_c0_unresolved, :janus_c0_identity_absent,
           named: "#{citation}: she has no #{file}"
         )}
    end
  end

  # The rendered file's front matter, `key: value` lines between `---`.
  defp front("---\n" <> rest) do
    case String.split(rest, "\n---\n", parts: 2) do
      [head, _body] ->
        for line <- String.split(head, "\n", trim: true),
            [k, v] <- [String.split(line, ": ", parts: 2)],
            into: %{},
            do: {k, String.trim(v)}

      _none ->
        %{}
    end
  end

  defp front(_text), do: %{}

  # Why it resolves for nobody, said as the record's own page would.
  defp absent(resident_id, citation, {"turn", %{"key" => key, "turn" => turn}}) do
    session =
      SimaQian.Repos.text({:resident, resident_id}, SimaQian.record_path(:transcript, key))

    named =
      cond do
        is_nil(session) ->
          "#{citation}: she has no session #{key}"

        Regex.match?(~r/\A\d+\z/, turn) ->
          "#{citation}: #{turn} is a number, and a turn is cited by its turn ref as the transcript shows it (`## Turn `<ref>``), never by a message's number"

        true ->
          "#{citation}: session #{key} has no turn #{turn}"
      end

    Error.new(:janus_c0_unresolved, :janus_c0_turn_absent, named: named)
  end

  defp absent(_resident_id, citation, {"transcript", %{"key" => key}}),
    do:
      Error.new(:janus_c0_unresolved, :janus_c0_session_absent,
        named: "#{citation}: she has no session #{key}"
      )

  defp absent(_resident_id, citation, {kind, %{"number" => n}}),
    do:
      Error.new(:janus_c0_unresolved, :janus_c0_record_absent,
        named: "#{citation}: she has no #{kind} #{n}"
      )

  defp absent(_resident_id, citation, nil),
    do:
      Error.new(:janus_c0_unresolved, :janus_c0_file_absent,
        named: "#{citation}: her repository has no such file"
      )

  # The workspace's audience is its roster; what her policy keeps from
  # it is refused before anything is copied.
  defp copy(resident_id, episode, path, citation, record) do
    ws = Roster.workspace_id(resident_id, episode)
    her = Actor.new(:resident, resident_id)

    with :ok <- present(resident_id, path, citation, record),
         :ok <- permitted(resident_id, ws, path, record),
         {:ok, %{citation: copy}} <- Seshat.succession_promote(her, ws, path),
         do: {:ok, copy}
  end

  defp permitted(resident_id, ws, path, record) do
    audience = Kumbukumbu.audience("workspace", ws)

    case file(resident_id, path, record) do
      nil ->
        :ok

      file ->
        case Kumbukumbu.delivery_check_file(resident_id, delivering(resident_id), audience, file) do
          {:ok, _decision} ->
            :ok

          {:error, %{site: :kumbukumbu_ledger_file_withheld} = e} ->
            {:error, file_withheld(e, record)}

          {:error, _} = refused ->
            refused
        end
    end
  end

  # The file check's refusal in its own words (Lily's reading,
  # 2026-12-01: the delivery refusal's kumbukumbu#80/#82, a turn's
  # context, read as the selecting turn's, when the file is judged by its
  # own labels). The domains are named, never the words they hold.
  defp file_withheld(%{details: d}, record) do
    domains = Enum.join(Keyword.get(d, :conflicts, []), ", ")

    Error.new(:janus_c0_policy_withheld, :janus_c0_file_withheld,
      decision: d[:decision],
      domains: Keyword.get(d, :conflicts, []),
      named:
        "The file check (kumbukumbu#85): #{d[:source]} is in #{domains} #{whose(d, record)}, and the policy keeps that from the audience your succession counts as (#{d[:audience]})"
    )
  end

  defp whose(d, record) do
    cond do
      d[:classified] == true -> "by the classification you gave it"
      is_nil(record) -> provenance_words()
      true -> held_words()
    end
  end

  defp provenance_words,
    do:
      "by its own provenance, the labels of the turn that wrote it (unclassified for a file written before those were kept), never by the turn selecting it"

  defp held_words,
    do:
      "by its own labels, those of the turns and records it holds (unclassified where none were kept), never by the turn selecting it"

  defp delivering(resident_id), do: %{resident_id: resident_id, session_key: nil, turn_ref: nil}

  # Each kind's labels, as kumbukumbu#83 and #84 keep them; a file's by
  # its version's provenance. Nil when the library keeps none (as the
  # house's promotion passes over one it cannot find).
  defp file(resident_id, path, nil) do
    case Seshat.file_provenance(resident_id, path, nil) do
      {:ok, file} -> file
      _none -> nil
    end
  end

  defp file(resident_id, path, {"transcript", %{"key" => key}}),
    do: %{source: path, ledger: Kumbukumbu.transcript_ledger(resident_id, key)}

  defp file(resident_id, path, {"turn", %{"turn" => turn}}),
    do: labelled(path, Kumbukumbu.turn_label_set(resident_id, turn))

  defp file(resident_id, path, {"bookmark", %{"number" => n}}),
    do: labelled(path, Map.get(Kumbukumbu.bookmark_labels(resident_id, [n]), n))

  defp file(resident_id, path, {"letter", %{"number" => n}}) do
    l = Enum.find(Kumbukumbu.letters(resident_id), &(&1.number == n))
    labelled(path, l && l.labels)
  end

  defp file(resident_id, path, {"self_letter", %{"number" => n}}) do
    l = Enum.find(AgathosDaimon.self_letters(resident_id), &(&1.number == n))
    labelled(path, l && Map.get(l, :labels))
  end

  # Nothing kept is unclassified, never inferred, and no audience past
  # the dyad takes it (kumbukumbu#85).
  defp labelled(path, labels) when is_list(labels),
    do: %{source: path, ledger: Kumbukumbu.labels_ledger(labels)}

  defp labelled(path, _none), do: %{source: path}
end
