defmodule Oneiroi.Repo.Migrations.ApsuOrphanSubscriptions do
  use Ecto.Migration

  # Positions left by handlers since renamed or removed (apsu#102):
  # `gaia_stewardship` (now `gaia_witnessing`), `kumbukumbu_edges` (now
  # its numbered generations), `proteus_bridge` (Honcho retired,
  # proteus#20) and `janus_workspace` (now the threads projector, janus
  # #54). Nothing runs under these names, so each read as the whole log
  # behind on GET /v1/ops/subscriptions. Exactly these names, nothing
  # else of the table.
  @names ~w(gaia_stewardship kumbukumbu_edges proteus_bridge janus_workspace)

  def up do
    names = Enum.map_join(@names, ", ", &"'#{&1}'")
    execute("DELETE FROM eventstore.subscriptions WHERE subscription_name IN (#{names})")
  end

  # A position of a handler that no longer exists is not restored.
  def down, do: :ok
end
