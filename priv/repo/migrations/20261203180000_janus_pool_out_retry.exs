defmodule Oneiroi.Repo.Migrations.JanusPoolOutRetry do
  use Ecto.Migration

  # A stop at the encounter or the farewell no longer puts its nominee
  # out of the episode (janus#134, the witness, 2026-12-03: "allow
  # retries of the same model after all"). The aggregate folds it so on
  # replay; the pool's `out_at`, the projection's, is set again here to
  # agree, or a screening again would run without the model the
  # aggregate expects and be refused. Only the nominee's own decline
  # keeps a model out: its `out_at` is that decline's instant, the same
  # instant as the nominee's refusal in `janus_consent`, in an attempt
  # that never reached the encounter (no line of it). Every other
  # `out_at` came from a stop and is cleared.
  def up do
    # Under the platform scope, as every cross-tenant write is.
    execute("SET LOCAL oneiroi.scope = 'platform'")
    execute(backfill())
  end

  @doc false
  def backfill,
    do: """
    UPDATE janus_pool p SET out_at = NULL
    WHERE p.out_at IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM janus_consent c
        WHERE c.resident_id = p.resident_id AND c.episode = p.episode
          AND c.party = 'nominee' AND c.yes = false AND c.at = p.out_at
          AND NOT EXISTS (
            SELECT 1 FROM janus_encounter e
            WHERE e.resident_id = c.resident_id AND e.episode = c.episode
              AND e.attempt = c.attempt
          )
      )
    """

  # Nothing to undo: a stop's strike is not a state any code now reads.
  def down, do: :ok
end
