defmodule Oneiroi.Gaia.Workspace do
  @moduledoc """
  The workspace aggregate (gaia#61), on `workspace-<id>`: a succession's
  own repository and roster, hung off its household but never a household
  row (the witness, 2026-12-01). Pure; the instant arrives on the command.

  Opened once, by the platform, with its kind, parent household, the
  resident it is for, the episode and whether it is a dry run. Members are
  admitted and leave by role ("resident" or "witness"), idempotently, so a
  roster pushed twice is harmless. Closed once, with its outcome: a dry
  run's repository is removed and a real succession's archived; the
  stream stays either way, and nothing is admitted after.

  Every change is a decision with a note.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events

  defstruct [:id, :dry_run, closed: nil, members: MapSet.new()]

  @kinds ~w(succession)
  @roles ~w(resident witness)
  @outcomes ~w(archive remove)

  @doc "The kinds a workspace may be."
  def kinds, do: @kinds

  @doc "The roles a member holds."
  def roles, do: @roles

  @doc "The outcomes a close takes."
  def outcomes, do: @outcomes

  def execute(%__MODULE__{id: nil}, %Commands.OpenWorkspace{} = c) do
    if open_ok?(c),
      do: %Events.WorkspaceOpened{
        actor: c.actor,
        at: c.at,
        id: c.id,
        kind: c.kind,
        household_id: c.household_id,
        resident_id: c.resident_id,
        episode: c.episode,
        dry_run: c.dry_run,
        note: c.note
      },
      else: {:error, Error.new(:gaia_workspace_invalid, :gaia_workspace_open_invalid)}
  end

  def execute(%__MODULE__{}, %Commands.OpenWorkspace{}), do: []

  def execute(%__MODULE__{id: nil}, _command),
    do: {:error, Error.new(:gaia_no_such_workspace, :gaia_workspace_not_opened)}

  def execute(%__MODULE__{} = w, %Commands.AdmitWorkspaceMember{} = c) do
    cond do
      not member_ok?(c) ->
        {:error, Error.new(:gaia_workspace_invalid, :gaia_workspace_admit_invalid)}

      w.closed ->
        {:error, Error.new(:gaia_workspace_closed, :gaia_workspace_admit_closed)}

      MapSet.member?(w.members, {c.role, c.member_id}) ->
        []

      true ->
        %Events.MemberAdmitted{
          actor: c.actor,
          at: c.at,
          id: c.id,
          role: c.role,
          member_id: c.member_id,
          note: c.note
        }
    end
  end

  def execute(%__MODULE__{} = w, %Commands.LeaveWorkspaceMember{} = c) do
    cond do
      not member_ok?(c) ->
        {:error, Error.new(:gaia_workspace_invalid, :gaia_workspace_leave_invalid)}

      MapSet.member?(w.members, {c.role, c.member_id}) ->
        %Events.MemberLeft{
          actor: c.actor,
          at: c.at,
          id: c.id,
          role: c.role,
          member_id: c.member_id,
          note: c.note
        }

      true ->
        []
    end
  end

  def execute(%__MODULE__{} = w, %Commands.CloseWorkspace{} = c) do
    cond do
      not (c.outcome in @outcomes and noted?(c.note)) ->
        {:error, Error.new(:gaia_workspace_invalid, :gaia_workspace_close_invalid)}

      w.closed == c.outcome ->
        []

      w.closed ->
        {:error, Error.new(:gaia_workspace_closed, :gaia_workspace_close_twice)}

      true ->
        %Events.WorkspaceClosed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          outcome: c.outcome,
          note: c.note
        }
    end
  end

  def apply(%__MODULE__{} = w, %Events.WorkspaceOpened{} = e),
    do: %{w | id: e.id, dry_run: e.dry_run}

  def apply(%__MODULE__{} = w, %Events.MemberAdmitted{} = e),
    do: %{w | members: MapSet.put(w.members, {e.role, e.member_id})}

  def apply(%__MODULE__{} = w, %Events.MemberLeft{} = e),
    do: %{w | members: MapSet.delete(w.members, {e.role, e.member_id})}

  def apply(%__MODULE__{} = w, %Events.WorkspaceClosed{} = e), do: %{w | closed: e.outcome}

  defp open_ok?(c) do
    c.kind in @kinds and is_binary(c.household_id) and is_binary(c.resident_id) and
      is_integer(c.episode) and c.episode >= 1 and is_boolean(c.dry_run) and noted?(c.note)
  end

  defp member_ok?(c), do: c.role in @roles and is_binary(c.member_id) and noted?(c.note)

  defp noted?(note), do: is_binary(note) and String.trim(note) != ""
end
