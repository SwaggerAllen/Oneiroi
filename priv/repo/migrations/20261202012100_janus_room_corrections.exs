defmodule Oneiroi.Repo.Migrations.JanusRoomCorrections do
  use Ecto.Migration

  # A correction in the room (janus#121): a post of act "correction",
  # naming the post or draft it corrects and, optionally, a judgment of
  # its author's by question and letter (the run the server's), with
  # the wrong claim, the evidence that changed it and the revised
  # consequence. What it corrects keeps its words and carries the
  # numbers of its corrections forward (`corrected_by`). The adopted
  # draft's number is kept on the succession, so a correction of its
  # basis reaches her beside it (#18). Every row before this has none;
  # nothing is backfilled.
  def change do
    alter table(:janus_room) do
      add(:post, :integer)
      add(:draft, :integer)
      add(:question, :integer)
      add(:letter, :text)
      add(:run, :integer)
      add(:claim, :text)
      add(:evidence, :text)
      add(:consequence, :text)
      add(:corrected_by, {:array, :integer}, null: false, default: [])
    end

    alter table(:janus_draft) do
      add(:corrected_by, {:array, :integer}, null: false, default: [])
    end

    alter table(:janus_succession) do
      add(:recommendation_draft, :integer)
    end
  end
end
