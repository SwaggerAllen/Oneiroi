defmodule Oneiroi.Repo.Migrations.KumbukumbuRecallEveryDomain do
  use Ecto.Migration

  # The room of her own deliberate reach (kumbukumbu/retrieval#14, the
  # splat tool with no audience): every domain of hers, named `*` for
  # both the person and the domain. Nothing private reaches it, as no
  # room does; every other label keeps today's rule.
  def up do
    execute("""
    CREATE OR REPLACE FUNCTION kumbukumbu_recall_in_reach(p_labels jsonb[], p_person text, p_domain text)
      RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
        SELECT NOT EXISTS (
          SELECT 1 FROM unnest(coalesce(p_labels, '{}'::jsonb[])) AS l(v)
          WHERE coalesce(v->>'kind', '') = 'private'
             OR NOT (
               coalesce(v->>'kind', '') IN ('common_room', 'unclassified')
               OR coalesce(v->>'person', '') LIKE 'house/%'
               OR coalesce(jsonb_typeof(v->'person') = 'string' AND jsonb_typeof(v->'domain') = 'string'
                           AND ((p_person = '*' AND p_domain = '*')
                                OR (v->>'person' = p_person AND v->>'domain' = p_domain)), false)))
      $$
    """)
  end

  def down do
    execute("""
    CREATE OR REPLACE FUNCTION kumbukumbu_recall_in_reach(p_labels jsonb[], p_person text, p_domain text)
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
    """)
  end
end
