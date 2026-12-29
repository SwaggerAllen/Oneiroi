defmodule Oneiroi.Repo.Migrations.SeshatNounEventCites do
  use Ecto.Migration

  # The records each noun history entry's words cite (kumbukumbu/traversal#5,
  # kumbukumbu/retrieval#7): a traversal reaching a record reads the nouns
  # whose observations cite it by this column, never her noun book whole.
  # Folded by `Library.Projectors.NounHistory` with the rest of the entry;
  # a history folded before it is folded again by its import, which the
  # sweep queues while its head's `cites_folded` is false, and until then
  # the read falls back to the book as before.
  def change do
    alter table(:seshat_noun_event) do
      add(:cites, {:array, :text}, null: false, default: [])
    end

    create(index(:seshat_noun_event, [:cites], using: :gin))

    alter table(:seshat_noun_head) do
      add(:cites_folded, :boolean, null: false, default: false)
    end
  end
end
