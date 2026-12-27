defmodule Oneiroi.Repo.Migrations.KumbukumbuBookmarkRoom do
  use Ecto.Migration

  # A bookmark's domain and its admission labels in one look at its
  # anchor turn (kumbukumbu/retrieval#9): the rule
  # 20261226100000_kumbukumbu_recall_admission.exs's
  # kumbukumbu_bookmark_domain and kumbukumbu_turn_labels apply, each a
  # scalar SQL function the planner cannot inline, so every bookmark of
  # a turn's admitted set ran three function calls (the domain twice, in
  # the room's split) and a statement over her bookmarks took seconds at
  # thousands. A set-returning SQL function, STABLE and not STRICT, is
  # inlined into the statement that reads it from a lateral join: one
  # index scan of the anchor turn's messages a bookmark, the session read
  # only for a bookmark whose anchor has none. The old functions stay for
  # the other records' rules.
  def change do
    execute(
      """
      CREATE FUNCTION kumbukumbu_bookmark_room(p_resident uuid, p_key text, p_ref text)
      RETURNS TABLE (domain_key jsonb, labels jsonb[]) LANGUAGE sql STABLE PARALLEL SAFE AS $$
        SELECT CASE WHEN t.found THEN t.pair
                 ELSE nullif(kumbukumbu_session_label(p_resident, p_key), '{"kind": "common_room"}'::jsonb) END,
               coalesce(t.labels, ARRAY[kumbukumbu_session_label(p_resident, p_key)])
        FROM (
          SELECT array_agg(DISTINCT kumbukumbu_message_label(m.account_id, m.sealed, m.domain_person, m.domain)) AS labels,
                 coalesce(bool_or(m.session_key = p_key), false) AS found,
                 (array_agg(CASE WHEN m.domain_person IS NOT NULL AND m.domain IS NOT NULL
                             THEN jsonb_build_object('person', m.domain_person, 'domain', m.domain) END
                           ORDER BY m.sequence, m.position) FILTER (WHERE m.session_key = p_key))[1] AS pair
          FROM kumbukumbu_message m
          WHERE m.resident_id = p_resident AND m.turn_ref = p_ref
        ) t
      $$
      """,
      "DROP FUNCTION kumbukumbu_bookmark_room(uuid, text, text)"
    )
  end
end
