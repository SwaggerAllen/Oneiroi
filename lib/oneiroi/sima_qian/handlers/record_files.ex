defmodule Oneiroi.SimaQian.Handlers.RecordFiles do
  @moduledoc """
  A record that is not a file is rendered into her repository on its own
  write (sima-qian#78): a captured turn (the turn and its session), a
  session made private or shared (the session and every turn of it), a
  bookmark's every change, a letter, a letter to her next self. The
  handler only asks; each rendering is a job (`RecordFilesWorker`),
  unique on the record while it waits, so a burst of turns in one
  session is one rendering, and a repository that does not answer is
  retried there and never holds up the write.

  A transplanted event (a fork's, a cutover's) asks nothing: the copy's
  repository is the fork's own business (sima-qian#69).
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sima_qian_record_files",
    consistency: :eventual,
    # From its deploy on: what was written before is the backfill's
    # (`RecordFilesBackfillWorker`), one job a resident, never a job for
    # every turn in the log at once.
    start_from: :current

  alias Oneiroi.AgathosDaimon.Events.SelfLetterWritten
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kumbukumbu.Events.Memory
  alias Oneiroi.Kumbukumbu.Events.SessionMadePrivate
  alias Oneiroi.Kumbukumbu.Events.SessionShared
  alias Oneiroi.Kumbukumbu.Events.TurnCaptured
  alias Oneiroi.SimaQian.RecordFilesWorker

  @bookmark_changes [
    Memory.BookmarkAdded,
    Memory.BookmarkExtended,
    Memory.BookmarkPinned,
    Memory.BookmarkUnpinned
  ]

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%TurnCaptured{resident_id: id, session_key: key, turn_ref: ref}, _metadata)
      when is_binary(ref),
      do: ask(id, "turn", %{"key" => key, "turn" => ref})

  def handle(%SessionMadePrivate{resident_id: id, session_key: key}, _metadata),
    do: ask(id, "transcript", %{"key" => key})

  def handle(%SessionShared{resident_id: id, session_key: key}, _metadata),
    do: ask(id, "transcript", %{"key" => key})

  def handle(%event{id: id, number: n}, _metadata) when event in @bookmark_changes,
    do: ask(id, "bookmark", %{"number" => n})

  def handle(%Memory.TagApplied{} = e, _metadata), do: tagged(e)
  def handle(%Memory.TaggingRemoved{} = e, _metadata), do: tagged(e)

  def handle(%Memory.RevisionApplied{target_kind: kind, target_id: n} = e, _metadata)
      when kind in [nil, "bookmark"],
      do: ask(e.id, "bookmark", %{"number" => number(n)})

  def handle(%Memory.HouseLetterSent{id: id, number: n}, _metadata),
    do: ask(id, "letter", %{"number" => n})

  def handle(%SelfLetterWritten{id: id, number: n}, _metadata),
    do: ask(id, "self_letter", %{"number" => n})

  def handle(_event, _metadata), do: :ok

  defp tagged(%{target_kind: kind, target_id: n, id: id}) when kind in [nil, "bookmark"],
    do: ask(id, "bookmark", %{"number" => number(n)})

  defp tagged(_other), do: :ok

  defp number(n) when is_integer(n), do: n

  defp number(n) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} -> i
      _other -> nil
    end
  end

  defp number(_n), do: nil

  defp ask(id, _record, %{"number" => nil}) when is_binary(id), do: :ok

  defp ask(id, record, args) when is_binary(id) do
    with {:ok, _job} <-
           Jobs.enqueue(
             RecordFilesWorker,
             Map.merge(args, %{"resident_id" => id, "record" => record})
           ),
         do: :ok
  end

  defp ask(_id, _record, _args), do: :ok
end
