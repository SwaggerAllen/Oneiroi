defmodule Oneiroi.SimaQian.Fork do
  @moduledoc """
  A succession's fork (sima-qian#67, janus#4): a hidden copy of the
  resident as she stands when the succession opens, made by the same
  replay an import is, so every screening run, her baseline and the
  eventual successor run on a resident the original's later life never
  touches (succession delta §5: the successor starts at the fork).

  The copy is made in the database (`LogCopy`, sima-qian#72), in batches,
  each its own transaction, recorded as it lands and retried alone
  (sima-qian#81; the witness, 2026-12-02: "each batch should be
  independently retriable so that one bad batch doesn't screw up the
  whole run"):

  1. her events, a stream at a time in ranges of `SIMA_QIAN_FORK_BATCH`
     versions, up to the versions her streams had when the attempt
     began (`LogCopy.cutoff/1`), re-keyed under the copy's id with
     `fork_of` on every line and unlinked from `$all`, so no
     subscription reads one;
  2. the copy's resident aggregate folded once, here, and snapshotted
     at its head (agathos-daimon#68), so its first command loads the
     snapshot rather than her history;
  3. her rows, table by table in chunks of `SIMA_QIAN_FORK_ROWS` in a
     unique index's order, the registry's row a fork from the start
     (agathos-daimon#63: its slug suffixed, its state `fork`, no backup
     remote);
  4. her repository's history whole (sima-qian#74);

  then, only once every batch has landed, `MarkFork`: the decision on the
  copy's own stream naming the source, the last of her events it holds
  and the commit it copied. `SIMA_QIAN_FORK_PAUSE_MS` passes after each
  batch, so the database serves everyone else between them.

  A keyed attempt (a succession's: `succession:<her id>:<episode>`)
  keeps its progress (`ForkProgress`) and its half-made copy when it
  fails, and the next call with that key resumes at the batch that
  failed, never copying a landed one again; the witness's "Make the fork
  again" sweeps the half-made copy and its progress away first
  (janus#35, sima-qian#72). An unkeyed attempt is one attempt, removed
  whole when it fails, as every fork was before.

  Never an import: no `Imported`, no custody move. The copy keeps the
  witness her history names and appears in no list of his.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Router
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.SimaQian.Cutover
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.ForkProgress
  alias Oneiroi.SimaQian.LogCopy
  alias Oneiroi.SimaQian.Repos

  @typedoc "The copy: its id, the last of the source's resident events it holds, the commit copied, the lines replayed."
  @type t :: %{
          copy_id: String.t(),
          sequence: non_neg_integer(),
          commit: String.t() | nil,
          events: non_neg_integer()
        }

  @doc """
  Makes the fork copy of `resident_id`; `{:ok, t()}` or the first
  refusal. `key:` names the attempt, so a later call with it resumes
  (sima-qian#81).
  """
  @spec make(String.t(), Actor.t(), keyword()) :: {:ok, t()} | {:error, term()}
  def make(resident_id, %Actor{} = actor, opts \\ []) do
    key = Keyword.get(opts, :key)

    with {:ok, slug} <- slug_of(resident_id) do
      progress = plan(resident_id, key)
      attempt(progress, slug, actor, key)
    end
  end

  @doc "The attempt `key` names, begun when there is none: its copy's id, cutoff and the batches landed."
  @spec plan(String.t(), String.t() | nil) :: ForkProgress.t()
  def plan(resident_id, key),
    do: ForkProgress.begin(resident_id, key, fn -> LogCopy.cutoff(resident_id) end, Clock.now())

  defp attempt(progress, slug, actor, key) do
    case build(progress, slug, actor) do
      {:ok, _} = made ->
        made

      failed ->
        # Unkeyed, half a copy is never left behind (sima-qian#72); keyed,
        # it stays for the next attempt to resume (sima-qian#81).
        if key == nil, do: _ = LogCopy.remove(progress.copy_id)
        failed
    end
  rescue
    exception ->
      if key == nil, do: _ = LogCopy.remove(progress.copy_id)
      reraise exception, __STACKTRACE__
  end

  defp build(%{marked_at: at} = progress, _slug, _actor) when at != nil,
    do: {:ok, made(progress)}

  @context_text_table "kumbukumbu_context_text"

  defp build(progress, slug, actor) do
    with :ok <- context_texts(progress),
         :ok <- events(progress),
         :ok <- snapshot(progress),
         :ok <- rows(progress, slug),
         :ok <- repository(progress),
         :ok <- tally(progress) do
      made = made(ForkProgress.fetch(progress.copy_id))

      with {:ok, _} <- mark(made, progress.source_id, actor) do
        :ok = ForkProgress.marked(progress.copy_id, Clock.now())
        {:ok, made}
      end
    end
  end

  defp made(%{copy_id: copy, sequence: sequence, done: done}) do
    %{
      copy_id: copy,
      sequence: sequence,
      commit: get_in(done, ["repository", "commit"]),
      events: Map.get(done, "copied", 0)
    }
  end

  # The context texts must exist before the copied events can be read.
  defp context_texts(progress) do
    table(progress, @context_text_table, %{}, Config.fetch!(:sima_qian, :fork_rows))
  end

  # ---- 1. her events, a stream's range at a time ----

  defp events(progress) do
    size = Config.fetch!(:sima_qian, :fork_batch)

    metadata = %{
      "imported" => true,
      "fork_of" => progress.source_id,
      "transplanted" => true
    }

    batches =
      for [uuid, version] <- progress.streams,
          lo <- ranges(version, size),
          do: {"events:#{uuid}:#{lo}", uuid, lo, min(lo + size, version)}

    each(batches, fn {name, uuid, lo, hi} ->
      once(progress, name, fn ->
        LogCopy.events_batch(progress.source_id, progress.copy_id, uuid, lo, hi, metadata)
      end)
    end)
  end

  defp ranges(version, _size) when version <= 0, do: []
  defp ranges(version, size), do: Enum.to_list(0..(version - 1)//size)

  # ---- 2. the copy's snapshot ----

  defp snapshot(progress),
    do: once(progress, "snapshot", fn -> Oneiroi.AgathosDaimon.snapshot(progress.copy_id) end)

  # ---- 3. her rows, a table's chunk at a time ----

  defp rows(progress, slug) do
    size = Config.fetch!(:sima_qian, :fork_rows)
    resident = fork_row(slug, progress.copy_id, progress.source_id)

    tables =
      Cutover.tables().cleared
      |> Enum.reject(&(&1 == @context_text_table))
      |> Enum.filter(&LogCopy.copies?/1)

    each(tables, fn table -> table(progress, table, resident, size) end)
  end

  # A table's chunks until one comes back short, each from the cursor
  # the last recorded in the same transaction as its rows.
  defp table(progress, table, resident, size) do
    name = "rows:" <> table

    case Map.get(progress.done, name) do
      %{"done" => true} ->
        :ok

      landed ->
        chunks(progress, table, resident, size, landed && landed["cursor"])
    end
  end

  defp chunks(progress, table, resident, size, cursor) do
    name = "rows:" <> table
    copy = progress.copy_id

    chunk = %{
      cursor: cursor,
      size: size,
      landed: &ForkProgress.record(copy, name, &1)
    }

    result =
      tried(name, fn ->
        {:ok, LogCopy.table_chunk(table, progress.source_id, copy, resident, {:all, copy}, chunk)}
      end)

    case result do
      {:ok, %{"done" => true} = landed} ->
        landed(copy, name, landed["rows"])

      {:ok, landed} ->
        landed(copy, name, landed["rows"])
        chunks(progress, table, resident, size, landed["cursor"])

      {:error, _} = failed ->
        failed
    end
  end

  # The registry's row of a fork from the start (agathos-daimon#63): its
  # slug suffixed as a replayed resident's is, and nothing of her backup.
  defp fork_row(slug, copy_id, source),
    do:
      Map.merge(
        %{
          "id" => :to,
          "resident_id" => :to,
          "slug" => slug <> "-" <> String.slice(copy_id, 0, 8),
          "state" => "fork",
          "fork_of" => source
        },
        Map.merge(
          Map.new(
            ~w(remote_url remote_token remote_visibility remote_push remote_checked_at
               last_backup_root last_backup_commit last_backup_at),
            &{&1, nil}
          ),
          %{"exported_through" => 0, "last_backup_sequence" => nil}
        )
      )

  # ---- 4. her repository ----

  # Her repository's history whole, by git on disk (sima-qian#74): the
  # copy's head is her head. No repository yet: nothing to copy, and the
  # copy names no commit. Whatever an earlier try left at the copy's
  # place goes first, so the batch is the same however often it runs.
  defp repository(progress) do
    once(progress, "repository", fn ->
      copy = {:resident, progress.copy_id}
      _ = Repos.delete(copy)

      with {:ok, commit} <- Repos.copy({:resident, progress.source_id}, copy),
           do: {:ok, %{"commit" => commit}}
    end)
  end

  # What the copy holds of its own, counted once every batch has landed.
  defp tally(progress),
    do: once(progress, "copied", fn -> {:ok, LogCopy.copied(progress.copy_id)} end)

  # ---- the batches ----

  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        failed -> {:halt, failed}
      end
    end)
  end

  # A batch recorded as landed is never run again; one that lands is
  # recorded, then the pause.
  defp once(progress, name, fun) do
    if Map.has_key?(progress.done, name) do
      :ok
    else
      case tried(name, fun) do
        {:ok, value} ->
          :ok = ForkProgress.record(progress.copy_id, name, value)
          landed(progress.copy_id, name, count(value))

        {:error, _} = failed ->
          failed
      end
    end
  end

  defp count(n) when is_integer(n), do: n
  defp count(_value), do: 1

  defp landed(copy, name, n) do
    :telemetry.execute([:oneiroi, :sima_qian, :fork_batch], %{count: n || 0}, %{
      copy_id: copy,
      batch: name
    })

    pause(Config.fetch!(:sima_qian, :fork_pause_ms))
  end

  defp pause(ms) when ms > 0, do: Process.sleep(ms)
  defp pause(_ms), do: :ok

  # One batch, tried up to `SIMA_QIAN_FORK_BATCH_TRIES` times, each try
  # after the first waiting the pause times its number; what it raises
  # is a failure naming the batch, never a crash past the progress.
  defp tried(name, fun), do: tried(name, fun, 1, Config.fetch!(:sima_qian, :fork_batch_tries))

  defp tried(name, fun, n, tries) do
    case run(name, fun) do
      {:ok, _} = landed ->
        landed

      {:error, error} when n < tries ->
        Logger.warning(
          "sima_qian: a fork's batch failed; trying it again",
          Oneiroi.Error.metadata(error)
        )

        pause(Config.fetch!(:sima_qian, :fork_pause_ms) * n)
        tried(name, fun, n + 1, tries)

      {:error, _} = failed ->
        failed
    end
  end

  defp run(name, fun) do
    case fun.() do
      {:ok, _} = landed ->
        landed

      {:error, cause} ->
        {:error,
         Error.caught(:sima_qian_fork_batch_failed, :sima_qian_fork_batch, cause, batch: name)}
    end
  rescue
    exception ->
      {:error,
       Error.caught(:sima_qian_fork_batch_failed, :sima_qian_fork_batch_raised, exception,
         batch: name
       )}
  end

  defp slug_of(resident_id) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: slug}} ->
        {:ok, slug}

      :error ->
        {:error, Error.new(:sima_qian_copy_failed, :sima_qian_fork_no_resident)}
    end
  end

  defp mark(made, source, actor) do
    Router.dispatch_sited(%Commands.MarkFork{
      actor: actor,
      at: Clock.now(),
      id: made.copy_id,
      source: source,
      sequence: made.sequence,
      commit: made.commit,
      note: "the fork of #{source} a succession runs on, at its event #{made.sequence}"
    })
  end
end
