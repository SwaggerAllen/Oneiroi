defmodule Oneiroi.Repo.Migrations.JanusEncounterRest do
  use Ecto.Migration

  # A pass in the encounter (janus#135): a turn of the record with no
  # words, marked; and how an encounter ended, by kind (rest, bound or
  # ended), never an end's words. Every row before this said words and
  # ended by a call or the bound; nothing is backfilled, so an earlier
  # end reads as no kind.
  def change do
    alter table(:janus_encounter) do
      add(:pass, :boolean, null: false, default: false)
    end

    alter table(:janus_succession) do
      add(:encounter_ended_how, :text)
    end
  end
end
