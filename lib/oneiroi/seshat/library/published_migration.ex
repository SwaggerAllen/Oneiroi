defmodule Oneiroi.Seshat.Library.PublishedMigration do
  @moduledoc """
  `PUBLISHED.md` out of a repository, its publications into their files'
  front matter (seshat/library#23), run by
  `Oneiroi.Seshat.Library.PublishedWorker`, one job a repository.

  What is public before it is public after, at the same commits, and
  nothing more: the rows the tables' migration seeded from the library
  stream are read again from her stream (a publish recorded between the
  seed and the projection's start is taken in), and a line of the file
  that her stream does not record (a repository carried from elsewhere)
  is recorded as the platform's publish of that commit at the line's
  own instant, so it stays public. Then, in one commit by the platform,
  each file published now gets its latest publication as front matter
  and `PUBLISHED.md` goes. Safe to run again: a repository with no
  `PUBLISHED.md` is left as it is, and a file already marked is not
  written twice.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Citations.Lineages
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Library.Publications
  alias Oneiroi.Seshat.Library.Published
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.SimaQian

  @app Oneiroi.Commanded
  @file_name "PUBLISHED.md"
  @line ~r/^- (\S.*?) @ ([0-9a-f]{7,64}) · (\S+) · (\S+) · (.*)$/
  @all 100_000

  @doc "The old record's name, at the repository's root."
  def file_name, do: @file_name

  @doc "Migrates her repository: `:ok`, or the repository's error for the job to try again."
  @spec migrate(String.t()) :: :ok | {:error, term()}
  def migrate(resident_id) do
    repo = {:resident, resident_id}

    case SimaQian.repo_read(repo, @file_name) do
      {:ok, text, blob} -> migrate(resident_id, text, blob)
      {:error, %{kind: :sima_qian_repos_absent}} -> :ok
      {:error, _unread} = failed -> failed
    end
  end

  defp migrate(resident_id, text, blob) do
    events = stream(resident_id)
    :ok = Publications.fold(resident_id, events)

    recorded =
      for {%Events.DocumentPublished{} = e, _seq} <- events,
          into: MapSet.new(),
          do: {e.path, e.commit}

    for line <- parse(text),
        not MapSet.member?(recorded, {line.path, line.commit}),
        do: carry(resident_id, line)

    {rows, _total} = Publications.current(resident_id, 0, @all)

    entries =
      for r <- rows, Published.marked?(r.path) do
        value = Published.publication(r.commit, r.at, r.by, r.note)
        {r.path, &PlatformMatter.put(&1, "published", value)}
      end

    case Documents.write_matter(
           resident_id,
           entries,
           Actor.platform(),
           "Publications into their files' front matter; PUBLISHED.md removed (seshat/library#23)",
           [{:delete, @file_name, blob}]
         ) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  # Her publishes and unpublishes, each given the lineage (seshat#144)
  # holding its path at that point of her stream where it carries none,
  # as the aggregate keys it: the fold over every event, the rebuild's.
  defp stream(resident_id) do
    case Commanded.EventStore.stream_forward(@app, Router.__stream_prefix__() <> resident_id) do
      {:error, _none} ->
        []

      events ->
        {kept, _lineages} =
          Enum.flat_map_reduce(events, %Lineages{}, fn %{data: data, event_number: n}, f ->
            {placed(data, f, n), elem(Citations.lineages_step(f, data), 0)}
          end)

        kept
    end
  end

  defp placed(%Events.DocumentPublished{lineage: nil} = e, f, n),
    do: [{%{e | lineage: Citations.lineages_at(f, e.path)}, n}]

  defp placed(%Events.DocumentPublished{} = e, _f, n), do: [{e, n}]
  defp placed(%Events.DocumentUnpublished{} = e, _f, n), do: [{e, n}]
  defp placed(_other, _f, _n), do: []

  # A line her stream does not record: recorded now as the platform's
  # publish of that commit at the line's instant, its publisher named in
  # the note; where the library refuses it (a path it no longer holds),
  # kept as a row all the same, so what was public stays public.
  defp carry(resident_id, line) do
    at = instant(line.at)
    note = "Carried from PUBLISHED.md (published by #{line.by}): #{line.note}"

    command = %Commands.PublishDocument{
      actor: Actor.platform(),
      at: at,
      id: resident_id,
      path: line.path,
      commit: line.commit,
      note: note
    }

    row = %Events.DocumentPublished{
      id: resident_id,
      path: line.path,
      commit: line.commit,
      at: at,
      actor: Actor.platform(),
      note: note
    }

    case Router.dispatch_sited(command) do
      {:error, %{cause: :consistency_timeout}} ->
        :ok

      {:error, refused} ->
        Logger.warning(
          "seshat: a PUBLISHED.md line the stream lacks was kept as a row only",
          [component: "seshat"] ++ Oneiroi.Error.metadata(refused)
        )

        Publications.fold(resident_id, [{row, 0}])

      _recorded ->
        :ok
    end
  end

  defp instant(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _} -> at
      _unreadable -> DateTime.from_unix!(0)
    end
  end

  @doc "The lines of a PUBLISHED.md: `%{path, commit, at, by, note}`, oldest first."
  def parse(text) do
    for line <- String.split(text, "\n"),
        [_, path, commit, at, by, note] <- [Regex.run(@line, line)],
        do: %{path: path, commit: commit, at: at, by: by, note: note}
  end
end
