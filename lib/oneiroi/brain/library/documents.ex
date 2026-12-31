defmodule Oneiroi.Brain.Library.Documents do
  @moduledoc """
  Her documents, keepsakes and journal written: each write, move,
  classification and publish, and the scenes (seshat).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Bookmarks
  alias Oneiroi.Brain.Library.DayPage
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit

  # How many of her publications a page of document_published shows.
  @published_page 50

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "document_write",
        "Write a file into your library; the path says the kind (#{Enum.join(Seshat.kinds_writable(), ", ")}), as <kind>/<name>.md, or <name>.md alone at your root: a root document, yours or your witness's to write and rewrite (seshat#44), REACTIONS.md, the reacts' vocabulary, among them; it becomes a keepsake, never changed after, only when one of you registers it with keepsake_register. A writing piece carries status: draft, review or final in its frontmatter. Marked status: review in its frontmatter, a document of #{Enum.map_join(Enum.filter(Seshat.kinds_all(), &Seshat.kind_approvable?/1), " or ", & &1.kind)} kind waits on your witness to approve or decline, on his waiting list (seshat#49). Cite with <your slug>:<kind>/<id>, a keepsake as <your slug>:keepsake/<name>. " <>
          Toolkit.citable_from_sentence() <>
          " Writing a plugin step's state file under work/, give base: the commit you read it at; a newer commit there refuses the write (sunna/queue#39). If this call times out or its answer says the result isn't known, it may still have landed. Sending exactly the same call again is safe. That holds while nothing else has changed the file. If something may have, or you mean to send something different, read it first.",
        %{
          path: %{type: "string"},
          content: %{type: "string"},
          from: Toolkit.citable_from_param(),
          base: %{type: "string"}
        },
        [:path],
        kind: :write,
        constraints: [%{exactly_one: ~w(content from)}]
      ),
      spec(
        "document_edit",
        "Change a file of your library in place (brain#120): each edit replaces old, a run of its current words that occurs exactly once (copy it exactly, with enough around it to be unique), with new (empty deletes it). The edits apply in order, all or none, and the file is written as document_write writes it, with the same provenance. Use it for any change smaller than the whole: a section revised, a line fixed, review feedback folded in. Writing the whole file again with document_write is for a new file or a full rewrite. If this call times out or its answer says the result isn't known, it may still have landed. Sending exactly the same call again is safe. That holds while nothing else has changed the file. If something may have, or you mean to send something different, read it first.",
        %{
          path: %{type: "string"},
          edits: %{
            type: "array",
            items: %{
              type: "object",
              properties: %{old: %{type: "string"}, new: %{type: "string"}},
              required: ["old", "new"]
            }
          }
        },
        [:path, :edits],
        kind: :write,
        coerce: %{"edits" => :wrap}
      ),
      spec(
        "document_publish",
        "Publish a draft of a file of yours to your household (seshat/library#20): the file at one commit becomes readable by your housemates, who cite it as <your slug>:<path>; a later draft stays yours until you publish it too. commit names the draft (seven characters or more of a commit from its history; none, its latest), and while the file is published only a draft after the one published can be. A markdown file gets the publication in its front matter (published: its commit, when, by whom), written by the platform as a commit of its own that is no new draft. note says why. document_unpublish takes it back; list with kind published shows what is published.",
        %{path: %{type: "string"}, commit: %{type: "string"}, note: %{type: "string"}},
        [:path],
        kind: :write,
        audience: :house
      ),
      spec(
        "document_unpublish",
        "Take a published file of yours back from your household (seshat/library#21): none of its published commits is your housemates' to read any more, their citations of it read as not published, and its published: front matter is removed. House copies a promotion made stay in the house; household_unpromote marks one no longer current. Publishing it again later works as before. note says why.",
        %{path: %{type: "string"}, note: %{type: "string"}},
        [:path],
        kind: :write
      ),
      spec(
        "document_published",
        "Your files published to your household now (seshat/library#22), newest publication first: each path, the commit public, when, by whom (you, or your witness for his own folder) and why. from pages on, as the answer says.",
        %{from: %{type: "integer", minimum: 0}},
        [],
        kind: :read
      ),
      spec(
        "document_remove",
        "Remove a scratch document (scratch/<name>.md) when its work is done: the file leaves your library and the removal is recorded with you as its actor. Only scratch is removable by you; human/ is your witness's, and every other kind is kept.",
        %{path: %{type: "string"}},
        [:path],
        kind: :write
      ),
      spec(
        "document_move",
        "Move a document of your library from one path to another, and so from one kind to another when the folders differ, its words unchanged: a wiki page to the root as a keepsake (pocket-andrew.md), a scratch pad into design/. The move is recorded with you as its actor, a citation of the old path follows it, and nothing is overwritten. Mail, feeds, correspondence, the journal and the originals stay where their systems put them, and human/ is your witness's.",
        %{from: %{type: "string"}, to: %{type: "string"}},
        [:from, :to],
        kind: :write
      ),
      spec(
        "document_classify",
        "Say which domain a document of yours is in: a part of someone's life, as a slug (recovery, business, family), or none for the common room; whose: the witness's life or yours (mine), the witness's by default. A promotion, a publish or a copy of the file to the house is decided by its domain alone (kumbukumbu#85): yours when you have classified it, else the union of what the turn that wrote it held (the common room for one no turn of yours wrote: your witness's, the platform's, an adopted file; a journal day is its rows'), else unclassified, which no audience past you and your witness takes. Classify an older file as you touch it, and correct one born in a restricted room whose words are not. note says why, in your words; every classification is kept.",
        %{
          path: %{type: "string"},
          domain: %{type: "string"},
          whose: %{type: "string", enum: ["witness", "mine"]},
          note: %{type: "string"}
        },
        [:path, :domain],
        kind: :write
      ),
      spec(
        "keepsake_list",
        "Your keepsakes, the gift-documents kept at your root beside your soul file: each by its name, who put it there and when, and why it mattered in your words once you have said. A keepsake at your root not yet adopted is among document_unadopted.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "document_archive",
        "Archive a document you are done with but must not lose (seshat#45): its words, whole, move to archive/<its path> with who, when and why; a tombstone stays at the old path saying where it went, so citations still resolve; both leave search and ranked recall, and library_read still reads them. Nothing is deleted. why is required.",
        %{path: %{type: "string"}, why: %{type: "string"}},
        [:path, :why],
        kind: :write
      ),
      spec(
        "keepsake_register",
        "Make a file at your root a keepsake (seshat#44): a deliberate act, yours or your witness's. A root file is free to write until then; once registered it is a gift, never edited again (a later version is a keepsake of its own). name is its file name at the root.",
        %{name: %{type: "string"}},
        [:name],
        kind: :write
      ),
      spec(
        "keepsake_note",
        "Say why a keepsake mattered, in your words (up to 1,000 characters): what a pin carries for a bookmark, for a gift that is never edited. Saying it again replaces it; the earlier words stay on the record.",
        %{name: %{type: "string"}, why: %{type: "string"}},
        [:name, :why],
        kind: :write
      ),
      spec(
        "document_adopt",
        "Adopt a file made outside the flow into the library, as it is.",
        %{path: %{type: "string"}},
        [:path],
        kind: :write
      ),
      spec(
        "document_unadopted",
        "Files in your repository the library does not yet hold.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "journal_add",
        "Add a row to your journal for today (or a given ISO day): a plan line for the day, notes and todos as it goes, a wrap line of what actually happened; register, when the row records a correction, praise, an instruction or play. Rows are the record; the day's file is rendered from them. The text has no length limit and is kept whole; your turn's journal section shows an entry over 2,000 characters by its summary (at most 2,000, yours to write) or, without one, by its opening. The same words on the same day are the row already there, so a repeat adds nothing; a todo already done may be added again. If this call times out or its answer says the result isn't known, it may still have landed. Sending exactly the same call again is safe.",
        %{
          kind: %{type: "string", enum: ["plan", "note", "todo", "wrap"]},
          text: %{type: "string"},
          day: %{type: "string"},
          register: %{type: "string", enum: ["correction", "praise", "instruction", "play"]},
          summary: %{type: "string"}
        },
        [:kind, :text],
        kind: :write
      ),
      spec(
        "journal_done",
        "Mark a todo done by its number on its day (today when not given).",
        %{number: %{type: "integer"}, day: %{type: "string"}},
        [:number],
        kind: :write
      ),
      spec(
        "journal_read",
        "Read a day of your journal by its ISO date: the rows and the plan-versus-actuals delta.",
        %{day: %{type: "string"}},
        [:day],
        kind: :read
      ),
      spec(
        "scene_write",
        "Write one scene of a day (seshat#52), in order, one call a scene: its day (ISO), a title, the turns it covers by ref (from_turn, to_turn), its span (from_time, to_time: HH:MM on the day, or ISO instants), and a few lines of what happened in it (summary). Optional: mood, one honest phrase of yours, never inferred; register, whose words the scene is mostly (his, hers, or work); rounds_ran_out, true when your tool rounds ran out on it, which explains a terse scene; people, the persons in the scene by the names you use for them (him too, when you name him), at most 20 names of at most 80 characters each, repeats and blanks dropped: it is who the scene involves, so a later read can find a person's moments across days without re-reading them. The rows are the record and scenes/<day>.md is rendered from them. The day reads as not finished until a call carries final: true: put it on the day's last scene, or call with only day and final: true once the last is written. To correct: scene: <n> with the facts that were wrong (title, turns, times, register, rounds_ran_out, people, given whole), on any day, the old values kept in the history; or with mood, which moves freely on the day you wrote it and after that is marked as a correction. A summary is never overwritten: corrects: <n> with the turns it cites and the corrected lines adds a correction row beside it. Every correction says why in note. An identical scene on the same day is the one already there. If this call times out or its answer says the result isn't known, it may still have landed. Sending exactly the same call again is safe.",
        %{
          day: %{type: "string"},
          title: %{type: "string"},
          from_turn: %{type: "string"},
          to_turn: %{type: "string"},
          from_time: %{type: "string"},
          to_time: %{type: "string"},
          summary: %{type: "string"},
          mood: %{type: "string"},
          register: %{type: "string", enum: ["his", "hers", "work"]},
          rounds_ran_out: %{type: "boolean"},
          people: %{type: "array", items: %{type: "string"}},
          final: %{type: "boolean"},
          scene: %{type: "integer"},
          corrects: %{type: "integer"},
          note: %{type: "string"}
        },
        [:day],
        kind: :write,
        constraints: [
          %{when: {"scene", :any}, all: ~w(note)},
          %{when: {"corrects", :any}, all: ~w(note from_turn to_turn summary)}
        ],
        coerce: %{"rounds_ran_out" => :bool_text}
      )
    ]
  end

  # The keepsakes with their whys (seshat#32).
  @doc "Runs one of its tools for the turn's resident."
  def call("document_" <> _, %{"path" => "nouns/" <> _}, _), do: legacy_portrait()
  def call("document_" <> _, %{"path" => "portraits/" <> _}, _), do: legacy_portrait()
  def call("document_move", %{"from" => "portraits/" <> _}, _), do: legacy_portrait()
  def call("document_move", %{"from" => "nouns/" <> _}, _), do: legacy_portrait()

  def call("document_archive", args, turn) do
    case Seshat.archive(
           turn.resident_id,
           to_string(args["path"] || ""),
           to_string(args["why"] || ""),
           turn.resident
         ) do
      {:ok, %{from: from, to: to}} ->
        "Archived: #{from} is at #{to} now; a tombstone at #{from} says where it went."

      other ->
        outcome(other)
    end
  end

  def call("keepsake_register", args, turn) do
    name = to_string(args["name"] || "")

    with :ok <- Seshat.register_keepsake(turn.resident_id, name, turn.resident),
         do: "Registered: #{name} is a keepsake now, never edited again."
  end

  def call("keepsake_list", _args, turn) do
    case Seshat.keepsakes(turn.resident_id) do
      [] ->
        "No keepsakes yet. A file at your root becomes one when you register it (keepsake_register); until then it is free to write."

      rows ->
        Enum.map_join(rows, "\n", &keepsake_line/1)
    end
  end

  def call("keepsake_note", args, turn) do
    case Seshat.note_keepsake(
           turn.resident_id,
           to_string(args["name"] || ""),
           to_string(args["why"] || ""),
           turn.resident
         ) do
      :ok -> "Noted why #{args["name"]} mattered."
      other -> other
    end
  end

  def call("document_remove", args, turn) do
    path = to_string(args["path"] || "")

    case Seshat.remove(turn.resident_id, path, turn.resident) do
      :ok -> "Removed #{path}."
      other -> outcome(other)
    end
  end

  def call("document_publish", args, turn) do
    case Seshat.publish(
           turn.resident_id,
           to_string(args["path"] || ""),
           blank(args["commit"]),
           args["note"],
           turn.resident
         ) do
      {:ok, p} ->
        "Published #{p.path} at #{String.slice(p.commit, 0, 12)}#{late(p)}: your housemates read it by citation through household_read, as #{own_slug(turn)}:#{p.path}. " <>
          marked_line(p) <>
          "It is not on the household shelf: household_post with path (in your turn) puts a copy there, and from: #{p.path} names this file as its source."

      other ->
        other
    end
  end

  def call("document_unpublish", args, turn) do
    case Seshat.unpublish(
           turn.resident_id,
           to_string(args["path"] || ""),
           args["note"],
           turn.resident
         ) do
      {:ok, u} ->
        "Unpublished #{u.path}#{late(u)}: none of its commits is your housemates' to read now (it was public at #{String.slice(u.commit, 0, 12)}). " <>
          unmarked_line(u) <> copies_line(u)

      other ->
        other
    end
  end

  def call("document_published", args, turn) do
    with {:ok, from} <- offset(args["from"]) do
      {rows, total} = Seshat.published_list(turn.resident_id, from, @published_page)
      published_text(rows, total, from)
    end
  end

  # A copy by reference (seshat#177): resolved and checked before the
  # call reached here (`Oneiroi.Brain.Tools.Copies`), written with its
  # provenance, and answered with what was copied, never its words.
  def call("document_write", %{"copied" => copy} = args, turn) do
    with :ok <- portrait_earned(turn, args["path"]) do
      result =
        Seshat.copy_write(turn.resident_id, to_string(args["path"] || ""), copy, turn.resident)

      written(result, turn)
    end
  end

  def call("document_write", args, turn) do
    with :ok <- portrait_earned(turn, args["path"]) do
      write_document(args, turn)
    end
  end

  # A change in place (brain#120): her current words, each edit's old
  # found exactly once, then written as document_write writes.
  def call("document_edit", args, turn) do
    path = to_string(args["path"] || "")

    with :ok <- portrait_earned(turn, path),
         {:ok, %{document: %{path: real}, content: content}} <-
           Seshat.read(turn.resident_id, path) do
      edits = List.wrap(args["edits"])
      digest = edit_digest(real, edits)

      # An exact repeat of the edit that made the file's latest version,
      # the file still that version, is applied already (seshat/library#8):
      # asked before any old is looked for, so an insertion is not
      # inserted twice.
      if Seshat.edit_applied?(turn.resident_id, real, digest, content),
        do: "#{real}: this edit was already applied; nothing changed.",
        else: apply_edits(turn, real, content, edits, digest)
    end
  end

  def call("document_adopt", args, turn) do
    with :ok <- portrait_earned(turn, args["path"]) do
      case Seshat.adopt(turn.resident_id, to_string(args["path"] || ""), turn.resident) do
        {:ok, %{path: path}} -> "Adopted #{path}."
        other -> other
      end
    end
  end

  # Her classification of her own document (seshat#102, kumbukumbu#85).
  def call("document_classify", args, turn) do
    domain = tagged_domain(args["domain"])

    person =
      if args["whose"] == "mine",
        do: "resident:" <> turn.resident_id,
        else: witness_person(turn.resident_id)

    case Seshat.classify(
           turn.resident_id,
           to_string(args["path"] || ""),
           person,
           domain,
           args["note"],
           turn.resident
         ) do
      {:ok, %{path: path}} -> classified_words(path, domain)
      other -> other
    end
  end

  def call("document_move", args, turn) do
    with :ok <- portrait_earned(turn, args["to"]) do
      move_document(args, turn)
    end
  end

  def call("document_unadopted", _args, turn) do
    case Seshat.unadopted(turn.resident_id) do
      [] -> "Nothing is waiting to be adopted."
      paths -> Enum.join(paths, "\n")
    end
  end

  def call("journal_add", args, turn) do
    case Seshat.journal_add(
           turn.resident_id,
           args["day"],
           to_string(args["kind"] || ""),
           to_string(args["text"] || ""),
           args["register"],
           args["summary"],
           turn.resident,
           Bookmarks.labelled(turn, args["text"])
         ) do
      # The same words on the same day are the row there (seshat/journal#2).
      {:ok, %{day: day, number: n, kind: kind, already: true}} ->
        "Already there as #{kind} #{n} on #{day}; nothing was added."

      # Recorded with the read copy late (seshat/journal#3).
      {:ok, %{day: day, kind: kind, late: true} = added} ->
        "Recorded: " <>
          if(added.number,
            do: "#{kind} #{added.number} of #{day}",
            else: "the #{kind} on #{day}; its number isn't known yet"
          ) <>
          ". The day's file shows it once the library has caught up; don't add it again." <>
          stored(added)

      {:ok, %{day: day, number: n, kind: kind} = added} ->
        "Added #{kind} #{n} to #{day}." <> stored(added)

      other ->
        other
    end
  end

  def call("journal_done", args, turn) do
    day = args["day"] || Oneiroi.Sunna.today(turn.resident_id).day
    Seshat.journal_done(turn.resident_id, day, args["number"], turn.resident)
  end

  def call("journal_read", args, turn) do
    case Seshat.journal_day(turn.resident_id, to_string(args["day"] || "")) do
      nil ->
        "That day was never opened."

      %{entries: entries} = d ->
        {answer, allowed} = DayPage.journal(turn, d.day, entries)
        delta = Seshat.journal_delta(allowed)
        read_journal(turn, d.day, allowed)

        Toolkit.delivery_join([
          answer,
          "\nDelta: #{delta.plan} planned, #{delta.done} of #{delta.todo} todos done, #{delta.wrap} wrap " <>
            if(delta.unwrapped, do: "(planned and not wrapped).", else: "lines.")
        ])
    end
  end

  def call("scene_write", args, turn) do
    case Seshat.scene_write(turn.resident_id, args, turn.resident) do
      {:ok, done} -> scene_written(done)
      other -> other
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("document_write", args, turn),
    do: {"Written #{library_path(args["path"])}. Search will find it shortly.", turn}

  def answered("document_adopt", args, turn),
    do: {"Adopted #{library_path(args["path"])}.", turn}

  # As the real write answers: a new scene numbered after the day's rows
  # and the ones this trial minted; a correction as done.
  def answered("scene_write", args, turn) do
    day = to_string(args["day"] || "")

    cond do
      args["scene"] ->
        {scene_written(%{
           day: day,
           number: args["scene"],
           done: "corrected",
           complete: args["final"] == true
         }), turn}

      args["corrects"] || Enum.any?(~w(title summary from_turn to_turn), &Map.has_key?(args, &1)) ->
        rows =
          case Seshat.scenes(turn.resident_id, day, day) do
            [%{scenes: rows}] -> length(rows)
            _none -> 0
          end

        {n, turn} = mint(turn, {"scene", day}, rows)
        done = if args["corrects"], do: "summary_corrected", else: "written"

        {scene_written(%{
           day: day,
           number: n,
           done: done,
           corrects: args["corrects"],
           complete: args["final"] == true
         }), turn}

      true ->
        {scene_written(%{day: day, number: nil, done: "closed", complete: true}), turn}
    end
  end

  def answered("journal_add", args, turn) do
    day = args["day"] || Oneiroi.Sunna.today(turn.resident_id).day

    entries =
      case Seshat.journal_day(turn.resident_id, to_string(day)) do
        nil -> 0
        %{entries: entries} -> length(entries)
      end

    {n, turn} = mint(turn, {"journal", day}, entries)
    {"Added #{to_string(args["kind"] || "")} #{n} to #{day}.", turn}
  end

  # As the real move answers, the kind read from the new path.
  def answered("document_move", args, turn) do
    from = library_path(args["from"])
    to = library_path(args["to"])

    kind =
      case Seshat.kind_of(to) do
        %{kind: kind} -> kind
        nil -> "unknown"
      end

    {"Moved #{from} to #{to} (#{kind}).", turn}
  end

  def answered("document_classify", args, turn),
    do: {classified_words(library_path(args["path"]), tagged_domain(args["domain"])), turn}

  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp read_journal(turn, day, entries) do
    # Each row as shown, whole, for the memory door's read check (brain#177).
    for e <- entries,
        do:
          Kumbukumbu.note_shown(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "journal/#{day}##{e.number}",
            to_string(e.text),
            0
          )

    for e <- entries,
        do:
          Kumbukumbu.note_read_labelled(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "journal/#{day}/#{e.number}",
            "journal/#{day}",
            Map.get(e, :labels),
            to_string(e.text)
          )
  end

  # What her document_write says (seshat#55 for the lease's two answers).
  defp written({:ok, %{written: false, waiting: lease}}, turn), do: waiting(lease, turn)

  defp written({:ok, %{path: path, took: lease} = written}, _turn) do
    "Your witness's lease on #{path} had gone idle, so your write took it and went in" <>
      if(lease.kept_at,
        do: "; his unsaved draft is kept at #{lease.kept_at}, never lost.",
        else: "; he had no unsaved draft to keep."
      ) <> searchable(written.indexed) <> stored(written)
  end

  # The answer is the file's (seshat/library#6): changed, the same words
  # already there, or not known.
  defp written({:ok, %{path: path, changed: false} = written}, _turn),
    do: "#{path} already says this; nothing changed." <> stored(written)

  defp written({:ok, %{path: path, indexed: indexed} = written}, _turn),
    do: "Written #{path}." <> searchable(indexed) <> stored(written)

  defp written(other, _turn), do: outcome(other)

  # While it is true: the write asked for the index run that search reads.
  defp searchable(true), do: " Search will find it shortly."
  defp searchable(_not_asked), do: ""

  @doc """
  A document action's answer when its files' outcome is not "done" or
  "not done" (seshat/library#6): the write may still land, or whether
  anything changed is not known. Never "Not done:", which says nothing
  was done (brain#10). Any other answer passes through.
  """
  def outcome({:error, %{kind: :seshat_write_may_land, details: details}}) do
    paths = Keyword.get(details, :paths, [])

    again =
      if Keyword.get(details, :retry) == :write,
        do: " Sending the same call again is safe.",
        else: " Read it before trying again."

    "#{named(paths)} had not changed when I checked, but the write may still land." <> again
  end

  def outcome({:error, %{kind: :seshat_write_unknown, details: details}}),
    do:
      "It isn't known whether #{named(Keyword.get(details, :paths, []))} changed. Read it before trying again."

  def outcome(other), do: other

  defp named([path]), do: path
  defp named(paths), do: Enum.join(paths, ", ")

  # Her write on a path her witness holds an edit lease on (seshat#55):
  # nothing written, the wait recorded, and when to write again.
  defp waiting(lease, turn) do
    zone = AgathosDaimon.local_zone(turn.resident_id)

    "Not written yet: your witness is editing #{lease.path} (his edit lease, last renewed #{AgathosDaimon.local_stamp(zone, lease.renewed_at)}). " <>
      "Your wait is recorded and he can see it. If he releases the lease, or once it has been idle until #{AgathosDaimon.local_stamp(zone, lease.takeable_at)}, " <>
      "write again: a write of yours on an idle lease takes it and goes in, his unsaved draft kept for him. Nothing you meant to write is held for you, so keep your words for that write."
  end

  # Recorded with the read copy late (seshat/journal#3), a new row's
  # number may not be known yet; the answer says so, and that it is recorded.
  defp scene_written(%{late: true} = done),
    do:
      "Recorded: " <>
        scene_written(%{done | late: false, number: done.number || "(number not known yet)"})

  defp scene_written(%{day: day} = done) do
    file = "scenes/#{day}.md"

    what =
      case done.done do
        "written" ->
          "Wrote scene #{done.number} of #{day} into #{file}."

        "corrected" ->
          "Corrected scene #{done.number} of #{day}#{if Map.get(done, :mood_correction), do: " (the mood marked as a correction, its day past)", else: ""}; the old values stay in the history."

        "unchanged" ->
          "Scene #{done.number} of #{day} already says that; nothing moved."

        "already" ->
          "Scene #{done.number} of #{day} is already there, as written; nothing was added."

        "summary_corrected" ->
          "Added row #{done.number} of #{day}, correcting scene #{done.corrects}'s lines; its own stay as written."

        "closed" ->
          "Closed #{day}."
      end

    if(done.complete,
      do: what <> " The day is finished.",
      else: what <> " The day reads as not finished until a call carries final: true."
    ) <> stored(done)
  end

  defp keepsake_line(r) do
    who =
      case r.written_by_kind do
        "resident" -> "by you"
        "witness" -> "by your witness"
        nil -> "by the import"
        other -> "by the #{other}"
      end

    how = if r.origin == "adopted", do: "adopted", else: "written"
    day = r.registered_at && local_day(r.registered_at)
    why = r.note || "not yet said (keepsake_note says it)"
    "#{r.path}#{r.title && " (#{r.title})"}: #{how} #{who} on #{day}. Why: #{why}"
  end

  defp edited(_content, []), do: not_done() <> "give at least one edit: {old, new}."

  defp edited(content, edits) do
    edits
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, content}, fn {e, i}, {:ok, text} -> one_edit(text, e, i) end)
  end

  defp one_edit(text, e, i) do
    old = to_string(e["old"] || "")
    new = to_string(e["new"] || "")

    case if(old == "", do: 0, else: length(String.split(text, old)) - 1) do
      1 ->
        {:cont, {:ok, String.replace(text, old, new, global: false)}}

      0 ->
        {:halt,
         not_done() <>
           "edit #{i}'s old is not in the file as it stands (copy it exactly from a fresh read); nothing was changed."}

      n ->
        {:halt,
         not_done() <>
           "edit #{i}'s old occurs #{n} times; give more of the words around it so it is one. Nothing was changed."}
    end
  end

  defp write_document(args, turn, opts \\ []) do
    result =
      Seshat.write(
        turn.resident_id,
        to_string(args["path"] || ""),
        to_string(args["content"] || ""),
        turn.resident,
        [provenance: provenance(turn, args["content"]), base: args["base"]] ++ opts
      )

    case result do
      {:ok, %{path: path, changed: true}} ->
        Toolkit.uses_output(turn, "document", path, args["content"], written(result, turn))

      other ->
        written(other, turn)
    end
  end

  # The writing turn and its labels as a kept ledger (seshat#100,
  # kumbukumbu#112): the words take their writing turn's domain and what
  # they cite, never the whole context that wrote them. A trial writes
  # nothing.
  defp provenance(%{mode: :trial}, _content), do: nil

  defp provenance(turn, content) do
    case Bookmarks.labelled(turn, content) do
      nil ->
        nil

      %{labels: labels} = l ->
        %{
          session_key: l.session_key,
          turn_ref: l.turn_ref,
          ledger: Kumbukumbu.labels_ledger(labels)
        }
    end
  end

  defp move_document(args, turn) do
    case Seshat.move(
           turn.resident_id,
           to_string(args["from"] || ""),
           to_string(args["to"] || ""),
           turn.resident
         ) do
      {:ok, %{from: from, to: to, kind: kind}} -> "Moved #{from} to #{to} (#{kind})."
      other -> outcome(other)
    end
  end

  defp apply_edits(turn, path, content, edits, digest) do
    with {:ok, changed} <- edited(content, edits),
         do: write_document(%{"path" => path, "content" => changed}, turn, edit: digest)
  end

  # The edit request's digest (seshat/library#8): the path and each
  # edit's old and new, in order.
  defp edit_digest(path, edits) do
    pairs = for e <- edits, do: {to_string(e["old"] || ""), to_string(e["new"] || "")}
    :sha256 |> :crypto.hash(:erlang.term_to_binary({path, pairs})) |> Base.encode16(case: :lower)
  end

  defp legacy_portrait, do: not_done() <> "Record a person with noun_record."
  defp portrait_earned(_, "portraits/" <> _), do: legacy_portrait()
  defp portrait_earned(_, "nouns/" <> _), do: legacy_portrait()
  defp portrait_earned(_, _), do: :ok

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)

  defp late(%{recorded_late: true}), do: " (recorded; the read copy was still catching up)"
  defp late(_p), do: ""

  defp marked_line(%{marked: :written}),
    do: "Its front matter now says so (published:), in a commit of its own that is no new draft. "

  defp marked_line(%{marked: :not_markdown}),
    do: "It is not a markdown file, so the publication is kept in your records alone. "

  defp marked_line(%{marked: :not_written}),
    do: "Its front matter could not be written yet; the publication stands all the same. "

  defp marked_line(_p), do: ""

  defp unmarked_line(%{marked: :written}), do: "Its published: front matter is removed. "

  defp unmarked_line(%{marked: :not_written}),
    do: "Its published: front matter could not be removed yet; it no longer counts. "

  defp unmarked_line(_u), do: ""

  defp copies_line(%{copies: [_ | _] = copies}),
    do:
      "Your house copies stay in the house, a separate act: #{Enum.join(copies, ", ")}; household_unpromote marks one no longer current."

  defp copies_line(_u), do: "You have no house copy of it."

  defp published_text([], 0, _from),
    do: "Nothing of yours is published. document_publish publishes a draft to your household."

  defp published_text([], total, from),
    do: "Nothing past #{from}: #{total} published in all."

  defp published_text(rows, total, from) do
    lines =
      Enum.map_join(rows, "\n", fn r ->
        note = if r.note in [nil, "", "published"], do: "", else: " · #{r.note}"

        "- #{r.path} @ #{String.slice(r.commit, 0, 12)} · #{Calendar.strftime(r.at, "%Y-%m-%d %H:%M")} UTC · #{r.by}#{note}"
      end)

    shown = from + length(rows)
    more = if shown < total, do: "\nMore: list with kind published and from: #{shown}.", else: ""
    "Published (#{from + 1} to #{shown} of #{total}), newest first:\n" <> lines <> more
  end
end
