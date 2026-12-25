defmodule Oneiroi.Repo.Migrations.KumbukumbuCaptureFailureSealed do
  use Ecto.Migration

  # A failed sealed turn keeps its seal on its failure (kumbukumbu#258).
  # A failure recorded before this carries none and reads unsealed.
  def change do
    alter table(:kumbukumbu_capture_failure) do
      add(:sealed, :boolean, null: false, default: false)
    end
  end
end
