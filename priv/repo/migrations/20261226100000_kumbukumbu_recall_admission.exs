defmodule Oneiroi.Repo.Migrations.KumbukumbuRecallAdmission do
  use Ecto.Migration

  # Recall's admission in the query (kumbukumbu/retrieval#5): a record's
  # labels composed where its rows are, from the turns it was written in,
  # its derived labels, its scene's range, its letter's own and its
  # bookmark's session, and the room's check over them, so a record the
  # room refuses never leaves the statement. Pure functions of their
  # arguments and of her rows, read under the caller's row policy
  # (SECURITY INVOKER, the default); no table is added.
  def change do
    execute(
      """
      CREATE FUNCTION kumbukumbu_message_label(p_account uuid, p_sealed boolean, p_person text, p_domain text)
      RETURNS jsonb LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
        SELECT CASE
          WHEN p_account IS NULL OR p_sealed THEN '{"kind": "private"}'::jsonb
          WHEN p_person IS NULL AND p_domain IS NULL THEN '{"kind": "common_room"}'::jsonb
          ELSE jsonb_build_object('domain', p_domain, 'person', p_person)
        END
      $$
      """,
      "DROP FUNCTION kumbukumbu_message_label(uuid, boolean, text, text)"
    )

    execute(
      """
      CREATE FUNCTION kumbukumbu_turn_labels(p_resident uuid, p_ref text)
      RETURNS jsonb[] LANGUAGE sql STABLE PARALLEL SAFE AS $$
        SELECT array_agg(DISTINCT kumbukumbu_message_label(m.account_id, m.sealed, m.domain_person, m.domain))
        FROM kumbukumbu_message m
        WHERE m.resident_id = p_resident AND m.turn_ref = p_ref
      $$
      """,
      "DROP FUNCTION kumbukumbu_turn_labels(uuid, text)"
    )

    execute(
      """
      CREATE FUNCTION kumbukumbu_range_labels(p_resident uuid, p_from text, p_to text)
      RETURNS jsonb[] LANGUAGE sql STABLE PARALLEL SAFE AS $$
        SELECT array_agg(DISTINCT kumbukumbu_message_label(m.account_id, m.sealed, m.domain_person, m.domain))
        FROM (
          SELECT lo.session_key, lo.first, hi.last
          FROM (SELECT session_key, min(sequence) AS first FROM kumbukumbu_message
                 WHERE resident_id = p_resident AND turn_ref = p_from GROUP BY session_key) lo
          JOIN (SELECT session_key, max(sequence) AS last FROM kumbukumbu_message
                 WHERE resident_id = p_resident AND turn_ref = p_to GROUP BY session_key) hi
            USING (session_key)
        ) r
        JOIN kumbukumbu_message m ON m.resident_id = p_resident
          AND m.session_key = r.session_key AND m.sequence BETWEEN r.first AND r.last
      $$
      """,
      "DROP FUNCTION kumbukumbu_range_labels(uuid, text, text)"
    )

    execute(
      """
      CREATE FUNCTION kumbukumbu_session_label(p_resident uuid, p_key text)
      RETURNS jsonb LANGUAGE sql STABLE PARALLEL SAFE AS $$
        SELECT coalesce((
          SELECT CASE
            WHEN s.current_set THEN
              CASE WHEN s.current_person IS NOT NULL AND s.current_domain IS NOT NULL
                THEN jsonb_build_object('person', s.current_person, 'domain', s.current_domain) END
            WHEN s.domain IS NOT NULL THEN
              jsonb_build_object(
                'person',
                CASE WHEN s.kind IN ('main', 'adapter', 'imported') AND s.account_id IS NOT NULL
                  THEN 'account:' || s.account_id::text ELSE 'resident:' || p_resident::text END,
                'domain', s.domain)
          END
          FROM kumbukumbu_session s WHERE s.resident_id = p_resident AND s.key = p_key
        ), '{"kind": "common_room"}'::jsonb)
      $$
      """,
      "DROP FUNCTION kumbukumbu_session_label(uuid, text)"
    )

    # A bookmark's domain as the bookmark index splits by it (Rooms.attach):
    # its anchor turn's, off any one of its messages, else its session's;
    # NULL for the common room.
    execute(
      """
      CREATE FUNCTION kumbukumbu_bookmark_domain(p_resident uuid, p_key text, p_ref text)
      RETURNS jsonb LANGUAGE sql STABLE PARALLEL SAFE AS $$
        SELECT CASE
          WHEN m.found THEN m.pair
          ELSE nullif(kumbukumbu_session_label(p_resident, p_key), '{"kind": "common_room"}'::jsonb)
        END
        FROM (
          SELECT count(*) > 0 AS found,
                 (array_agg(CASE WHEN k.domain_person IS NOT NULL AND k.domain IS NOT NULL
                   THEN jsonb_build_object('person', k.domain_person, 'domain', k.domain) END
                   ORDER BY k.sequence))[1] AS pair
          FROM (
            SELECT k0.domain_person, k0.domain, k0.sequence FROM kumbukumbu_message k0
            WHERE k0.resident_id = p_resident AND k0.session_key = p_key AND k0.turn_ref = p_ref
            ORDER BY k0.sequence LIMIT 1
          ) k
        ) m
      $$
      """,
      "DROP FUNCTION kumbukumbu_bookmark_domain(uuid, text, text)"
    )

    execute(
      """
      CREATE FUNCTION kumbukumbu_derived_labels(p_resident uuid, p_kind text, p_record text, p_own jsonb[])
      RETURNS jsonb[] LANGUAGE sql STABLE PARALLEL SAFE AS $$
        SELECT CASE
          WHEN EXISTS (SELECT 1 FROM kumbukumbu_derived_label d
                        WHERE d.resident_id = p_resident AND d.kind = p_kind AND d.record_id = p_record)
          THEN (SELECT d.labels FROM kumbukumbu_derived_label d
                 WHERE d.resident_id = p_resident AND d.kind = p_kind AND d.record_id = p_record)
          ELSE p_own
        END
      $$
      """,
      "DROP FUNCTION kumbukumbu_derived_labels(uuid, text, text, jsonb[])"
    )

    execute(
      """
      CREATE FUNCTION kumbukumbu_labels_inherit(p_own jsonb[], p_inherited jsonb[])
      RETURNS jsonb[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
        SELECT CASE
          WHEN p_own IS NULL THEN NULL
          WHEN p_inherited IS NULL THEN p_own
          ELSE coalesce((
            SELECT array_agg(v ORDER BY o)
            FROM (SELECT v, min(o) AS o FROM unnest(p_own || p_inherited) WITH ORDINALITY AS e(v, o)
                  GROUP BY v) u
          ), '{}'::jsonb[])
        END
      $$
      """,
      "DROP FUNCTION kumbukumbu_labels_inherit(jsonb[], jsonb[])"
    )

    execute(
      """
      CREATE FUNCTION kumbukumbu_letter_labels(p_labels jsonb[], p_link jsonb, p_persons text[], p_declared jsonb)
      RETURNS jsonb[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
        SELECT CASE
          WHEN p_link->>'direction' IS DISTINCT FROM 'from' THEN p_labels
          ELSE coalesce((
            SELECT array_agg(jsonb_build_object('person', h.person, 'domain', h.domain) ORDER BY h.o)
            FROM (SELECT v->>'person' AS person, v->>'domain' AS domain, min(o) AS o
                  FROM unnest(p_labels) WITH ORDINALITY AS e(v, o)
                  WHERE jsonb_typeof(v) = 'object'
                    AND jsonb_typeof(v->'person') = 'string' AND jsonb_typeof(v->'domain') = 'string'
                    AND v->>'person' = ANY(p_persons)
                    AND p_declared @> jsonb_build_array(
                      jsonb_build_object('person', v->>'person', 'domain', v->>'domain'))
                  GROUP BY 1, 2) h
          ), ARRAY['{"kind": "common_room"}'::jsonb])
        END
      $$
      """,
      "DROP FUNCTION kumbukumbu_letter_labels(jsonb[], jsonb, text[], jsonb)"
    )

    execute(
      """
      CREATE FUNCTION kumbukumbu_recall_in_reach(p_labels jsonb[], p_person text, p_domain text)
      RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
        SELECT NOT EXISTS (
          SELECT 1 FROM unnest(coalesce(p_labels, '{}'::jsonb[])) AS l(v)
          WHERE coalesce(v->>'kind', '') = 'private'
             OR NOT (
               coalesce(v->>'kind', '') IN ('common_room', 'unclassified')
               OR coalesce(v->>'person', '') LIKE 'house/%'
               OR coalesce(jsonb_typeof(v->'person') = 'string' AND jsonb_typeof(v->'domain') = 'string'
                           AND v->>'person' = p_person AND v->>'domain' = p_domain, false)))
      $$
      """,
      "DROP FUNCTION kumbukumbu_recall_in_reach(jsonb[], text, text)"
    )
  end
end
