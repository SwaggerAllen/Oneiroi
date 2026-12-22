# Paired task fixture

Decision scope is the optional staging check in spec §12. No change to
gaia#17, sunna#219 or kumbukumbu#169. The account and thin fixture use
identity commands so login has a real aggregate and household. For the
read probe only, insert synthetic projections directly to avoid a live
handoff, a wake or a provider call. They cannot test replay or writes.

## Prepare the preview

Use a **new, disposable, migrated database** with one preview service.
Keep production data, copies, credentials, other writers, workers,
connected runtimes and external egress out of this environment. The
script checks the service, database marker, selected empty tables, model
provider and schedule settings. It cannot certify network isolation or
the provenance of an empty database. If isolation is uncertain, stop.

1. Verify the preview service ID, its database and its commit independently
   in Render. The service must have an origin of the form
   `https://oneiroi-pr-123.onrender.com`. On the new database alone,
   as its owner, substitute its name and the preview service ID in
   `COMMENT ON DATABASE oneiroi IS 'oneiroi-staging:srv-example'`.
   This marker must be provisioned independently of the seed.
2. On that preview alone, set `STAGING_FIXTURE_SERVICE` to that service ID,
   `STAGING_FIXTURE_DATABASE` to the exact database name,
   `NISABA_PROVIDER=fake`, `SUNNA_ROUNDS_EVERY_HOURS=0` and
   `SUNNA_SCENE_SLOT` to the empty string. Leave Render's
   `RENDER_SERVICE_ID`, `RENDER_EXTERNAL_URL` and `RENDER_GIT_COMMIT`
   intact. Wait for the preview to be healthy and verify the SHA.
