defmodule Oneiroi.Repo.Migrations.JanusHerConsent do
  use Ecto.Migration
  import Oneiroi.Migration

  # Her consents in a succession, every act of them in one place
  # (janus#119): her yes or no to opening it, her consent at each
  # encounter's end, her final yes or no at the farewell, each with its
  # note, when, and where she gave it. Folded from here on by the
  # succession's own projector (`janus_succession`, already caught up), so
  # no subscription is new (conventions §16).
  #
  # What happened before this is seeded once from the tables that hold
  # it, never by replaying the log: the opening from `janus_succession`'s
  # `opened_*` (her no, a proposal she declined, from its `ended_*`), each
  # encounter consent from `janus_consent`'s rows of hers, and the final
  # answer from `janus_succession`'s `final_*`, which keep only the
  # latest attempt's (a later nomination cleared an earlier one's). None
  # recorded where it was given; `via` stays nil on every seeded row.
  def up do
    projection :janus_her_consent, scope: :resident do
      add(:episode, :integer, null: false)
      add(:act, :text, null: false)
      add(:attempt, :integer, null: false, default: 0)
      add(:yes, :boolean, null: false)
      add(:lapsed, :boolean, null: false, default: false)
      add(:note, :text)
      add(:via, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:janus_her_consent, [:resident_id, :episode, :act, :attempt]))

    # Under the platform scope, as every cross-tenant write is.
    execute("SET LOCAL oneiroi.scope = 'platform'")

    execute(backfill())
  end

  @doc false
  def backfill,
    do: """
    INSERT INTO janus_her_consent (resident_id, episode, act, attempt, yes, lapsed, note, at)
    SELECT resident_id, episode, 'open', 0, true, false, opened_note, opened_at
      FROM janus_succession WHERE opened_at IS NOT NULL
    UNION ALL
    SELECT resident_id, episode, 'open', 0, false, false, ended_note, ended_at
      FROM janus_succession WHERE state = 'declined' AND ended_at IS NOT NULL
    UNION ALL
    SELECT resident_id, episode, 'encounter', attempt, yes, false, note, at
      FROM janus_consent WHERE party = 'original'
    UNION ALL
    SELECT resident_id, episode, 'final', coalesce(attempt, 0), final = 'consented',
           final = 'lapsed', final_note, final_at
      FROM janus_succession WHERE final IS NOT NULL AND final_at IS NOT NULL
    ON CONFLICT DO NOTHING
    """

  def down do
    drop(table(:janus_her_consent))
  end
end
