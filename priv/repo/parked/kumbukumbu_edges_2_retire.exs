# PARKED (kumbukumbu#129): not a migration yet, and never run from here.
# The clean-up after the edges' rebuild is swapped in. Move it into
# priv/repo/migrations under a fresh timestamp, in the same change that
# removes `Oneiroi.Kumbukumbu.Edges.Projectors.Edges` and its lock entry, and
# only once `KUMBUKUMBU_EDGES_REBUILD=swapped` has held in production:
# until then generation 2 is the way back (`on`), and dropping it here
# would leave the live projection writing into tables that are gone.
defmodule Oneiroi.Repo.Migrations.KumbukumbuEdges2Retire do
  use Ecto.Migration

  # Generation 2 of the edges, `kumbukumbu_edges_2`'s, retired: the
  # tables it folded, its idempotency row, and its position in the event
  # store, so GET /v1/ops/subscriptions stops listing a subscription that
  # no longer runs (its lag would grow for ever).
  def up do
    drop(table(:kumbukumbu_citation_edge))
    drop(table(:kumbukumbu_edge_source))
    drop(table(:kumbukumbu_edge_turn))
    drop(table(:kumbukumbu_edge))
    execute("DELETE FROM projection_versions WHERE projection_name = 'kumbukumbu_edges_2'")

    execute(
      "DELETE FROM eventstore.subscriptions WHERE subscription_name = 'kumbukumbu_edges_2'"
    )
  end

  # Generation 2 is not rebuilt by a rollback: its tables would come back
  # empty and nothing would fold them.
  def down, do: raise(Ecto.MigrationError, "kumbukumbu_edges_2 is retired; it is not restored")
end
