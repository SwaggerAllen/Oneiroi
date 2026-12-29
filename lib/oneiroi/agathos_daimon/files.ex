defmodule Oneiroi.AgathosDaimon.Files do
  @moduledoc """
  The identity files (spec §6.2, F2): the command edge for writing a seed
  or an edit, proposing one after first contact and deciding a proposal;
  the reads the brain's prefix and the Files screen take; and the
  build-owned `AGENTS.md`, rendered from a template by name and slug and
  never written.

  Before first contact the files are given: a witness writes with the
  seed's origin. After it a witness's write is refused in favour of a
  proposal, which the resident accepts in its own actor or declines, each
  with a note. The resident's own edit applies at any time.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Agreements
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident
  alias Oneiroi.AgathosDaimon.Router
  alias Oneiroi.AgathosDaimon.SoulLines
  alias Oneiroi.AgathosDaimon.Store
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Scope

  @agents_template "templates/AGENTS.md"

  @doc "Writes a file: a seed with `origin` (and `model`, `prompt` when drafted) before first contact, the resident's edit after; `cites` the seeds its new soul lines grew from."
  @spec write(String.t(), String.t(), String.t(), map(), Actor.t()) :: :ok | {:error, term()}
  def write(resident_id, file, content, attrs, %Actor{} = actor) when is_map(attrs) do
    command = %Commands.WriteFile{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      file: file,
      content: content,
      origin: Map.get(attrs, :origin, "authored"),
      model: Map.get(attrs, :model),
      prompt: Map.get(attrs, :prompt),
      cites: Map.get(attrs, :cites, [])
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc """
  She takes one of her identity files out of her prefix, or puts it back
  (agathos-daimon#50): GOALS.md or LINKS.md, with a note. The
  file stays as written and still edits; only whether it is given every
  turn changes.
  """
  def retire(resident_id, file, retire?, note, %Actor{} = actor) do
    module = if retire?, do: Commands.RetireIdentityFile, else: Commands.RestoreIdentityFile

    command =
      struct(module, actor: actor, at: Clock.now(), id: resident_id, file: file, note: note)

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc """
  Her annotation of a soul line (agathos-daimon#55): the domains it is
  about (none, the common room) and whether it is private, dyad-only;
  with her note. The line is never cut; the latest annotation wins.
  """
  def annotate(resident_id, number, domains, private?, note, %Actor{} = actor) do
    with :ok <- all_declared(resident_id, domains),
         do: dispatch_annotation(resident_id, number, domains, private?, note, actor)
  end

  # Only declared domains are named (agathos-daimon#57).
  defp all_declared(resident_id, domains) do
    case Enum.reject(
           List.wrap(domains),
           &Agreements.declared?(resident_id, &1["person"], &1["domain"])
         ) do
      [] ->
        :ok

      [first | _] ->
        {:error,
         Error.new(:agathos_daimon_domain_undeclared, :agathos_daimon_files_annotate_undeclared,
           domain: first["domain"]
         )}
    end
  end

  defp dispatch_annotation(resident_id, number, domains, private?, note, actor) do
    command = %Commands.AnnotateSoulLine{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      note: if(is_binary(note) and String.trim(note) != "", do: note, else: "annotated"),
      number: number,
      domains: domains,
      private: private?
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Records a read of a gift's draft (agathos-daimon#40); returns its ref."
  @spec record_read(String.t(), map(), Actor.t()) :: {:ok, String.t()} | {:error, term()}
  def record_read(resident_id, read, %Actor{} = actor) when is_map(read) do
    ref = 9 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    command = %Commands.RecordGiftRead{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      ref: ref,
      gift: Map.get(read, :gift),
      file: Map.get(read, :file),
      draft_sha: Map.get(read, :draft_sha),
      notes: Map.get(read, :notes),
      model: Map.get(read, :model)
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: {:ok, ref}
  end

  @doc "The reads of one file's drafts, newest first."
  def reads(resident_id, file), do: Scope.resident(resident_id, fn -> Store.gift_reads(file) end)

  @doc "A witness proposes an edit after first contact, with a note; returns the proposal's ref."
  def propose(resident_id, file, content, note, %Actor{} = actor) do
    ref = 9 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    command = %Commands.ProposeSoulEdit{
      actor: actor,
      at: Clock.now(),
      note: note,
      id: resident_id,
      ref: ref,
      file: file,
      content: content
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: {:ok, ref}
  end

  @doc "The resident accepts a proposal, applying it, with a note and the seeds its new soul lines cite."
  def accept(resident_id, ref, note, cites, %Actor{kind: :resident} = actor) do
    command = %Commands.AcceptSoulEdit{
      actor: actor,
      at: Clock.now(),
      note: note,
      id: resident_id,
      ref: ref,
      cites: cites
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  def accept(_resident_id, _ref, _note, _cites, %Actor{}),
    do:
      {:error,
       Error.new(:agathos_daimon_not_the_resident, :agathos_daimon_files_accept_not_resident)}

  @doc "The resident declines a proposal, with a note."
  def decline(resident_id, ref, note, %Actor{kind: :resident} = actor) do
    command = %Commands.DeclineSoulEdit{
      actor: actor,
      at: Clock.now(),
      note: note,
      id: resident_id,
      ref: ref
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  def decline(_resident_id, _ref, _note, %Actor{}),
    do:
      {:error,
       Error.new(:agathos_daimon_not_the_resident, :agathos_daimon_files_decline_not_resident)}

  @doc "The witness withdraws his open proposal, with a note (agathos-daimon#44)."
  def withdraw(resident_id, ref, note, %Actor{kind: :witness} = actor) do
    command = %Commands.WithdrawSoulEdit{
      actor: actor,
      at: Clock.now(),
      note: note,
      id: resident_id,
      ref: ref
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  def withdraw(_resident_id, _ref, _note, %Actor{}),
    do:
      {:error,
       Error.new(:agathos_daimon_not_witnessed, :agathos_daimon_files_withdraw_not_witness)}

  @doc "Records first contact: the first captured turn outside a regression session. Idempotent."
  def first_contact(resident_id, session_key, turn_ref, %Actor{} = actor) do
    command = %Commands.RecordFirstContact{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      session_key: session_key,
      turn_ref: turn_ref
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  # ---- GOALS.md's cutover (agathos-daimon#78, kumbukumbu/memory#11) ----

  @doc """
  Cuts GOALS.md over to its rendering, once, if the file is still the one
  whose SHA-256 the migration read; closes an open GOALS.md proposal.
  """
  def cut_over_goals(resident_id, migration, source_sha, content, sections) do
    command = %Commands.CutOverGoals{
      actor: Actor.platform(),
      at: Clock.now(),
      id: resident_id,
      migration: migration,
      source_sha: source_sha,
      content: content,
      sections: sections
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "GOALS.md rendered again after his statements changed; nothing when unchanged."
  def render_goals(resident_id, content) do
    command = %Commands.RenderGoals{
      actor: Actor.platform(),
      at: Clock.now(),
      id: resident_id,
      content: content
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "The migration GOALS.md was cut over to, nil while it is a file."
  def goals_cut_over(resident_id) do
    Scope.resident(resident_id, fn ->
      case Store.file("GOALS.md") do
        %{rendered_from: cut} -> cut
        nil -> nil
      end
    end)
  end

  @doc """
  GOALS.md's history from her stream, oldest first: each version's
  content, who wrote its words (a witness's accepted proposal is his),
  when, and the seed's origin, so a migration can tell who wrote each
  line (kumbukumbu/memory#11).
  """
  def goals_history(resident_id) do
    case Oneiroi.EventStore.stream_forward("resident-" <> resident_id, 0, read_batch_size: 200) do
      {:error, _} ->
        []

      events ->
        events
        |> Enum.map(& &1.data)
        |> Enum.reduce({%{}, []}, fn
          %Events.SoulEditProposed{file: "GOALS.md"} = e, {by, acc} ->
            {Map.put(by, e.ref, e.actor), acc}

          %Events.SeedFileWritten{file: "GOALS.md"} = e, {by, acc} ->
            {by, [version(e, e.actor, e.origin) | acc]}

          %Events.SoulEditApplied{file: "GOALS.md"} = e, {by, acc} ->
            {by, [version(e, Map.get(by, e.ref, e.actor), "authored") | acc]}

          _, state ->
            state
        end)
        |> elem(1)
        |> Enum.reverse()
    end
  end

  defp version(e, actor, origin),
    do: %{content: e.content, by: author(actor), at: e.at, origin: origin}

  defp author(%Actor{kind: kind, id: id}), do: "#{kind}:#{id}"
  defp author(%{"kind" => kind, "id" => id}), do: "#{kind}:#{id}"
  defp author(_), do: "platform"

  # ---- reads ----

  @doc "The resident's identity files as rows, by name, the soul rendered with its line markers."
  def files(resident_id) do
    Scope.resident(resident_id, fn -> Enum.map(Store.files(), &rendered/1) end)
  end

  @doc "The soul file's live lines in the file's order (spec §6.17, P39)."
  @spec soul_lines(String.t()) :: [Store.SoulLine.t()]
  def soul_lines(resident_id), do: Scope.resident(resident_id, fn -> Store.soul_lines() end)

  @doc """
  The stable prefix (spec §5): the identity files written so far in a
  fixed order, then the build-owned `AGENTS.md`, as `{name, content}`
  pairs, so a cached prefix is the same from turn to turn until a file
  changes. The brain's context and the sealed regression session both
  read this and nothing else of the resident's files.
  """
  @spec context(String.t()) :: [{String.t(), String.t()}]
  def context(resident_id) do
    read = fn -> {Store.get(resident_id), Enum.map(Store.files(), &rendered/1)} end

    case Scope.resident(resident_id, read) do
      {nil, _files} ->
        []

      {row, files} ->
        # A file she retired is not given (agathos-daimon#50).
        # A cut-over GOALS.md with nothing on his list renders empty, and
        # an empty rendering is not given (agathos-daimon#78).
        written =
          for f <- files,
              is_nil(f.retired_at),
              f.content != "",
              into: %{},
              do: {f.name, f.content}

        ordered =
          for name <- Resident.files(), content = Map.get(written, name), do: {name, content}

        given = for {name, _} <- ordered, do: name
        ordered ++ [{"AGENTS.md", agents_md(row, given)}]
    end
  end

  @doc "One file's row, or the rendered `AGENTS.md`."
  def file(resident_id, "AGENTS.md") do
    case Scope.resident(resident_id, fn -> Store.get(resident_id) end) do
      nil ->
        {:error,
         Error.new(:agathos_daimon_no_such_file, :agathos_daimon_files_agents_md_absent,
           file: "AGENTS.md"
         )}

      _row ->
        # The same rendering the prefix gives her.
        content = resident_id |> context() |> List.keyfind("AGENTS.md", 0) |> elem(1)
        {:ok, %{name: "AGENTS.md", content: content, origin: "build", version: 0}}
    end
  end

  def file(resident_id, name) do
    case Scope.resident(resident_id, fn -> Store.file(name) end) do
      nil ->
        {:error,
         Error.new(:agathos_daimon_no_such_file, :agathos_daimon_files_file_absent, file: name)}

      row ->
        {:ok, Scope.resident(resident_id, fn -> rendered(row) end)}
    end
  end

  @doc """
  One identity file as an audience past her and her witness reads it
  (Lily's letter #2271): the file as `file/2` gives it, with every soul
  line she annotated private (agathos-daimon#55) sealed in place by
  `SoulLines.seal/2`, a marker at the line's position and no words of
  it. A copy for her succession's roster reads this; her file, and her
  repository's, are never changed. A file with no line annotations
  reads as it is.
  """
  @spec file_past_dyad(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def file_past_dyad(resident_id, "SOUL.md") do
    with {:ok, row} <- file(resident_id, "SOUL.md") do
      private = for l <- soul_lines(resident_id), l.private, do: l
      {:ok, %{row | content: SoulLines.seal(row.content, private)}}
    end
  end

  def file_past_dyad(resident_id, "GOALS.md" = name) do
    case file(resident_id, name) do
      # Rendered per audience past the dyad by its reader (agathos-daimon#78):
      # the dyad's rendering is never copied out whole.
      {:ok, %{rendered_from: cut}} when is_binary(cut) ->
        {:error, goals_rendered_past_dyad()}

      other ->
        other
    end
  end

  def file_past_dyad(resident_id, name), do: file(resident_id, name)

  defp goals_rendered_past_dyad,
    do:
      Error.new(:agathos_daimon_goals_rendered, :agathos_daimon_files_goals_past_dyad,
        file: "GOALS.md",
        named:
          "GOALS.md is rendered for each audience from his statements: read that audience's rendering"
      )

  # The soul is read with its markers so a line can be cited by what the
  # reader sees (`<slug>:soul/<n>`) and an edit of the rendered file
  # keeps every line's number; the row keeps the words alone. Under the
  # caller's resident scope already.
  defp rendered(%{name: "SOUL.md"} = row),
    do: %{row | content: SoulLines.render(row.content, Store.soul_lines())}

  defp rendered(row), do: row

  @doc "The open soul-edit proposals, oldest first."
  def proposals(resident_id), do: Scope.resident(resident_id, fn -> Store.open_soul_edits() end)

  # Which proposals a read asks for (agathos-daimon#43).
  @edit_states %{
    open: ~w(open),
    answered: ~w(accepted declined closed),
    withdrawn: ~w(withdrawn),
    all: ~w(open accepted declined withdrawn closed)
  }

  @doc "The soul-edit proposals `which` names, oldest first (agathos-daimon#43)."
  def proposals(resident_id, which) when is_map_key(@edit_states, which),
    do: Scope.resident(resident_id, fn -> Store.soul_edits_in(@edit_states[which]) end)

  @doc """
  The build-owned `AGENTS.md` for a resident, from `priv/templates/AGENTS.md`
  with the name and slug filled in: read-only in the client, rendered
  rather than stored so a template change reaches every resident.
  """
  @spec agents_md(map(), [String.t()]) :: String.t()
  # The template is a file this repository ships, named by code.
  # sobelow_skip ["Traversal.FileModule"]
  def agents_md(%{name: name, slug: slug}, given \\ Resident.files()) do
    :oneiroi
    |> :code.priv_dir()
    |> Path.join(@agents_template)
    |> File.read!()
    |> String.replace("{{name}}", name)
    |> String.replace("{{slug}}", slug)
    # The files she is given, so one she retired (agathos-daimon#50) is
    # not named as if it were.
    |> String.replace("{{files}}", Enum.join(given, ", "))
  end
end
