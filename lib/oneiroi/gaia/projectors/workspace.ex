defmodule Oneiroi.Gaia.Projectors.Workspace do
  @moduledoc "Folds the workspace streams (gaia#61) into the workspace row and its two kinds of membership."
  # Eventual (conventions §16, apsu#39): added to a long log, its replay
  # must not hold strong dispatches. Caught up in production and locked in
  # priv/subscriptions.lock; its start is left as it is.
  use Oneiroi.Projection, name: "gaia_workspace", consistency: :eventual

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Store.{Workspace, WorkspaceResident, WorkspaceWitness}

  fold(%Events.WorkspaceOpened{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :workspace,
      %Workspace{
        id: e.id,
        kind: e.kind,
        household_id: e.household_id,
        resident_id: e.resident_id,
        episode: e.episode,
        dry_run: e.dry_run,
        state: "open",
        opened_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:id]
    )
  end)

  fold(%Events.MemberAdmitted{role: "witness"} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :witness,
      %WorkspaceWitness{workspace_id: e.id, account_id: e.member_id, joined_at: e.at},
      on_conflict: :nothing,
      conflict_target: [:workspace_id, :account_id]
    )
  end)

  fold(%Events.MemberAdmitted{role: "resident"} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :resident,
      %WorkspaceResident{workspace_id: e.id, resident_id: e.member_id, joined_at: e.at},
      on_conflict: :nothing,
      conflict_target: [:workspace_id, :resident_id]
    )
  end)

  fold(%Events.MemberLeft{role: "witness"} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :witness,
      from(m in WorkspaceWitness, where: m.workspace_id == ^e.id and m.account_id == ^e.member_id)
    )
  end)

  fold(%Events.MemberLeft{role: "resident"} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :resident,
      from(m in WorkspaceResident,
        where: m.workspace_id == ^e.id and m.resident_id == ^e.member_id
      )
    )
  end)

  fold(%Events.WorkspaceClosed{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :closed, from(w in Workspace, where: w.id == ^e.id),
      set: [state: state(e.outcome), closed_at: e.at]
    )
  end)

  defp state("archive"), do: "archived"
  defp state("remove"), do: "removed"
end
