defmodule Oneiroi.Repo.Migrations.SeshatReferenceOpenScope do
  use Ecto.Migration

  # An occurrence whose citation names no scope (a house task's short
  # form, `T<n>`, where no house is named, apsu#92) is kept with an empty
  # slug rather than refusing the citing file's index (seshat/citations#3).
  # A resident's occurrence's target and ref are as long as a house's: a
  # long citation is kept whole rather than refusing the index.
  def change do
    alter table(:seshat_reference) do
      modify(:slug, :text, null: true, from: {:string, null: false})
      modify(:target, :text, null: false, from: {:string, null: false})
      modify(:ref, :text, null: false, from: {:string, null: false})
    end

    alter table(:seshat_house_reference) do
      modify(:slug, :text, null: true, from: {:string, null: false})
    end
  end
end
