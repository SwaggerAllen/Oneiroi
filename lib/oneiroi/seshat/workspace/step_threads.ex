defmodule Oneiroi.Seshat.Workspace.StepThreads do
  @moduledoc """
  A succession's step threads as threads of its own workspace (seshat#119,
  janus#104; the witness, 2026-12-01, slice 8): `threads/step-pool`,
  `threads/step-questions` and `threads/step-c0` in its workspace's
  repository, ordinary threads the house's reads list and open, written
  here a line at a time for the succession: the platform's line for each
  of its step's events (janus#49's words, never an artifact's).

  What is said there is said as anywhere in a workspace, an ordinary
  reply under the house's rounds (seshat#122, janus#126): only the
  platform's lines are written here. Each carries its place in the
  succession's stream (`seq`), and a line already there under that place
  is not written again, so a replayed handler writes nothing twice. The
  thread's entries are read from the thread itself (seshat#125), each by
  its reply's number: the platform's lines, the remarks, passes and
  turns written before (a private one's words were never written), and
  every reply since, a reply sent to one resident a turn.

  The room is never written here (janus#16, #54): only the steps' ids
  above are taken, and the seal guard refuses a room's, a deliberation's,
  a judging's or an encounter's path besides (#115, #126).

  Its public functions are reached through `Oneiroi.Seshat`.
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.Space

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @trunk "trunk.md"
  # Every step with a thread (janus#138, seshat#126): judging and the
  # encounter have none, and the room is never here.
  @steps %{
    "pool" => "The pool",
    "questions" => "The questions",
    "c0" => "C0",
    "judges" => "The judges",
    "screening" => "Screening",
    "results" => "The results",
    "evidence" => "Her evidence and nomination",
    "farewell" => "The farewell",
    "outcome" => "The outcome"
  }

  @doc "The steps a succession's workspace holds a thread for (seshat#126)."
  @spec steps() :: [String.t()]
  def steps, do: Map.keys(@steps)

  @doc "A step's thread's path in the workspace."
  @spec path(String.t()) :: String.t()
  def path(step), do: "threads/step-" <> step

  @doc """
  Writes one platform line into a step's thread of a succession's
  workspace, opening the thread at its first: `entry` is `%{seq, kind,
  event, by, party, text}` and optionally `to_party`. Answers `:ok`, also
  when an entry with that `seq` is there already.
  """
  @spec write(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def write(workspace_id, step, entry) do
    with :ok <- step_ok(step),
         {:ok, w} <- open_workspace(workspace_id),
         {:ok, _view} <- Core.provision_for_write(w) do
      Files.locked(w, fn view -> append(view, w, step, entry) end)
    end
  end

  @doc """
  Opens a step's thread in an open succession's workspace (seshat#125),
  its trunk the platform's: so the first thing said there has a thread
  to be said in. `:ok` when it is there already.
  """
  @spec open(String.t(), String.t()) :: :ok | {:error, term()}
  def open(workspace_id, step) do
    with :ok <- step_ok(step),
         {:ok, w} <- open_workspace(workspace_id),
         {:ok, _view} <- Core.provision_for_write(w) do
      Files.locked(w, &opened(&1, path(step), step))
    end
  end

  defp opened(view, thread, step) do
    if Files.has?(view, Path.join(thread, @trunk)),
      do: :ok,
      else:
        committed(Files.commit(view, trunk(view, thread, step), "#{thread} opened", @platform))
  end

  defp committed({:ok, _}), do: :ok
  defp committed(failed), do: failed

  @doc """
  The entries of a step's thread, oldest first, read from the thread
  itself (seshat#125): each `%{seq, number, kind, event, party,
  to_party, withheld, by, text, at}`, `seq` and `number` its reply's
  number. A platform line is
  `event`; an earlier remark, pass or turn its own kind (`withheld` for an
  old turn whose words were kept out); a reply since is a `remark`, or a
  `turn` when it was sent to one resident, its event `Replied`. Under no member: empty entries when the
  workspace or the thread is not there. The read names its path and commit only for an existing workspace thread (janus/workspace#4).
  """
  @spec entries(String.t(), String.t()) :: map()
  def entries(workspace_id, step) do
    with :ok <- step_ok(step),
         %Space{state: state} = w when state != "removed" <-
           Space.succession(workspace_id),
         {:ok, result} <- Files.at_head(w, &read_step(&1, &2, path(step))) do
      result
    else
      _none -> %{entries: []}
    end
  end

  defp read_step(view, commit, thread) do
    with {:ok, t} <- Files.load_thread(view, thread) do
      entries = t.replies |> Enum.map(&shape/1) |> Enum.sort_by(& &1.seq)
      {:ok, %{entries: entries, path: thread, commit: commit}}
    end
  end

  # A line written for the succession: its own kind, by its party.
  defp shape(%{meta: %{"entry" => kind} = meta, body: body}) when is_binary(kind),
    do: %{
      seq: int(meta["reply"]),
      number: int(meta["reply"]),
      kind: kind,
      event: meta["event"],
      party: blank(meta["party"]),
      to_party: blank(meta["to_party"]),
      withheld: meta["private"] == "true",
      by: meta["by"],
      text: String.trim(body),
      at: meta["at"]
    }

  # A reply as any in a workspace (seshat#122): sent to one, a turn.
  defp shape(%{meta: meta, body: body}),
    do: %{
      seq: int(meta["reply"]),
      number: int(meta["reply"]),
      kind: if(blank(meta["to"]), do: "turn", else: "remark"),
      event: "Replied",
      party: party(meta),
      to_party: blank(meta["to"]),
      withheld: false,
      writing_turn: meta["written_in"],
      by: meta["by"],
      text: String.trim(body),
      at: meta["at"]
    }

  defp party(%{"by_kind" => kind, "by_id" => id}) when kind in ["resident", "witness"],
    do: "#{kind}:#{id}"

  defp party(_meta), do: nil

  defp append(view, w, step, entry) do
    thread = path(step)

    cond do
      Files.has?(view, Path.join(thread, @trunk)) and written?(view, thread, entry.seq) ->
        :ok

      Files.has?(view, Path.join(thread, @trunk)) ->
        commit(view, w, thread, entry, [])

      true ->
        commit(view, w, thread, entry, trunk(view, thread, step))
    end
  end

  defp written?(view, thread, seq) do
    case Files.load_thread(view, thread) do
      {:ok, t} -> Enum.any?(t.replies, &(int(&1.meta["seq"]) == seq))
      _none -> false
    end
  end

  defp trunk(view, thread, step) do
    meta = [
      {"title", @steps[step]},
      {"by", @platform.name},
      {"by_kind", "platform"},
      {"step", step},
      {"posted_at", Words.iso(Clock.now())}
    ]

    body =
      "#{@steps[step]}'s thread of this succession: each of the step's events as the platform's line, " <>
        "and what is said here by name. Its rounds are the succession's own."

    [
      {:create, Path.join(thread, @trunk), Words.render(meta, body)}
      | Core.descriptor(view, Kinds.named("thread"))
    ]
  end

  defp commit(view, w, thread, entry, opening) do
    number = Files.next_reply(view, thread)
    by = entry[:by] || @platform.name

    meta =
      [
        {"by", by},
        {"by_kind", by_kind(entry[:party])},
        {"entry", entry.kind},
        {"event", entry.event},
        {"party", entry[:party] || ""},
        {"seq", Integer.to_string(entry.seq)},
        {"at", Words.iso(entry[:at] || Clock.now())},
        {"reply", Integer.to_string(number)}
      ] ++
        Words.optional_field("to_party", entry[:to_party])

    change = {:create, Words.reply_path(thread, number, by), Words.render(meta, entry.text)}
    author = if entry.kind == "event", do: @platform, else: Core.author(w, actor(entry[:party]))

    case Files.commit(view, opening ++ [change], "#{thread} ##{number}", author) do
      {:ok, _} -> :ok
      failed -> failed
    end
  end

  defp actor("resident:" <> id), do: Oneiroi.Actor.new(:resident, id)
  defp actor("witness:" <> id), do: Oneiroi.Actor.new(:witness, id)
  defp actor(_none), do: Oneiroi.Actor.platform()

  defp by_kind("resident:" <> _), do: "resident"
  defp by_kind("witness:" <> _), do: "witness"
  defp by_kind(_none), do: "platform"

  # The steps above alone: the room is the succession's, never here.
  defp step_ok(step) when is_map_key(@steps, step), do: :ok

  defp step_ok(_step),
    do: {:error, Error.new(:seshat_workspace_sealed, :seshat_step_thread_sealed)}

  # Written while it is open; archived it is read as it was, removed gone.
  defp open_workspace(workspace_id) do
    case Space.succession(workspace_id) do
      %Space{state: "open"} = w -> {:ok, w}
      _closed -> {:error, Error.new(:seshat_workspace_removed, :seshat_step_thread_closed)}
    end
  end

  defp int(nil), do: 0

  defp int(v) do
    case Integer.parse(to_string(v)) do
      {n, _} -> n
      :error -> 0
    end
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(v), do: v
end
