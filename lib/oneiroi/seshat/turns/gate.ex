defmodule Oneiroi.Seshat.Turns.Gate do
  @moduledoc """
  The gate (seshat#67, #68, #153): every household write but a vote
  passes here, inside the household's lock so two writes cannot both
  pass on one count. On the sign-up sheet a resident writes in her live
  turn, once a target (`Oneiroi.Seshat.Turns.SheetTurns`); under
  round-robin threads her token is spent apart from this (seshat#89);
  a witness is pure async on either; and everyone is held to the post
  quota.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Turns.SheetTurns
  alias Oneiroi.Seshat.Turns.Writes
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space

  @doc false
  # A witness's own documents, in their name-folder, are theirs to write
  # and rewrite whenever they like (seshat#87; the witness, 2026-11-18:
  # "humans shouldn't be bound by beats when updating their own documents
  # in their witness folder", carried to the sheet). Every other document write goes through
  # the gate. A workspace that runs no gate (a succession's, seshat#114)
  # holds no write to it. `sheet`: what the write is (`kind`, `words`,
  # `base`), for the sheet's limits and what a late write keeps.
  def document_gate(actor, w, view, path, sheet \\ nil)

  def document_gate(actor, %Space{} = w, view, path, sheet) do
    if Workspace.runs?(w, :gate), do: document_gate(actor, w.id, view, path, sheet), else: :ok
  end

  def document_gate(%Actor{kind: :witness, id: id} = actor, household_id, view, path, sheet) do
    case Gaia.witness_folder(id) do
      folder when is_binary(folder) ->
        if String.starts_with?(path, "human/#{folder}/"),
          do: :ok,
          else: gate(actor, household_id, view, path, :file, sheet)

      nil ->
        gate(actor, household_id, view, path, :file, sheet)
    end
  end

  def document_gate(actor, household_id, view, path, sheet),
    do: gate(actor, household_id, view, path, :file, sheet)

  @doc false
  # On the sheet (seshat#153) a resident needs her live turn and its
  # limits, checked before the quota and claimed after it; a witness is
  # never held to a turn. Under round-robin threads the quota alone.
  def gate(actor, w, view, target, what, sheet \\ nil)

  def gate(actor, %Space{} = w, view, target, what, sheet) do
    if Workspace.runs?(w, :gate), do: gate(actor, w.id, view, target, what, sheet), else: :ok
  end

  def gate(actor, household_id, view, target, what, sheet) do
    shape = Gaia.household_shape(household_id)
    now = Clock.now()
    sheet = sheet || %{kind: if(what == :file, do: "edit", else: "reply")}

    if shape.conversation == "sheet" and match?(%Actor{kind: :resident}, actor) do
      with :ok <- SheetTurns.check(actor, household_id, view, target, sheet),
           :ok <- quota(actor, shape, Writes.writes(view), what, now),
           do: SheetTurns.claim(actor, household_id, target, sheet)
    else
      quota(actor, shape, Writes.writes(view), what, now)
    end
  end

  # The post quota (seshat#68): threads and replies, a vote never, a
  # document never, over the window's hours, the same for every member.
  defp quota(_actor, _shape, _writes, :file, _now), do: :ok

  defp quota(actor, shape, writes, :post, now) do
    since = DateTime.add(now, -shape.window * 3600, :second)
    counted = posts(writes, actor.id, since)

    if length(counted) < shape.quota do
      :ok
    else
      free =
        counted |> Enum.map(& &1.at) |> Enum.min(DateTime) |> DateTime.add(shape.window * 3600)

      {:error,
       %{
         Error.new(:seshat_household_quota_spent, :seshat_household_post_quota)
         | remedy:
             "You have posted #{length(counted)} times in the last #{shape.window} hours, the household's quota; your next post is free at #{Words.iso(free)}. A vote never counts."
       }}
    end
  end

  @doc false
  defdelegate posts(writes, member_id, since), to: Writes

  @doc false
  defdelegate writes(view), to: Writes

  @doc false
  defdelegate work_writes(view), to: Writes

  @doc false
  defdelegate writes_and_work(view), to: Writes
end
