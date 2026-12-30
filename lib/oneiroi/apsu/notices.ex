defmodule Oneiroi.Apsu.Notices do
  @moduledoc """
  Change notices (apsu#24): after a projection commits, the client is
  told which of a resident's records changed, never the data, so a
  mounted screen refetches only what moved (design/ui-server-work.md
  S1). A notice is `%{kind, stream, ref, position}`:

  - `kind` is the event's short name (`BookmarkAdded`);
  - `stream` is its stream with the resident's id taken out, as the
    export names it (`memory`, `conversation-<key>`); a house queue
    task's own stream is named `queue`, as all of the queue was before
    its tasks had streams of their own (sunna#124);
  - `ref` is the record the event names (its number, path, key or day),
    or nil;
  - `position` is the event's place in the store's global order, the
    cursor a client keeps and resumes from;
  - `changed`, only where the fold names it, is which reads the change
    reaches, from a closed list the client's table maps (apsu#98): a
    notice without it reaches everything its stream shows;
  - `revision`, only beside `changed`, is the version the change
    wrote, so a client already holding it reads nothing again.

  `projected/3` is called by every projector after its transaction
  commits (`Oneiroi.Projection`), so a notice never runs ahead of the
  row it announces. An event several projectors fold is announced once
  by each; the client coalesces on `position`. A stream that is not a
  resident's, or whose prefix is sealed (the regression stream,
  eunomia#12; a house resident's coverage, seshat#155, keyed by the
  house before her), is never announced. Nothing here may stop a projector:
  any failure is swallowed and logged.

  `since/2` replays what a resident missed from a cursor, reading the
  store's global order forward. Past `@scan` events read or `@cap`
  notices found it answers `:reset`, and the client refetches whatever
  it shows. It reads `APSU_EVENT_READ_BATCH` events at a time and keeps
  only the notices, each copied out of its event, so a replay holds one
  small batch of decoded events, never the whole scan (apsu#24).
  """

  require Logger

  alias Oneiroi.Apsu.Error
  alias Oneiroi.Apsu.PubSub

  @uuid ~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/
  @sealed ~w(regression coverage)
  # A stream announced under another's name: a house queue task's own
  # stream (sunna#124) is the queue's, as it was before the split, so a
  # page that follows the queue hears every move on its tasks.
  @named_as %{"task" => "queue"}
  @ref_fields [:number, :path, :key, :day, :session_key]

  # Bounds, guesses not measured: how far a replay reads the global
  # order, and how many notices it hands back, before saying reset.
  @scan 5_000
  @cap 500

  @type notice :: %{
          required(:kind) => String.t(),
          required(:stream) => String.t(),
          required(:ref) => String.t() | nil,
          required(:position) => non_neg_integer(),
          optional(:changed) => [String.t()],
          optional(:revision) => String.t()
        }

  # What a fold may say a change reaches (apsu#98): `changes.notice`,
  # its own step's answer, `%{changed: [...], revision: ...}`. Anything
  # else in it is dropped, so a notice still never carries a record.
  @named ~w(backlog tasks)

  @doc """
  Announces a folded event to its resident's subscribers; always :ok.
  `changes` is the fold's committed steps: where one named `:notice`
  says which reads the change reaches (apsu#98), the notice says so.
  """
  @spec projected(String.t(), struct(), map(), map()) :: :ok
  def projected(_projection, event, metadata, changes \\ %{}) do
    with stream when is_binary(stream) <- Map.get(metadata, :stream_id),
         {:ok, resident_id, name} <- owner(stream),
         position when is_integer(position) <- Map.get(metadata, :event_number) do
      notice = event |> notice(name, position) |> named(changes)
      PubSub.broadcast(:apsu, :notices, {resident_id, notice})
    else
      _not_a_resident_stream -> :ok
    end
  rescue
    # A notice is a convenience; the row is already committed. Named in
    # the log by its class, never raised into the projector (apsu#21).
    exception ->
      e = Error.caught(:apsu_notice_failed, :apsu_notices_projected, exception)
      Logger.warning("apsu: a change notice was not sent", Oneiroi.Error.metadata(e))
      :ok
  end

  @doc """
  The notices for `resident_id` after `position`, oldest first, or
  `:reset` when the gap is too wide to replay.
  """
  @spec since(String.t(), non_neg_integer()) :: {:ok, [notice()]} | :reset
  def since(resident_id, position) when is_integer(position) and position >= 0 do
    batch = Oneiroi.Config.fetch!(:apsu, :event_read_batch)

    (position + 1)
    |> Oneiroi.EventStore.stream_all_forward(read_batch_size: batch)
    |> Enum.reduce_while({0, 0, []}, &replay(resident_id, &1, &2))
    |> case do
      :reset -> :reset
      {_read, _count, found} -> {:ok, Enum.reverse(found)}
    end
  end

  # One event of a replay: past the scan or the cap it is a reset;
  # otherwise its notice, if it is hers, is kept and the event let go.
  defp replay(_resident_id, _recorded, {@scan, _count, _found}), do: {:halt, :reset}

  defp replay(resident_id, recorded, {read, count, found}) do
    case owner(recorded.stream_uuid) do
      {:ok, ^resident_id, _name} when count == @cap ->
        {:halt, :reset}

      {:ok, ^resident_id, name} ->
        # Copied, so a kept notice never holds its decoded event's binary.
        notice = notice(recorded.data, :binary.copy(name), recorded.event_number)
        {:cont, {read + 1, count + 1, [%{notice | ref: copy(notice.ref)} | found]}}

      _another ->
        {:cont, {read + 1, count, found}}
    end
  end

  defp copy(nil), do: nil
  defp copy(ref), do: :binary.copy(ref)

  @doc "The store's latest global position, or 0 for an empty store."
  @spec head() :: non_neg_integer()
  def head do
    case -1 |> Oneiroi.EventStore.stream_all_backward(read_batch_size: 1) |> Enum.take(1) do
      [recorded] -> recorded.event_number
      [] -> 0
    end
  end

  # Notices sent with no event stream behind them, named where they are
  # sent: her own threads written (seshat#106) and a succession
  # workspace's documents (seshat#114).
  @direct ~w(threads workspace)

  @doc """
  Every stream name a notice can carry, sorted: each aggregate router's
  prefix as `owner/1` names it (sealed ones left out, a task's as the
  queue's), and the notices sent with no stream. The client's table of
  what each one invalidates is held to this list (apsu#46).
  """
  @spec streams() :: [String.t()]
  def streams do
    {:ok, modules} = :application.get_key(:oneiroi, :modules)

    for(
      m <- modules,
      Code.ensure_loaded?(m),
      function_exported?(m, :__stream_prefix__, 0),
      name = String.trim_trailing(m.__stream_prefix__(), "-"),
      name not in @sealed,
      do: Map.get(@named_as, name, name)
    )
    |> Enum.concat(@direct)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "Whose stream this is, and its name with the resident's id taken out."
  @spec owner(String.t()) :: {:ok, String.t(), String.t()} | :none
  def owner(stream_uuid) do
    with [resident_id] <- Regex.run(@uuid, stream_uuid),
         [prefix | _] <- String.split(stream_uuid, "-" <> resident_id, parts: 2),
         name = String.trim_trailing(prefix, "-"),
         false <- name == "" or hd(String.split(name, "-")) in @sealed do
      {:ok, resident_id, Map.get(@named_as, name, name)}
    else
      _ -> :none
    end
  end

  defp notice(event, stream, position) do
    %{kind: kind(event), stream: stream, ref: ref(event), position: position}
  end

  # Which reads the change reaches, when its fold said (apsu#98): only
  # names from the closed list, and its revision only beside them.
  defp named(notice, %{notice: %{changed: [_ | _] = changed} = said}) do
    case Enum.filter(changed, &(&1 in @named)) do
      [] ->
        notice

      names ->
        notice
        |> Map.put(:changed, Enum.uniq(names))
        |> then(
          &if(is_binary(said[:revision]), do: Map.put(&1, :revision, said.revision), else: &1)
        )
    end
  end

  defp named(notice, _changes), do: notice

  @doc "The names a notice's `changed` can carry (apsu#98), for the client's table."
  @spec changed_names() :: [String.t()]
  def changed_names, do: @named

  defp kind(%{__struct__: module}), do: module |> Module.split() |> List.last()
  defp kind(_data), do: nil

  defp ref(%{} = event) do
    Enum.find_value(@ref_fields, fn field ->
      case Map.get(event, field) || Map.get(event, Atom.to_string(field)) do
        nil -> nil
        value when is_binary(value) -> value
        value when is_integer(value) -> Integer.to_string(value)
        _other -> nil
      end
    end)
  end
end
