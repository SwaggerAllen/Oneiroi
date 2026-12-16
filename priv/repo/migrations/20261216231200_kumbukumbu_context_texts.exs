defmodule Oneiroi.Repo.Migrations.KumbukumbuContextTexts do
  use Ecto.Migration
  import Oneiroi.Migration

  def up do
    projection :kumbukumbu_context_text, scope: :resident do
      add(:digest, :text, null: false)
      add(:text, :binary, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_context_text, [:resident_id, :digest]))

    alter table(:kumbukumbu_context_injection) do
      add(:reason_digest, :text)
      add(:cites, {:array, :text})
      add(:verified_only, :boolean, default: false, null: false)
    end

    execute("SELECT set_config('oneiroi.scope', 'platform', true)")

    execute("""
    UPDATE kumbukumbu_context_injection
       SET digest = coalesce(digest, encode(sha256(convert_to(text, 'UTF8')), 'hex')),
           reason_digest = encode(sha256(convert_to(reason, 'UTF8')), 'hex'),
           verified_only = text IS NULL
    """)

    execute("""
    UPDATE kumbukumbu_context_injection SET cites =
      CASE WHEN digest IS NULL THEN ARRAY[]::text[] ELSE ARRAY['sha256:' || digest] END
    """)

    execute("""
    DO $$
    DECLARE
      expected bigint;
      already_present bigint;
      inserted bigint;
      unreconciled bigint;
      mismatched bigint;
    BEGIN
      CREATE TEMP TABLE context_backfill ON COMMIT DROP AS
        SELECT resident_id, encode(sha256(convert_to(words, 'UTF8')), 'hex') AS digest,
               convert_to(min(words), 'UTF8') AS text, min(at) AS at
          FROM kumbukumbu_context_injection
         CROSS JOIN LATERAL (VALUES (text), (reason)) AS source(words)
         WHERE words IS NOT NULL
         GROUP BY resident_id, encode(sha256(convert_to(words, 'UTF8')), 'hex');

      SELECT count(*) INTO expected FROM context_backfill;
      SELECT count(*) INTO already_present FROM context_backfill b
        JOIN kumbukumbu_context_text t USING (resident_id, digest);

      INSERT INTO kumbukumbu_context_text (resident_id, digest, text, at)
        SELECT resident_id, digest, text, at FROM context_backfill
        ON CONFLICT (resident_id, digest) DO NOTHING;
      GET DIAGNOSTICS inserted = ROW_COUNT;

      SELECT count(*) INTO unreconciled FROM kumbukumbu_context_injection i
        CROSS JOIN LATERAL (VALUES (i.text), (i.reason)) AS source(words)
        LEFT JOIN kumbukumbu_context_text t
          ON t.resident_id = i.resident_id AND
             t.digest = encode(sha256(convert_to(source.words, 'UTF8')), 'hex')
        WHERE source.words IS NOT NULL AND t.text IS DISTINCT FROM convert_to(source.words, 'UTF8');
      SELECT count(*) INTO mismatched FROM kumbukumbu_context_injection
        WHERE text IS NOT NULL AND digest <> encode(sha256(convert_to(text, 'UTF8')), 'hex');

      RAISE NOTICE 'Context backfill: % distinct, % already present, % inserted, % mismatched source digests',
        expected, already_present, inserted, mismatched;
      IF expected <> already_present + inserted OR unreconciled <> 0 THEN
        RAISE EXCEPTION 'Context backfill failed: % unreconciled texts', unreconciled;
      END IF;
    END $$;
    """)

    alter table(:kumbukumbu_context_injection) do
      remove(:text)
      remove(:reason)
    end
  end

  def down do
    raise "Context text migration is irreversible: v2 turn records no longer carry inline text"
  end
end
