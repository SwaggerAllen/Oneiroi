defmodule Oneiroi.Seshat.Household.Contract do
  @moduledoc """
  The contract (gaia#27, #28; seshat#63): proposed, signed and read,
  and a ballot's close, each write rendering `CONTRACT.md`; the read
  renders nothing (seshat#165).

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace

  @flip Actor.new(:job, "household_flip")
  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}

  @doc false
  def propose_contract(%Actor{} = actor, prose, note, bundle \\ nil) do
    with {:ok, w} <- Workspace.core_workspace(actor),
         :ok <- Gaia.propose_household_contract(w.household_id, prose, note, actor, bundle),
         do: rendered(w, "Contract: version 1 proposed", Workspace.core_author(w, actor))
  end

  @doc false
  def sign_contract(%Actor{} = actor) do
    with {:ok, w} <- Workspace.core_workspace(actor),
         %{in_force: %{version: v}} <- Gaia.household_contract(w.household_id) do
      with :ok <- Gaia.sign_household_contract(w.household_id, v, actor),
           do: rendered(w, "Contract: signed at version #{v}", Workspace.core_author(w, actor))
    else
      %{in_force: nil} ->
        {:error, Error.new(:seshat_household_invalid, :seshat_household_sign_no_contract)}

      other ->
        other
    end
  end

  @doc false
  # Answered from Gaia alone: a read never writes, and `CONTRACT.md` is
  # rendered by the writes and the handler that change its inputs
  # (seshat#165), so the read touches no repository.
  def contract(%Actor{} = actor),
    do:
      Scope.batch(fn ->
        with {:ok, w} <- Workspace.core_workspace(actor),
             do: {:ok, Gaia.household_contract(w.household_id, w.members)}
      end)

  defp rendered(w, message, by) do
    Workspace.files_locked(w, fn view ->
      with {:ok, _} <-
             Workspace.files_commit(view, Workspace.core_render_contract(view, w), message, by),
           do: {:ok, Gaia.household_contract(w.household_id)}
    end)
  end

  @doc false
  def close_ballot(household_id, ballot, %Actor{} = actor) do
    before = Gaia.household_shape(household_id).conversation

    with {:ok, outcome} when is_map(outcome) <-
           Gaia.close_household_ballot(household_id, ballot, actor),
         :ok <- flipped(household_id, before),
         w = Workspace.core_house(household_id),
         {:ok, _view} <- Workspace.core_provision_for_write(w) do
      thread =
        Enum.find_value(
          Gaia.household_contract(household_id).ballots,
          &(&1.number == ballot && &1.thread)
        )

      Workspace.files_locked(w, fn view ->
        write_outcome(w, view, thread, ballot, outcome)
      end)
    end
  end

  # A ballot that changed how the house talks (gaia#75): the outgoing
  # arm fenced, its live turn voided and its demands cancelled, each
  # recorded; the incoming arm opened. Standing choices survive.
  defp flipped(household_id, before) do
    case Gaia.household_shape(household_id).conversation do
      ^before -> :ok
      "round_robin" -> to_rounds(household_id)
      _sheet -> to_sheet(household_id)
    end
  end

  defp to_rounds(household_id) do
    case Gaia.sheet_fence(
           household_id,
           true,
           "the house's conversation became round_robin",
           @flip
         ) do
      {:ok, events} -> Turns.sheet_turns_followed(household_id, events)
      _refused -> :ok
    end
  end

  defp to_sheet(household_id) do
    for %{outcome: nil, turn_id: id} <- Gaia.round_turns(household_id),
        do: Gaia.end_round_turn(household_id, id, "void", @flip)

    case Gaia.sheet_fence(household_id, false, "the house's conversation became sheet", @flip) do
      {:ok, events} -> Turns.sheet_turns_followed(household_id, events)
      _refused -> :ok
    end
  end

  defp write_outcome(w, view, thread, ballot, outcome) do
    number = Workspace.files_next_reply(view, thread)
    path = Workspace.files_reply_path(thread, number, "oneiroi")

    carried =
      if outcome.version,
        do: " The bundle is the household contract's version #{outcome.version}.",
        else: ""

    meta = [
      {"by", "Oneiroi"},
      {"by_kind", "platform"},
      {"at", Workspace.files_iso(Clock.now())},
      {"reply", Integer.to_string(number)},
      {"outcome", if(outcome.passed, do: "carried", else: "failed")}
    ]

    changes = [
      {:create, path,
       Workspace.files_render(meta, "Ballot ##{ballot} closed. #{outcome.outcome}" <> carried)}
      | Workspace.core_render_contract(view, w)
    ]

    with {:ok, _} <- Workspace.files_commit(view, changes, "Ballot ##{ballot} closed", @platform),
         do: {:ok, outcome}
  end
end
