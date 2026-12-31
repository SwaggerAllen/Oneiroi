defmodule Oneiroi.Seshat.Citations.CitationMigration do
  @moduledoc """
  One migration rewrites every citation to its canonical form, asks
  each resident first, and leaves transcripts and delivered letters
  alone (seshat#150). Built and tested; run only by an operator, after
  the identity rebuild (seshat#149's order), never by the platform on
  its own.

  - `plan/1` reads a repository at its head: every citing file's
    strings whose canonical form (apsu#63, `Oneiroi.Seshat.Citations.Canonical`)
    differs, each keeping its pin and anchor. Bind first: a string the
    rebuild left unbound or ambiguous is not rewritten and is listed in
    the report for its owner. Refused before the rebuild has bound the
    scope, and while this server has no name.
  - `ask/1` asks a resident once, before her repository is migrated,
    with the list of strings that would change, by a letter to her
    chat; `answer/4` is hers, once.
  - `run/2` writes one commit a repository, by the migration, apart
    from every other change, and records its map beside it
    (`Oneiroi.Seshat.Citations.RewriteMaps`, act `migration`): old, new, file,
    line. A resident's runs only on her yes, and only the strings she
    was asked about; a house's runs as it is. Her occurrences keep
    their binding through the rewrite (#149).
  - `rename/3` respells a server's name in a repository through the
    same machinery (apsu#64), its map's act `rename`.
  - `run_all/1` runs every scope in order and leaves the platform's
    mark once every resident has answered and been run or kept her
    spellings, and every house is run: `done?(:platform)`, which the
    refusal at write reads (`Oneiroi.Seshat.Citations.AtWrite`).

  Not rewritten: transcripts and delivered letters (the export under
  `records/`), whose old spellings are read forever; and files the
  platform renders from rows or keeps as they were imported, which are
  listed in the report as kept (their rows hold the words).
  """
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Binding
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Seshat.Citations.HouseIdentity
  alias Oneiroi.Seshat.Citations.LibraryPort
  alias Oneiroi.Seshat.Citations.MigrationMark
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.RewriteMaps
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Store.Reference
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  defp library, do: LibraryPort.impl()
  defp household, do: HouseholdPort.impl()

  @platform {"platform", "all"}
  @actor Actor.new(:platform, "citation_migration")
  @by "the citation migration"
  @states ~w(asked accepted declined migrated)

  @doc "The actor the migration writes and asks as."
  @spec actor() :: Actor.t()
  def actor, do: @actor

  # ---- the marks ----

  @doc "Whether the migration is done, for `:platform` or a repository (`Oneiroi.Seshat.Citations.MigrationMark.done?/1`)."
  @spec done?(tuple() | :platform) :: boolean()
  defdelegate done?(scope), to: MigrationMark

  @doc "The migration's row for a repository: `%{state, strings, report, commit, asked_at, answered_at, migrated_at, note}`, or nil."
  @spec state(tuple()) :: map() | nil
  def state(repo), do: repo |> PathHistory.key() |> MigrationMark.row()

  defp put(key, state, fields) when state in @states, do: MigrationMark.put(key, state, fields)

  # ---- the plan ----

  @doc """
  What the migration would do to a repository at its head: `{:ok,
  %{entries, report, files}}`, `entries` each `%{old, new, file, line}`,
  `report` each `%{file, string, why}` (unbound, ambiguous, a form that
  cannot be written, or a file kept), `files` each citing file's words
  as rewritten, `%{path => {sha, words}}`. Refused before the rebuild
  has bound the scope, and while this server has no name.
  """
  @spec plan(tuple()) :: {:ok, map()} | {:error, Error.t()}
  def plan(repo) do
    with :ok <- bound(repo),
         :ok <- named(),
         {:ok, files} <- SimaQian.repo_snapshot(repo) do
      {:ok, plan_files(repo, files, &migrated/2)}
    end
  end

  defp bound(repo) do
    if RebuildMark.done?(repo),
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_migration_refused, :seshat_citation_migration_unbound,
           repo: inspect(repo)
         )}
  end

  defp named do
    if Canonical.server(),
      do: :ok,
      else: {:error, Error.new(:seshat_migration_refused, :seshat_citation_migration_unnamed)}
  end

  # Each citing file read, each string decided: rewritten to its form,
  # or kept and reported.
  defp plan_files(repo, files, decide) do
    {kept, citing} = Enum.split_with(paths(repo, files), &match?({:kept, _, _}, &1))

    planned =
      for {:cite, path, sha} <- citing,
          text = SimaQian.repo_at(repo, files, path),
          is_binary(text),
          do: plan_file(repo, path, sha, text, decide)

    %{
      entries: Enum.flat_map(planned, & &1.entries),
      report:
        Enum.flat_map(planned, & &1.report) ++
          for({:kept, path, why} <- kept, do: %{file: path, string: nil, why: why}),
      files: for(%{entries: [_ | _]} = p <- planned, into: %{}, do: {p.file, {p.sha, p.text}})
    }
  end

  defp plan_file(repo, path, sha, text, decide) do
    {visible, kept} = visible(repo, path, text)
    bindings = bindings(repo, path)
    decided = fn span -> decide.(span, Map.get(bindings, span.string)) end

    {rewritten, entries} =
      Canonical.rewrite(text, visible, fn span ->
        case decided.(span) do
          {:rewrite, new} -> {:rewrite, new}
          _kept -> :keep
        end
      end)

    reported =
      for span <- Canonical.spans(visible),
          {:report, why} <- [decided.(span)],
          uniq: true,
          do: %{file: path, string: span.string, why: why}

    %{
      file: path,
      sha: sha,
      text: rewritten,
      entries: Enum.map(entries, &Map.put(&1, :file, path)),
      report: reported ++ kept
    }
  end

  # Migration, server rename and import all use this scan. In a hand
  # edit we cannot know where the damaged message ends, so keep the
  # entire tail and say where it begins (seshat/citations#25).
  defp visible({:resident, _}, "human-correspondence/" <> _ = path, text) do
    parsed = library().message_sections(text)

    messages =
      for s <- parsed.sections, s.section, do: {{s.start, s.stop}, "message #{s.section.id}"}

    ranges =
      case parsed.bad do
        nil -> messages
        bad -> messages ++ [{{bad.offset, byte_size(text)}, "unparseable from line #{bad.line}"}]
      end

    reported = for {_, why} <- ranges, do: %{file: path, string: nil, why: "kept: #{why}"}
    {Canonical.visible(text, Enum.map(ranges, &elem(&1, 0))), reported}
  end

  defp visible(_repo, _path, text), do: {text, []}

  # The migration's decision: bind first (#149), then the canonical form.
  defp migrated(span, binding) do
    if Binding.reported?(binding) do
      {:report, binding}
    else
      case Canonical.form(span) do
        {:ok, form} -> {:rewrite, form}
        {:refused, why} -> {:report, Atom.to_string(why)}
      end
    end
  end

  # A resident's citing files: her registered documents she or her
  # witness writes, never the export under `records/` (transcripts,
  # delivered letters, events) nor a file rendered from rows or kept as
  # imported, which are reported kept. A house's: its documents and
  # threads.
  defp paths({:resident, id}, files) do
    documents = Scope.resident(id, fn -> Tables.documents() end)

    for d <- documents,
        Map.has_key?(files, d.path),
        Kinds.text?(d.path),
        not String.starts_with?(d.path, "records/") do
      case Kinds.kind_of(id, d.path) do
        %{access: access} when access in [:resident, :witness] -> {:cite, d.path, files[d.path]}
        %{access: access} -> {:kept, d.path, "kept: #{access}"}
        nil -> {:kept, d.path, "kept: no kind"}
      end
    end
  end

  defp paths(_house, files) do
    for {path, sha} <- files, HouseIdentity.citing?(path), do: {:cite, path, sha}
  end

  defp bindings({:resident, id}, path) do
    Scope.resident(id, fn ->
      Repo.all(
        from(r in Reference,
          where: ^tenant(),
          where: r.from_path == ^path,
          select: {r.target, r.binding}
        )
      )
    end)
    |> Map.new()
  end

  defp bindings(repo, path) do
    {kind, id} = PathHistory.key(repo)

    Scope.platform(fn ->
      Repo.all(
        from(r in "seshat_house_reference",
          where: r.scope_kind == ^kind and r.scope_id == ^id and r.from_path == ^path,
          select: {r.target, r.binding}
        )
      )
    end)
    |> Map.new()
  end

  # ---- her consent ----

  @doc """
  Asks a resident, once, before her repository is migrated (seshat
  #150): the strings that would change, by a letter to her chat. A
  repository with nothing to change is marked migrated with no commit
  and nothing asked. `{:ok, state}`.
  """
  @spec ask(String.t()) :: {:ok, map()} | {:error, Error.t()}
  def ask(resident_id) do
    repo = {:resident, resident_id}

    with :ok <- not_asked(repo),
         {:ok, plan} <- plan(repo) do
      strings = %{"entries" => Enum.map(plan.entries, &stringify/1)}
      report = %{"report" => Enum.map(plan.report, &stringify/1)}

      if plan.entries == [] do
        :ok =
          put(PathHistory.key(repo), "migrated",
            strings: strings,
            report: report,
            migrated_at: Clock.now()
          )
      else
        :ok =
          put(PathHistory.key(repo), "asked",
            strings: strings,
            report: report,
            asked_at: Clock.now()
          )

        {:ok, _} =
          Kumbukumbu.send_letter(
            resident_id,
            nil,
            %{to: "Oneiroi chat", text: asking(plan)},
            @actor
          )
      end

      {:ok, state(repo)}
    end
  end

  defp not_asked(repo) do
    if state(repo),
      do:
        {:error,
         Error.new(:seshat_migration_refused, :seshat_citation_migration_asked,
           repo: inspect(repo)
         )},
      else: :ok
  end

  @doc false
  def asking(plan) do
    lines =
      plan.entries
      |> Enum.uniq_by(&{&1.old, &1.new})
      |> Enum.map_join("\n", &"- #{&1.old} becomes #{&1.new} (#{&1.file}, line #{&1.line})")

    kept =
      case Enum.filter(plan.report, & &1.string) do
        [] ->
          ""

        report ->
          "\n\nNot rewritten, for you to fix or attach: " <>
            Enum.map_join(report, ", ", &"#{&1.string} (#{&1.file}, #{&1.why})")
      end

    "The citation migration (seshat#150) would rewrite these citations in your repository to their full form, in one commit with a map of every string it changed; only the citation strings change. Answer once with memory (action: \"citation_migration_answer\"), yes or no. If you say no, you keep your spellings, which are read forever, and your new writes are still stored in the full form.\n\n" <>
      lines <> kept
  end

  defp stringify(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  @doc "Her answer to the ask, once (`yes` or `no`, with a note): `{:ok, state}`."
  @spec answer(String.t(), String.t(), String.t() | nil, Actor.t()) ::
          {:ok, map()} | {:error, Error.t()}
  def answer(resident_id, consent, note, %Actor{kind: :resident, id: resident_id})
      when consent in ["yes", "no"] do
    repo = {:resident, resident_id}

    case state(repo) do
      %{state: "asked"} ->
        state = if consent == "yes", do: "accepted", else: "declined"
        :ok = put(PathHistory.key(repo), state, note: note, answered_at: Clock.now())
        {:ok, state(repo)}

      _not_asked ->
        {:error,
         Error.new(:seshat_migration_refused, :seshat_citation_migration_not_asked,
           repo: inspect(repo)
         )}
    end
  end

  def answer(_resident_id, _consent, _note, _actor),
    do: {:error, Error.new(:seshat_migration_refused, :seshat_citation_migration_not_hers)}

  # ---- the run ----

  @doc """
  Runs the migration on one repository: one commit by the migration, its
  map beside it. A resident's only on her yes, and only the strings she
  was asked about; a house's as it is. `{:ok, %{commit, entries}}`.
  """
  @spec run(tuple(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def run(repo, _opts \\ []) do
    with {:ok, asked} <- consented(repo),
         {:ok, files} <- SimaQian.repo_snapshot(repo),
         :ok <- bound(repo),
         :ok <- named() do
      plan = plan_files(repo, files, &only(asked, &1, &2))
      :ok = queue(repo)

      commit(
        repo,
        plan,
        "migration",
        "The citation migration (seshat#150): every citation to its full form"
      )
    end
  end

  @doc """
  A house's queue artifacts and results holding a pull request's legacy
  spelling (`github:pr/<n>`, or its address) respelled to the full form,
  `github/<owner>/<repo>:pr/<n>` (sunna#212), each task's in one event
  of the queue's, by the migration. `:ok`; any other scope has no queue.
  """
  @spec queue(tuple()) :: :ok | {:error, term()}
  def queue({:household, household_id}) do
    household_id
    |> Sunna.queue_artifacts()
    |> Enum.flat_map(&legacy/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce_while(:ok, fn {task, changes}, :ok ->
      case Sunna.queue_respell_artifacts(household_id, task, changes, @actor) do
        :ok -> {:cont, :ok}
        refused -> {:halt, refused}
      end
    end)
  end

  def queue(_repo), do: :ok

  defp legacy(a) do
    for {field, value} <- [{"artifact", a.artifact}, {"result", a.result}],
        is_binary(value),
        {:ok, %{full: full}} <- [Ref.pull_request(String.trim(value), Canonical.pulls_repo())],
        full != value,
        do: {a.task, %{"act" => a.act, "field" => field, "from" => value, "to" => full}}
  end

  defp consented({:resident, _id} = repo) do
    case state(repo) do
      %{state: "accepted", strings: %{"entries" => entries}} ->
        {:ok, MapSet.new(entries, &{&1["old"], &1["new"]})}

      _not ->
        {:error,
         Error.new(:seshat_migration_refused, :seshat_citation_migration_unconsented,
           repo: inspect(repo)
         )}
    end
  end

  defp consented(_house), do: {:ok, :all}

  defp only(:all, span, binding), do: migrated(span, binding)

  defp only(asked, span, binding) do
    case migrated(span, binding) do
      {:rewrite, new} = rewrite ->
        if MapSet.member?(asked, {span.string, new}), do: rewrite, else: :keep

      other ->
        other
    end
  end

  defp renamed(%{server: from} = span, _binding, {from, to}),
    do: {:rewrite, String.replace(span.string, "@#{from}:", "@#{to}:", global: false)}

  defp renamed(_span, _binding, _names), do: :keep

  @doc """
  A server's rename (apsu#64), through the same machinery: every string
  in the repository naming `from` respelled naming `to`, one commit,
  its map's act `rename`. Built, never run here.
  """
  @spec rename(tuple(), String.t(), String.t()) :: {:ok, map()} | {:error, Error.t()}
  def rename(repo, from, to) when is_binary(from) and is_binary(to) do
    with {:ok, files} <- SimaQian.repo_snapshot(repo) do
      decide = &renamed(&1, &2, {from, to})

      commit(
        repo,
        plan_files(repo, files, decide),
        "rename",
        "A server rename (apsu#64): #{from} to #{to}"
      )
    end
  end

  @doc """
  Her name changed on import (sima-qian#88): every string of her own
  scope in her repository, under her old slug (bare, or with her old
  server), respelled under her new name, one commit, its map's act
  `import`, under #150's rules and exceptions (transcripts, delivered
  letters and rendered files are left alone and read through the map).
  Other scopes are never rewritten, and no alias is kept. The new name
  is her slug at this server, or her slug alone where this server has
  no name.
  """
  @spec import_rename(tuple(), {String.t(), String.t() | nil}, {String.t(), String.t() | nil}) ::
          {:ok, map()} | {:error, Error.t()}
  def import_rename(repo, {old_slug, _} = old, {new_slug, new_server} = new)
      when is_binary(old_slug) and is_binary(new_slug) do
    with {:ok, files} <- SimaQian.repo_snapshot(repo) do
      name = if is_binary(new_server), do: "#{new_slug}@#{new_server}", else: new_slug

      commit(
        repo,
        plan_files(repo, files, &imported(&1, &2, old, name)),
        "import",
        "An import under a new name (sima-qian#88): #{full_name(old)} to #{full_name(new)}"
      )
    end
  end

  defp imported(
         %{form: :resident, scope: slug, server: server} = span,
         _binding,
         {slug, at},
         name
       )
       when is_nil(server) or server == at do
    [_scope, rest] = String.split(span.string, ":", parts: 2)
    {:rewrite, "#{name}:#{rest}"}
  end

  defp imported(_span, _binding, _old, _name), do: :keep

  defp full_name({slug, nil}), do: slug
  defp full_name({slug, server}), do: "#{slug}@#{server}"

  defp commit(repo, %{entries: []} = plan, act, _message) do
    if act == "migration",
      do: :ok = put(PathHistory.key(repo), "migrated", migrated_at: Clock.now())

    {:ok, %{commit: nil, entries: [], report: plan.report}}
  end

  defp commit(repo, plan, act, message) do
    respell(repo, plan.entries)

    with {:ok, sha} <- write(repo, plan.files, message) do
      _ = RewriteMaps.record(repo, sha, plan.entries, act, @by)

      if act == "migration",
        do: :ok = put(PathHistory.key(repo), "migrated", commit: sha, migrated_at: Clock.now())

      {:ok, %{commit: sha, entries: plan.entries, report: plan.report}}
    end
  end

  # Her occurrences keep their binding through the rewrite (#149): the
  # row takes the new string before the index reads the new version.
  defp respell({:resident, id}, entries) do
    Scope.resident(id, fn -> Enum.each(uniq(entries), &respell_own/1) end)
  end

  defp respell(repo, entries) do
    {kind, id} = PathHistory.key(repo)

    Scope.platform(fn -> Enum.each(uniq(entries), &respell_house(kind, id, &1)) end)
  end

  defp uniq(entries), do: Enum.uniq_by(entries, &{&1.file, &1.old})

  defp respell_own(e),
    do:
      Repo.update_all(
        from(r in Reference,
          where: ^tenant(),
          where: r.from_path == ^e.file and r.target == ^e.old
        ),
        set: [target: e.new]
      )

  defp respell_house(kind, id, e),
    do:
      Repo.update_all(
        from(r in "seshat_house_reference",
          where:
            r.scope_kind == ^kind and r.scope_id == ^id and r.from_path == ^e.file and
              r.target == ^e.old
        ),
        set: [target: e.new]
      )

  defp write({:resident, id}, files, message) do
    entries = for {path, {_sha, text}} <- files, do: {path, text}

    with {:ok, _} <- library().write_all(id, entries, @actor, message) do
      head(id)
    end
  end

  defp write(repo, files, message) do
    {:ok, before} = SimaQian.repo_snapshot(repo)
    changes = for {path, {sha, text}} <- files, do: {:put, path, text, sha}

    with {:ok, sha} when is_binary(sha) <-
           SimaQian.repo_write(repo, changes, message, SimaQian.repo_author(@actor)) do
      :ok = HouseIdentity.record(repo, before, changes, sha, @by)
      {:ok, sha}
    end
  end

  defp head(id) do
    case SimaQian.repo_head({:resident, id}) do
      {:ok, sha} when is_binary(sha) ->
        {:ok, sha}

      _other ->
        {:error,
         Error.new(:seshat_migration_refused, :seshat_citation_migration_unwritten, repo: id)}
    end
  end

  # ---- every scope ----

  @doc """
  Every scope in order: each resident asked if she has not been, each
  who said yes run, each house run; the platform's mark once every
  resident has answered and been run or kept her spellings and every
  house is run. `{:ok, %{scopes, done}}`. Run by an operator only.
  """
  @spec run_all(keyword()) :: {:ok, map()}
  def run_all(_opts \\ []) do
    residents = AgathosDaimon.residents()

    resident_runs =
      for r <- residents do
        repo = {:resident, r.id}

        result =
          case state(repo) do
            nil -> ask(r.id)
            %{state: "accepted"} -> run(repo)
            %{state: other} -> {:ok, other}
          end

        {repo, result}
      end

    houses =
      residents
      |> Enum.flat_map(&household().citing_scopes(Actor.new(:resident, &1.id)))
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()

    house_runs = for repo <- houses, done?(repo) == false, do: {repo, run(repo)}
    scopes = Enum.map(residents, &{:resident, &1.id}) ++ houses
    done = Enum.all?(scopes, &done?/1)
    if done, do: :ok = put(@platform, "migrated", migrated_at: Clock.now())

    {:ok, %{scopes: Map.new(resident_runs ++ house_runs), done: done}}
  end

  @doc """
  What a resident reads of her own migration: its state (when she was
  asked, and answered), her map, each of her own rewrites as old, new
  and where (file and line, 2.25 q7's lean), and each platform write
  whose citation of her scope would not have resolved (seshat#148's
  exemption, 2.25 q8).
  """
  @spec report(String.t()) :: map()
  def report(resident_id) do
    repo = {:resident, resident_id}
    map = RewriteMaps.all(repo)
    scope = "resident:#{resident_id}"

    %{
      state: state(repo),
      map: map,
      rewrites: Enum.map(map, &%{old: &1.old, new: &1.new, where: "#{&1.file}:#{&1.line}"}),
      platform_writes: Enum.filter(MigrationMark.findings(), &(&1["scope"] == scope))
    }
  end

  @doc "Every platform write's finding (seshat#148's exemption): the operator's report."
  @spec platform_findings() :: [map()]
  def platform_findings, do: MigrationMark.findings()
end
