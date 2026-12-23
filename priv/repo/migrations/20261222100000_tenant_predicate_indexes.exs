defmodule Oneiroi.Repo.Migrations.TenantPredicateIndexes do
  use Ecto.Migration

  # The indexes the tenant predicates now read (apsu#80). Each of these
  # reads named only a non-tenant column (a to_session, a label, a turn
  # ref, a to_number, a from_kind) and left the tenant to the row
  # policy, whose three-way OR is never an index condition: every
  # tenant's rows were read. With the resident named, each needs an index
  # leading with her and then the column it reads.
  #
  # Built concurrently, as the read indexes were
  # (20261207010000_kumbukumbu_message_count_index.exs), so the turns
  # writing these tables never wait on the build.
  @disable_ddl_transaction true
  @disable_migration_lock true

  @indexes [
    # The waiting answers' letters to a session (Store.house_letters_to).
    {"kumbukumbu_house_letter_resident_to_session_index", "kumbukumbu_house_letter",
     "(resident_id, to_session)"},
    # A plugin's shown count and last showing (Store.shown).
    {"kumbukumbu_context_injection_resident_label_index", "kumbukumbu_context_injection",
     "(resident_id, label, at)"},
    # A turn's retrieval evidence and feedback (retrieval_evidence,
    # feedback_given?, feedback_targets).
    {"kumbukumbu_retrieval_use_resident_turn_index", "kumbukumbu_retrieval_use",
     "(resident_id, turn_ref)"},
    # The learned and cited edges read toward a memory (Traversal.Graph's
    # inward rows), in every generation a reader reads.
    {"kumbukumbu_edge_resident_to_index", "kumbukumbu_edge", "(resident_id, to_number)"},
    {"kumbukumbu_edge_3_resident_to_index", "kumbukumbu_edge_3", "(resident_id, to_number)"},
    {"kumbukumbu_edge_4_resident_to_index", "kumbukumbu_edge_4", "(resident_id, to_number)"},
    {"kumbukumbu_citation_edge_resident_to_index", "kumbukumbu_citation_edge",
     "(resident_id, to_number)"},
    {"kumbukumbu_citation_edge_3_resident_to_index", "kumbukumbu_citation_edge_3",
     "(resident_id, to_number)"},
    # Every index pass's clearing of the non-minting kinds' references
    # (Store.delete_references_of_kinds).
    {"seshat_reference_resident_from_kind_index", "seshat_reference",
     "(resident_id, from_kind)"}
  ]

  def up do
    for {name, table, columns} <- @indexes do
      repo().query!(
        "CREATE INDEX CONCURRENTLY IF NOT EXISTS #{name} ON #{table} #{columns}",
        [],
        timeout: :infinity
      )
    end
  end

  def down do
    for {name, _table, _columns} <- @indexes do
      repo().query!("DROP INDEX CONCURRENTLY IF EXISTS #{name}")
    end
  end
end
