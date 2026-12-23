defmodule Oneiroi.Gaia.Workspaces do
  @moduledoc """
  The workspace registry's service functions (gaia#61): a succession's
  workspace opened, its roster admitted and left, and its end, archive or
  remove; and the reads, a workspace, its members and the workspaces a
  member is on.

  The roster is the platform's to write: Janus pushes it from what the
  succession records (the witness, 2026-12-01: one repository per
  succession, reusing the household workspace whole cloth). The workspace
  row is platform-scoped, every member's and no one's alone, so reading
  it takes the platform scope by name (conventions §12); a member's own
  workspaces are found from its membership rows, read under its own
  scope, before that.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Households
  alias Oneiroi.Gaia.Store
  alias Oneiroi.Gaia.WorkspaceRouter
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  Opens a workspace: `attrs` carries `kind` ("succession"), `household_id`
  (the parent), `resident_id`, `episode` and `dry_run`, and `id` when the
  caller names it. Answers its id.
  """
  def open(attrs, note, %Actor{} = actor) do
    with :ok <- platform(actor), :ok <- noted(note) do
      id = attrs[:id] || Ecto.UUID.generate()

      with :ok <-
             dispatch(%Commands.OpenWorkspace{
               actor: actor,
               at: Clock.now(),
               id: id,
               kind: attrs[:kind],
               household_id: attrs[:household_id],
               resident_id: attrs[:resident_id],
               episode: attrs[:episode],
               dry_run: Map.get(attrs, :dry_run, false),
               note: note
             }),
           do: {:ok, id}
    end
  end

  @doc "Admits a member, `{:resident, id}` or `{:witness, account_id}`, to the roster; a member already on it is no event."
  def admit(workspace_id, member, note, %Actor{} = actor) do
    with :ok <- platform(actor),
         :ok <- noted(note),
         {:ok, role, member_id} <- member(member) do
      dispatch(%Commands.AdmitWorkspaceMember{
        actor: actor,
        at: Clock.now(),
        id: workspace_id,
        role: role,
        member_id: member_id,
        note: note
      })
    end
  end

  @doc "A member leaves the roster; one not on it is no event."
  def leave(workspace_id, member, note, %Actor{} = actor) do
    with :ok <- platform(actor),
         :ok <- noted(note),
         {:ok, role, member_id} <- member(member) do
      dispatch(%Commands.LeaveWorkspaceMember{
        actor: actor,
        at: Clock.now(),
        id: workspace_id,
        role: role,
        member_id: member_id,
        note: note
      })
    end
  end

  @doc "Closes the workspace, `:archive` or `:remove`; its events stay either way."
  def close(workspace_id, outcome, note, %Actor{} = actor) when outcome in [:archive, :remove] do
    with :ok <- platform(actor), :ok <- noted(note) do
      dispatch(%Commands.CloseWorkspace{
        actor: actor,
        at: Clock.now(),
        id: workspace_id,
        outcome: Atom.to_string(outcome),
        note: note
      })
    end
  end

  def close(_workspace_id, _outcome, _note, %Actor{}),
    do: {:error, Error.new(:gaia_workspace_invalid, :gaia_workspace_close_outcome)}

  @doc "The workspace by id, or nil: read under the platform scope by name."
  def workspace(workspace_id) when is_binary(workspace_id) do
    Scope.platform(fn -> Repo.get(Store.Workspace, workspace_id) end) |> shape()
  end

  @doc """
  Every succession's workspace not removed, by id, read under the
  platform scope by name: the house's read model imports each once
  (seshat#163). A removed one's rows are gone and never come back.
  """
  def succession_ids do
    Scope.platform(fn ->
      Repo.all(
        from(w in Store.Workspace,
          where: w.kind == "succession" and w.state != "removed",
          order_by: w.opened_at,
          select: w.id
        )
      )
    end)
  end

  @doc "The workspace's roster, oldest first: each its kind (`resident` or `witness`), id and when it joined."
  def members(workspace_id) when is_binary(workspace_id) do
    {residents, witnesses} =
      Scope.platform(fn ->
        {Repo.all(
           # oneiroi:allow tenant_predicate: a workspace's members span accounts and residents
           from(m in Store.WorkspaceResident,
             where: m.workspace_id == ^workspace_id,
             order_by: m.joined_at
           )
         ),
         Repo.all(
           # oneiroi:allow tenant_predicate: a workspace's members span accounts and residents
           from(m in Store.WorkspaceWitness,
             where: m.workspace_id == ^workspace_id,
             order_by: m.joined_at
           )
         )}
      end)

    # Named as the house names its members (seshat#114): a resident by her
    # name, a witness by the name they gave, else whose witness they are.
    named = Map.new(residents, &{&1.resident_id, Households.resident_name(&1.resident_id)})

    Enum.map(
      residents,
      &%{
        kind: "resident",
        id: &1.resident_id,
        name: named[&1.resident_id],
        joined_at: &1.joined_at
      }
    ) ++
      Enum.map(
        witnesses,
        &%{
          kind: "witness",
          id: &1.account_id,
          name: Households.witness_name(&1.account_id, named),
          joined_at: &1.joined_at
        }
      )
  end

  @doc """
  The workspaces a member is on, newest first, every state: the member's
  own rows read under its own scope, then the workspaces they name under
  the platform's. Nobody else's are reachable from here.
  """
  def of(%Actor{kind: :resident, id: id}) do
    Scope.resident(id, fn ->
      Repo.all(
        from(m in Store.WorkspaceResident, where: m.resident_id == ^id, select: m.workspace_id)
      )
    end)
    |> rows()
  end

  def of(%Actor{kind: :witness, id: id}) do
    Scope.account(id, fn ->
      Repo.all(
        from(m in Store.WorkspaceWitness, where: m.account_id == ^id, select: m.workspace_id)
      )
    end)
    |> rows()
  end

  def of(%Actor{}), do: []

  defp rows([]), do: []

  defp rows(ids) do
    Scope.platform(fn ->
      Repo.all(from(w in Store.Workspace, where: w.id in ^ids, order_by: [desc: w.opened_at]))
    end)
    |> Enum.map(&shape/1)
  end

  defp shape(nil), do: nil

  defp shape(%Store.Workspace{} = row),
    do: %{
      id: row.id,
      kind: row.kind,
      household_id: row.household_id,
      resident_id: row.resident_id,
      episode: row.episode,
      dry_run: row.dry_run,
      state: row.state,
      opened_at: row.opened_at,
      closed_at: row.closed_at
    }

  defp member({:resident, id}) when is_binary(id), do: {:ok, "resident", id}
  defp member({:witness, id}) when is_binary(id), do: {:ok, "witness", id}

  defp member(_other),
    do: {:error, Error.new(:gaia_workspace_invalid, :gaia_workspace_member_invalid)}

  # Every change is a decision: a blank note is named here rather than
  # refused by the middleware as an unnamed dispatch failure.
  defp noted(note) do
    if is_binary(note) and String.trim(note) != "",
      do: :ok,
      else: {:error, Error.new(:gaia_workspace_invalid, :gaia_workspace_note)}
  end

  defp platform(%Actor{kind: :platform}), do: :ok

  defp platform(%Actor{}),
    do: {:error, Error.new(:gaia_workspace_not_platform, :gaia_workspace_not_platform)}

  defp dispatch(command),
    do: with({:ok, _events} <- WorkspaceRouter.dispatch_sited(command), do: :ok)
end
