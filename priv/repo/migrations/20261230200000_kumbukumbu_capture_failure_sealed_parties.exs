defmodule Oneiroi.Repo.Migrations.KumbukumbuCaptureFailureSealedParties do
  use Ecto.Migration

  # A failed sealed turn's row keeps the seal's parties as well as its
  # mark, so its rerun is sealed to them. Nullable: a failure that was
  # not sealed, or was recorded before this, has none; a rebuild fills
  # the column from the events, which already carry the parties.
  def change do
    alter table(:kumbukumbu_capture_failure) do
      add(:sealed_parties, {:array, :string})
    end
  end
end
