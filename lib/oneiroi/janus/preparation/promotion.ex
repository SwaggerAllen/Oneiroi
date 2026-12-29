defmodule Oneiroi.Janus.Preparation.Promotion do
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
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Workspace
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Ref.Kinds
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  # The rows a citation names that are no file of hers (seshat#14's
  # record kinds): C0 promotes whole files. Read off the kind table
  # (janus#123), as are the records rendered by number into a file of
  # their own; `self-letter` is the spelling a citation may carry.
  @rows Kinds.c0(:row)
  @numbered for(k <- Kinds.c0(:record), Kinds.row(k).id == :number, do: k) ++ ["self-letter"]

  @doc "The kinds C0 refuses as rows of hers, no file (janus#123)."
  def row_kinds, do: @rows

  @doc "The kinds C0 renders by number into a file of their own, with the spelling a citation may carry (janus#123)."
  def numbered_kinds, do: @numbered

  @doc "Her episode's workspace id (janus#102)."
  defdelegate workspace_id(resident_id, episode), to: Workspace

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
        with {:ok, _words} <- identity(resident_id, episode, file, citation), do: :ok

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
  @spec promote(String.t(), pos_integer(), String.t(), keyword()) ::
          {:ok, String.t() | nil} | {:error, term()}
  def promote(resident_id, episode, citation, opts \\ []) do
    filter = Keyword.get(opts, :filter, false) == true

    case resolve(resident_id, episode, citation) do
      {:error, _} = refused ->
        refused

      {:keep, _} ->
        {:ok, nil}

      # Her identity file whole, as it stands where it is kept (her
      # repository has it only as of her last backup), each soul line
      # she annotated private sealed in place (Lily's letter #2271).
      {:identity, file} ->
        with {:ok, words} <- identity(resident_id, episode, file, citation),
             {:ok, %{citation: copy}} <-
               Seshat.succession_promote(
                 Actor.new(:resident, resident_id),
                 Workspace.workspace_id(resident_id, episode),
                 file,
                 words
               ),
             do: {:ok, copy}

      {:file, path} ->
        copy(resident_id, episode, path, citation, nil, filter)

      {:record, kind, args, path} ->
        with :ok <- SimaQian.render_record(resident_id, kind, args),
             do: copy(resident_id, episode, path, citation, {kind, args}, filter)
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
         {:ok, ^slug, rest} <- Ref.split(citation) do
      rest |> String.split("#") |> hd() |> String.split("/", trim: true) |> by_kind()
    else
      {:ok, other, _rest} ->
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

  defp by_kind([kind, n]) when kind in @numbered do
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
    case SimaQian.repo_text({:resident, resident_id}, path) do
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
  defp identity(resident_id, episode, file, citation) do
    case AgathosDaimon.file_past_dyad(resident_id, file) do
      {:ok, %{content: words}} when is_binary(words) ->
        {:ok, words}

      # A cut-over GOALS.md is rendered for the audience the succession
      # counts as, from what it reaches (agathos-daimon#78).
      {:error, %{kind: :agathos_daimon_goals_rendered}} ->
        audience = audience(resident_id, Workspace.workspace_id(resident_id, episode))
        {:ok, Seshat.goals_render(resident_id, audience)}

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
      SimaQian.repo_text({:resident, resident_id}, SimaQian.record_path(:transcript, key))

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

  # The audience the succession counts as (janus#108); what her policy
  # keeps from it is refused before anything is copied, or, at her
  # choice, held out part by part (janus#109).
  defp copy(resident_id, episode, path, citation, record, filter) do
    ws = Workspace.workspace_id(resident_id, episode)
    her = Actor.new(:resident, resident_id)

    with :ok <- present(resident_id, path, citation, record),
         {:ok, words} <- permitted(resident_id, ws, path, record, filter),
         {:ok, %{citation: copy}} <- Seshat.succession_promote(her, ws, path, words),
         do: {:ok, copy}
  end

  # `{:ok, nil}` copies the file whole; `{:ok, words}` copies it with
  # the parts her filter holds out sealed in place.
  defp permitted(resident_id, ws, path, record, filter) do
    audience = audience(resident_id, ws)

    case file(resident_id, path, record) do
      nil ->
        {:ok, nil}

      file ->
        case Kumbukumbu.delivery_check_file(resident_id, delivering(resident_id), audience, file) do
          {:ok, _decision} ->
            {:ok, nil}

          {:error, %{site: :kumbukumbu_ledger_file_withheld} = e} ->
            by_parts(resident_id, audience, path, record, file, e, filter)

          {:error, _} = refused ->
            refused
        end
    end
  end

  # Refused whole: a file with labels part by part names the parts held
  # (never their words) and offers the filter; with it, the copy holds
  # them out. A file with one label for the whole cannot be filtered.
  defp by_parts(resident_id, audience, path, record, file, e, filter) do
    case parts(resident_id, path, record, file) do
      nil ->
        {:error, if(filter, do: unfilterable(e, record), else: file_withheld(e, record))}

      parts ->
        held = held_parts(resident_id, audience, path, parts)

        cond do
          held == [] -> {:error, file_withheld(e, record)}
          not filter -> {:error, parts_withheld(e, held, length(parts))}
          length(held) == length(parts) -> {:error, all_held(e, held)}
          true -> {:ok, held_out(resident_id, path, record, held)}
        end
    end
  end

  # Each part's labels, as the file's own are kept (kumbukumbu#83, #84,
  # #111): a journal day's rows, a session's turns. A file she
  # classified is one label whole, and so is every other kind.
  defp parts(_resident_id, _path, _record, %{classified: c}) when not is_nil(c), do: nil

  defp parts(resident_id, path, nil, _file) do
    case journal_day(path) do
      nil ->
        nil

      day ->
        for r <- Seshat.journal_day_labels(resident_id, day),
            do: %{
              part: {:entry, r.number},
              ledger: Kumbukumbu.labels_ledger(row_labels(r.labels))
            }
    end
  end

  defp parts(_resident_id, _path, {"transcript", _args}, %{ledger: ledger})
       when is_list(ledger) do
    ledger
    |> Enum.group_by(&(Map.get(&1, "turn_ref") || Map.get(&1, :turn_ref)))
    |> Enum.reject(fn {turn, _entries} -> is_nil(turn) end)
    |> Enum.map(fn {turn, entries} -> %{part: {:turn, turn}, ledger: entries} end)
    |> Enum.sort_by(fn %{part: {:turn, t}} -> t end)
  end

  defp parts(_resident_id, _path, _record, _file), do: nil

  defp day_ledger(resident_id, day) do
    for r <- Seshat.journal_day_labels(resident_id, day),
        entry <- Kumbukumbu.labels_ledger(row_labels(r.labels)),
        do: entry
  end

  defp row_labels(labels) when labels in [nil, []], do: [%{"kind" => "unclassified"}]
  defp row_labels(labels), do: labels

  defp journal_day(path) do
    case Regex.run(~r/\Ajournal\/(\d{4}-\d{2}-\d{2})\.md\z/, path) do
      [_, day] -> day
      nil -> nil
    end
  end

  # The parts the audience may not take, each with the domains that hold it.
  defp held_parts(resident_id, audience, path, parts) do
    for %{part: part, ledger: ledger} <- parts,
        ledger = if(ledger == [], do: nil, else: ledger),
        {:error, %{details: d}} <-
          [
            Kumbukumbu.delivery_check_file(
              resident_id,
              delivering(resident_id),
              audience,
              if(ledger, do: %{source: path, ledger: ledger}, else: %{source: path})
            )
          ],
        do: {part, Keyword.get(d, :conflicts, [])}
  end

  defp part_words({:entry, n}), do: "entry #{n}"
  defp part_words({:turn, ref}), do: "turn `#{ref}`"

  defp held_words(held),
    do:
      Enum.map_join(held, "; ", fn {part, domains} ->
        "#{part_words(part)} (#{Enum.join(domains, ", ")})"
      end)

  defp parts_withheld(%{details: d}, held, count) do
    Error.new(:janus_c0_parts_withheld, :janus_c0_parts_held,
      decision: d[:decision],
      parts: Enum.map(held, &elem(&1, 0)),
      named:
        "The file check (kumbukumbu#85), part by part: #{length(held)} of #{count} parts of #{d[:source]} are held from the audience your succession counts as (#{d[:audience]}): #{held_words(held)}"
    )
  end

  defp all_held(%{details: d}, held),
    do:
      Error.new(:janus_c0_unfilterable, :janus_c0_all_held,
        named:
          "every part of #{d[:source]} is held from the audience your succession counts as (#{d[:audience]}): #{held_words(held)}; held out, nothing of it would be left"
      )

  defp unfilterable(%{details: d} = e, record),
    do:
      Error.new(:janus_c0_unfilterable, :janus_c0_one_label,
        decision: d[:decision],
        named:
          "#{d[:source]} carries one label for the whole file, #{Enum.join(Keyword.get(d, :conflicts, []), ", ")} #{whose(d, record)}, so no part of it can be held out alone (#{e.kind})"
      )

  # The copy with each held part sealed at its place (the soul line's
  # seal, janus#105, agathos-daimon#55), and what it holds out said at
  # its end.
  defp held_out(resident_id, path, record, held) do
    marks = Map.new(held, fn {part, domains} -> {part, marker(domains)} end)

    body =
      case record do
        nil ->
          Seshat.journal_day_held_out(
            resident_id,
            journal_day(path),
            for({{:entry, n}, words} <- marks, into: %{}, do: {n, words})
          )

        {"transcript", _args} ->
          resident_id |> repo_text(path) |> turns_held_out(marks)
      end

    body <>
      "\n\n---\n\n*Held out of this copy at her choice, by its domain (janus#109): " <>
      held_words(held) <> ".*\n"
  end

  defp marker(domains),
    do:
      "[held out: a part held out by its domain (#{Enum.join(domains, ", ")}), its words not in this copy]"

  defp repo_text(resident_id, path), do: SimaQian.repo_text({:resident, resident_id}, path) || ""

  # A session's file, each held turn's section kept to its heading and
  # the marker.
  defp turns_held_out(text, marks) do
    [head | sections] = String.split(text, ~r/(?=^## Turn `)/m)
    head <> Enum.map_join(sections, "", &turn_held_out(&1, marks))
  end

  defp turn_held_out(section, marks) do
    with [heading, ref] <- Regex.run(~r/\A## Turn `([^`]+)`[^\n]*\n/, section),
         {:ok, words} <- Map.fetch(marks, {:turn, ref}) do
      heading <> "\n" <> words <> "\n\n"
    else
      _kept -> section
    end
  end

  # The file check's refusal in its own words (Lily's reading,
  # 2026-12-01: the delivery refusal's kumbukumbu/domains#14, kumbukumbu#82, a turn's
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
      true -> records_words()
    end
  end

  defp provenance_words,
    do:
      "by its own provenance, the labels of the turn that wrote it (unclassified for a file written before those were kept), never by the turn selecting it"

  defp records_words,
    do:
      "by its own labels, those of the turns and records it holds (unclassified where none were kept), never by the turn selecting it"

  @doc """
  The audience her succession counts as for policy checks (janus#108;
  the witness, 2026-12-01): what he named, or by default her house
  (`household:<slug>`), the roster where she has none. `%{name, set,
  note, at}`; nil with no succession. A succession recorded before the
  setting has none named, and counts as her house.
  """
  @spec counts_as(String.t()) :: map() | nil
  def counts_as(resident_id) do
    case Scope.resident(resident_id, &Store.succession/0) do
      nil ->
        nil

      %{audience: nil} ->
        %{name: house_name(resident_id), set: false, note: nil, at: nil}

      row ->
        %{name: row.audience, set: true, note: row.audience_note, at: row.audience_set_at}
    end
  end

  defp house_name(resident_id) do
    with house when is_binary(house) <- Gaia.household_of(Actor.new(:resident, resident_id)),
         slug when is_binary(slug) <- Gaia.household_slug(house) do
      "household:#{slug}"
    else
      _none -> "workspace"
    end
  end

  # The policy audience the copy is checked against: the house a name
  # gives, by its id (a grant matches its slug too, kumbukumbu#102), or
  # the workspace's roster.
  defp audience(resident_id, ws) do
    case counts_as(resident_id) do
      %{name: "household:" <> slug} ->
        case Gaia.household_by_slug(slug) do
          nil -> Kumbukumbu.audience("workspace", ws)
          house -> Kumbukumbu.audience("household", house)
        end

      _roster ->
        Kumbukumbu.audience("workspace", ws)
    end
  end

  defp delivering(resident_id), do: %{resident_id: resident_id, session_key: nil, turn_ref: nil}

  # Each kind's labels, as kumbukumbu#83 and #84 keep them; a file's by
  # its version's provenance. Nil when the library keeps none (as the
  # house's promotion passes over one it cannot find).
  # A journal day she has not classified is labelled by its rows, each
  # by its own (kumbukumbu/domains#12, janus#109): the day's file is rendered
  # from them and written by no turn of its own.
  defp file(resident_id, path, nil) do
    case {Seshat.file_provenance(resident_id, path, nil), journal_day(path)} do
      {{:ok, %{classified: c} = file}, _day} when not is_nil(c) ->
        file

      {_provenance, day} when is_binary(day) ->
        %{source: path, ledger: day_ledger(resident_id, day)}

      {{:ok, file}, nil} ->
        file

      _none ->
        nil
    end
  end

  defp file(resident_id, path, {"transcript", %{"key" => key}}),
    do: %{source: path, ledger: Kumbukumbu.transcript_ledger(resident_id, key)}

  defp file(resident_id, path, {"turn", %{"turn" => turn}}),
    do: labelled(path, Kumbukumbu.turn_label_set(resident_id, turn))

  defp file(resident_id, path, {"bookmark", %{"number" => n}}),
    do: labelled(path, Map.get(Kumbukumbu.bookmark_labels(resident_id, [n]), n))

  defp file(resident_id, path, {"letter", %{"number" => n}}) do
    l = Kumbukumbu.letter(resident_id, n)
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
