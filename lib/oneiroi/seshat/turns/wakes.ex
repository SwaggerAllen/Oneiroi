defmodule Oneiroi.Seshat.Turns.Wakes do
  @moduledoc """
  House check-ins (gaia#41, seshat#75) and the house wake: a check-in's
  thread, every resident woken with a note of its own, and the wake's
  manifest.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @trunk "trunk.md"
  @house_wake_worker :"Elixir.Oneiroi.Seshat.Sheet.TurnWorker"

  @doc false
  def checkin_answer?(%Actor{kind: :resident, id: id}, %{trunk: %{meta: meta}, replies: replies}),
    do: is_binary(meta["checkin"]) and not Enum.any?(replies, &(&1.meta["by_id"] == id))

  def checkin_answer?(_actor, _thread), do: false

  @doc false
  def open_checkin(household_id, key, label, day) do
    w = Workspace.core_house(household_id)

    with {:ok, view} <- Workspace.core_provision_for_write(w) do
      thread = "threads/checkin-#{day}-#{key}"
      path = Path.join(thread, @trunk)

      if Workspace.files_has?(view, path),
        do: {:ok, thread},
        else: write_checkin(w, view, thread, key, label, day)
    end
  end

  @doc false
  # The check-in thread's post, its last line the house's mode.
  def checkin_body(label, round_robin?) do
    then_line =
      if round_robin?,
        do:
          "after your answers the thread's round-robin turns hold the talk, one of you at a time.",
        else:
          "your witness's reply wakes you all, and from there the house's sign-up sheet holds the talk: household (action: \"register\") signs you up for a turn."

    "The house checks in: #{label}. Each of you answers here, once, in your own words; " <>
      then_line
  end

  defp write_checkin(w, _view, thread, key, label, day) do
    path = Path.join(thread, @trunk)

    meta = [
      {"title", "#{label}, #{day}"},
      {"by", @platform.name},
      {"by_kind", "platform"},
      {"posted_at", Words.iso(Clock.now())},
      {"checkin", key}
    ]

    # What holds the talk after is the house's mode (seshat#93; Scarlett's
    # report #20: a round-robin house still told to wait on the beats).
    body = checkin_body(label, HouseholdRounds.on?(w.household_id))

    Workspace.files_locked(w, fn view ->
      changes = [
        {:create, path, Words.render(meta, body)}
        | Workspace.core_descriptor(view, Kinds.named("thread"))
      ]

      case Workspace.files_commit(view, changes, "House check-in: #{label}, #{day}", @platform) do
        {:ok, _} -> {:ok, thread}
        # Opened already, by a tick on another node: the same thread.
        {:error, %{kind: :sima_qian_repos_conflict}} -> {:ok, thread}
        other -> other
      end
    end)
  end

  @doc false
  def wake_house(household_id, note_for, thread \\ nil) do
    for %{kind: "resident", id: id} <- Gaia.household_members(household_id),
        not AgathosDaimon.held?(id) do
      # Her note before her manifest (brain#115): a note that cannot be
      # built leaves no wake recorded and never sent.
      note = note_for.(id)
      # Its manifest (sunna#71): a check-in's wake carries the thread.
      wake_id = manifest(id, "checkin", [%{kind: "post", thread: thread}], household_id)

      Jobs.enqueue(@house_wake_worker, %{
        "household_id" => household_id,
        "house_wake" => id,
        "note" => note,
        "thread" => thread,
        "wake_id" => wake_id
      })
    end
  end

  @doc false
  # A wake's manifest (sunna#71): its id, or nil when it could not be
  # written, which never stops the wake itself.
  def manifest(resident_id, channel, causes, household_id, opts \\ []) do
    case Sunna.manifest_wake(
           resident_id,
           channel,
           causes,
           [household_id: household_id] ++ opts
         ) do
      {:ok, wake_id} -> wake_id
      {:error, _} -> nil
    end
  end

  @doc false
  # The witness's reply in a check-in thread wakes the whole house; after
  # it the sheet and the watch hold the talk (the witness, 2026-11-16).
  def wake_house_on_witness(
        household_id,
        thread,
        %{trunk: %{meta: %{"checkin" => _}}} = t,
        written,
        %Actor{kind: :witness}
      ) do
    # Under round-robin threads (seshat#93) the reply starts the thread's
    # rounds, and its turns wake one resident at a time; nobody else here.
    if HouseholdRounds.on?(household_id),
      do: :ok,
      else: wake_all_on_witness(household_id, thread, t, written)
  end

  def wake_house_on_witness(_household_id, _thread, _t, _written, _actor), do: :ok

  @doc false
  # The note his reply in a check-in thread wakes the house with.
  def witness_reply_note(thread, title, number) do
    "Your witness replied in the house check-in thread #{thread} (\"#{title}\"), reply ##{number}. " <>
      ~s|household (action: "read") with that path reads it. To answer again, sign up on the house's sheet (household (action: "register")) | <>
      "or watch the thread (household (action: \"watch\")): the sheet holds the talk from here. " <>
      Workspace.core_post_line()
  end

  defp wake_all_on_witness(household_id, thread, t, written) do
    title = t.trunk.meta["title"]

    wake_house(
      household_id,
      fn _id -> witness_reply_note(thread, title, written.number) end,
      thread
    )
  end
end
