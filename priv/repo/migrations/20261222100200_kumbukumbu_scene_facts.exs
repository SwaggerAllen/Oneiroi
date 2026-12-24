defmodule Oneiroi.Repo.Migrations.KumbukumbuSceneFacts do
  use Ecto.Migration

  import Oneiroi.Migration

  # A scene's derived labels, range and restating check (kumbukumbu#240):
  # no words, one row a scene. The indexes are a label event's routing:
  # a capture finds the scenes ending on its turn, a tag or a share the
  # scenes of its session. New and empty, so built in the migration's own
  # transaction; filled by the seed, off the request path.
  def change do
    projection :kumbukumbu_scene_facts, scope: :resident do
      add :owner, :text, null: false
      add :from_turn, :text, null: false
      add :to_turn, :text, null: false
      add :session_key, :text
      add :first_seq, :bigint
      add :last_seq, :bigint
      add :labels, {:array, :map}, null: false, default: []
      add :restated, :boolean, null: false, default: false
      add :digest, :text, null: false
      add :model_version, :integer, null: false
    end

    create unique_index(:kumbukumbu_scene_facts, [:resident_id, :owner])
    create index(:kumbukumbu_scene_facts, [:resident_id, :from_turn])
    create index(:kumbukumbu_scene_facts, [:resident_id, :to_turn])
    create index(:kumbukumbu_scene_facts, [:resident_id, :session_key, :last_seq])
  end
end
