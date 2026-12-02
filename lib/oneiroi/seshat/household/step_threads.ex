defmodule Oneiroi.Seshat.Household.StepThreads do
  @moduledoc """
  A succession's step threads as threads of its own workspace (seshat#119,
  janus#104; the witness, 2026-12-01, slice 8): `threads/step-pool`,
  `threads/step-questions` and `threads/step-c0` in its workspace's
  repository, ordinary threads the house's reads list and open, written
  here a line at a time for the succession: the platform's line for each
  of its step's events (janus#49's words, never an artifact's), and what
  is said there (a remark, a pass, a turn) under its speaker's name.

  Janus keeps the rounds: who is woken next is its decision, read from
  these entries; nothing written here starts a round of the house's or
  passes its beats. Each entry carries its place in the succession's
  stream (`seq`), and an entry already there under that place is not
  written again, so a replayed handler writes nothing twice.

  The room is never written here (janus#16, #54): only the three steps'
  ids are taken, and the seal guard refuses a room's or a deliberation's
  path besides (#115).

  Its public functions are reached through `Oneiroi.Seshat`.
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Workspace

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @trunk "trunk.md"
  @steps %{"pool" => "The pool", "questions" => "The questions", "c0" => "C0"}

  @doc "A step's thread's path in the workspace."
  @spec path(String.t()) :: String.t()
  def path(step), do: "threads/step-" <> step

  @doc """
  Writes one entry into a step's thread of a succession's workspace,
  opening the thread at its first: `entry` is `%{seq, kind, event, by,
  party, text}` and optionally `to_party`, `private`. Answers `:ok`, also
  when an entry with that `seq` is there already.
  """
  @spec write(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def write(workspace_id, step, entry) do
    with :ok <- step_ok(step),
         {:ok, w} <- open_workspace(workspace_id),
         {:ok, _view} <- Core.provision(w) do
      Files.locked(w, fn view -> append(view, w, step, entry) end)
    end
  end

  @doc """
  The entries of a step's thread, oldest first, as written: each `%{seq,
  kind, event, party, to_party, private, by, text, at}`. Read for the
  succession's own decisions (its rounds) and its readers, under no
  member: [] when the workspace or the thread is not there.
  """
  @spec entries(String.t(), String.t()) :: [map()]
  def entries(workspace_id, step) do
    with :ok <- step_ok(step),
         %Workspace{state: state} = w when state != "removed" <-
           Workspace.succession(workspace_id),
         {:ok, view} <- Files.view(w),
         {:ok, t} <- Files.load_thread(view, path(step)) do
      t.replies |> Enum.map(&shape/1) |> Enum.sort_by(& &1.seq)
    else
      _none -> []
    end
  end

  defp shape(%{meta: meta, body: body}),
    do: %{
      seq: int(meta["seq"]),
      kind: meta["entry"],
      event: meta["event"],
      party: blank(meta["party"]),
      to_party: blank(meta["to_party"]),
      private: meta["private"] == "true",
      by: meta["by"],
      text: String.trim(body),
      at: meta["at"]
    }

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
      {"posted_at", Files.iso(Clock.now())}
    ]

    body =
      "#{@steps[step]}'s thread of this succession: each of the step's events as the platform's line, " <>
        "and what is said here by name. Its rounds are the succession's own."

    [
      {:create, Path.join(thread, @trunk), Files.render(meta, body)}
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
        {"at", Files.iso(entry[:at] || Clock.now())},
        {"reply", Integer.to_string(number)}
      ] ++
        Files.optional("to_party", entry[:to_party]) ++
        if(entry[:private] == true, do: [{"private", "true"}], else: [])

    change = {:create, Files.reply_path(thread, number, by), Files.render(meta, entry.text)}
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

  # The three steps alone: the room is the succession's, never here.
  defp step_ok(step) when is_map_key(@steps, step), do: :ok

  defp step_ok(_step),
    do: {:error, Error.new(:seshat_workspace_sealed, :seshat_step_thread_sealed)}

  # Written while it is open; archived it is read as it was, removed gone.
  defp open_workspace(workspace_id) do
    case Workspace.succession(workspace_id) do
      %Workspace{state: "open"} = w -> {:ok, w}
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

  defp blank(""), do: nil
  defp blank(v), do: v
end
