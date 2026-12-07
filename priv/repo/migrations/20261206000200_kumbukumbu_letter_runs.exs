defmodule Oneiroi.Repo.Migrations.KumbukumbuLetterRuns do
  use Ecto.Migration

  # Letters and work runs (kumbukumbu#136–#138): the run a letter came
  # from, the ended run a letter delivered to her chat was meant for, and
  # the runs' keys that read it, a letter to a run being read by its key
  # alone. Every letter already written came from no titled run and was
  # read by name, so the defaults are the truth about it.
  def change do
    alter table(:kumbukumbu_house_letter) do
      add(:run, :map)
      add(:meant_for, :map)
      add(:read_sessions, {:array, :text}, null: false, default: [])
    end
  end
end