3. Copy the reviewed `seed.exs` and `history.exs` from that revision into
   one private directory on the service. The release image omits this
   test tree. For copies in `/tmp/fixture/`, run in its authenticated
   shell this one command, which seeds every fixture the profiles read
   (expect it to take hours: the long history is written through the
   domain's own calls, and took 80 minutes on 32 local cores; its
   record-file backfill runs on after the command returns, and the
   profiles' counts do not wait on it)

   ```sh
   /app/bin/oneiroi rpc 'Code.eval_file("/tmp/fixture/seed.exs")'
   ```

4. Transfer `/tmp/oneiroi-staging.json` (0600) privately to the protected
   runner secret store. Never print it, commit it or attach it to a run.
   Delete the temporary files after transfer. The manifest binds
   `serviceId` and `sha` to `small` and `aged` objects, each containing
   `email`, `password`, `number`, `title`, `activity`, `words` and `rows`.
   It also binds `long`, the long-history resident (her id, the timed
   conversation's key, her Claude Code adapter's token and the counts as
   written) and `ops`, the fixture operator's ops token. Each password
   and token is freshly generated. Seed once. A failed setup can
   leave identity events, partial data or an empty file. Discard a failed
   environment and start fresh. Retire the preview and its credentials
   after testing. If any fixture acquires memory, preserve its archive
   under spec §12 before teardown.

## The long-history resident

For the turn-start profile (apsu#78) the seed writes production's long
history for one more witness and resident, through the same calls her
turns and passes make: conversations and captured turns, scenes over
their ranges, journal rows, documents, bookmarks and nouns, at the sizes
in `history.exs`. Its words are drawn from a few thousand made-up words,
so scans and searches read text of production's shape and never a real
sentence. The witness stores a stand-in provider key: the in-memory
provider takes any key, and with none nothing is embedded and her library
is never indexed. The seed refuses to finish with any count short. It
registers her Claude Code adapter and makes a fixture operator the
preview's only super admin, issuing its ops token so the profile can read
the span rows and the failure ring. Both tokens are as secret as the
passwords. The upgrade rehearsal runs the same `history.exs` under
`upgrade.exs`, on a disposable local database, never on the preview.

## What the comparison measures

Each witness owns one open task in a separate paused queue. Each task
has one live coder binding and an addressed synthetic letter. No real
conversation runs. The same key has 1,000 or 400,000 context rows, one
per second through delivery, every fourth row starting with the first
labelled `letters`. All such rows predate delivery. Both sides exercise
the no-match lookup and must display the addressed, unread wording.
The script checks insert counts, membership, the binding and the actual
letter status, then runs ANALYZE through the migration connection.

For J07 the small household's letter cites a synthetic outside message.
The witness can follow the citation and open the same message in Mail.
Both views leave it unread for the resident (xenia#25). No adapter
receives or sends anything.

These are fabricated rows for read and timing checks only. This pair
does not represent real memory, a complete history, a positive turn
match, a batch, a shared membership or an operating scheduler.

## Local upgrade rehearsal

A production build against a disposable local Postgres with pgvector. The
script refuses any database not named `oneiroi_upgrade_*` on localhost,
a Render service, or a provider other than the in-memory one. The
divisor after the state path is the workflow's, ten: a tenth of the long
history, every kind of row kept (at full size the seed took 80 minutes
on 32 local cores). Another divisor seeds a quick look, and the verdict
then reads INVALID.

```sh
export MIX_ENV=prod STAGING_UPGRADE=1 NISABA_PROVIDER=fake SUNNA_ROUNDS_EVERY_HOURS=0 SUNNA_SCENE_SLOT=
export DATABASE_URL=ecto://oneiroi:oneiroi@localhost/oneiroi_upgrade_local RENDER_EXTERNAL_URL=https://oneiroi.test
export APSU_SECRET_KEY_BASE="$(openssl rand -base64 48)" APSU_VAULT_KEY="$(openssl rand -base64 32)"
export APSU_HTTP_PORT=4987 SIMA_QIAN_ROOT="$(mktemp -d)"
createdb oneiroi_upgrade_local   # or docker exec <container> createdb -U oneiroi oneiroi_upgrade_local
git checkout main && mix compile && mix run --no-start -e 'Oneiroi.Release.migrate()'
cp -r tests/staging /tmp/staging-tools
APSU_POOL_SIZE=10 APSU_EVENT_STORE_POOL_SIZE=10 \
  mix run /tmp/staging-tools/fixtures/upgrade.exs before /tmp/upgrade-state.json 10
git checkout staging && mix compile
/usr/bin/time -f '%e %M' -o /tmp/migrate.time mix run --no-start -e 'Oneiroi.Release.migrate()'
mix run /tmp/staging-tools/fixtures/upgrade.exs after /tmp/upgrade-state.json /tmp/upgrade-after.json
(cd /tmp/staging-tools && BEFORE=success MIGRATE=success AFTER=success \
  node upgrade.mjs verdict /tmp/upgrade-after.json /tmp/migrate.time)
```

Drop the database and remove the state file, which holds the fixture's
adapter token, afterwards.

## Local proof

Use a fresh worktree test database with pgvector and the normal test
credentials. Run only one application process on it at a time. Ensure
the manifest path is unused. For example, in the fixture worktree

```sh
export MIX_ENV=test PGDATABASE=oneiroi_test_wt_staging_fixture
export RENDER_EXTERNAL_URL=https://oneiroi-pr-1.onrender.com
export RENDER_SERVICE_ID=srv-localfixture STAGING_FIXTURE_SERVICE=srv-localfixture
export STAGING_FIXTURE_DATABASE="$PGDATABASE" RENDER_GIT_COMMIT="$(git rev-parse HEAD)"
mix ecto.setup
psql -d "$PGDATABASE" -c "COMMENT ON DATABASE oneiroi_test_wt_staging_fixture IS 'oneiroi-staging:srv-localfixture'"
mix run -r tests/staging/fixtures/seed.exs tests/staging/fixtures/check.exs
```

The local check uses the Phoenix endpoint in process. It verifies login,
resident-scoped counts, the queue list, task detail, denial across
households and logout. To probe the guards, first supply a mismatched
database name to the seed, then try the correct setup and run the seed
again. Both negative attempts must stop before writing accounts.
