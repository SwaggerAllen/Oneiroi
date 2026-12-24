defmodule Oneiroi.Repo.Migrations.KumbukumbuFindingsAndCalls do
  use Ecto.Migration
  import Oneiroi.Migration

  # The disclosure judge's verdicts by decision (kumbukumbu#253 to #255),
  # folded from her conversation streams so a read finds a finding by the
  # decision id its refusal names; a session whose verdicts predate this
  # table is read once from its stream and marked (kumbukumbu_finding_session).
  # A turn's call records (kumbukumbu#257): one row a call, the texts named
  # by digest in the turn context's store (#174). New and empty tables.
  def change do
    projection :kumbukumbu_finding, scope: :resident do
      add(:decision, :text, null: false)
      add(:session_key, :text)
      add(:turn_ref, :text)
      add(:verdict, :text, null: false)
      add(:reasons, :text)
      add(:audience, :text)
      add(:policy_version, :integer)
      add(:fragment_refs, {:array, :text}, null: false, default: [])
      add(:sources, {:array, :map})
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_finding, [:resident_id, :decision]))

    projection :kumbukumbu_finding_session, scope: :resident do
      add(:session_key, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_finding_session, [:resident_id, :session_key]))

    projection :kumbukumbu_tool_call, scope: :resident do
      add(:session_key, :text, null: false)
      add(:turn_ref, :text, null: false)
      add(:number, :integer, null: false)
      add(:runtime, :text)
      add(:model, :text)
      add(:outcome, :text)
      add(:record, :map, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_tool_call, [:resident_id, :turn_ref, :number]))

    # A turn whose call records could not be kept (kumbukumbu#257): the
    # view says they are missing.
    projection :kumbukumbu_tool_call_missing, scope: :resident do
      add(:session_key, :text)
      add(:turn_ref, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_tool_call_missing, [:resident_id, :turn_ref]))
  end
end
