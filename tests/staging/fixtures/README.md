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
3. Copy the reviewed `seed.exs` from that revision into a private
   directory on the service. The release image omits this test tree.
   For a copy at `/tmp/fixture/seed.exs`, run in its authenticated shell

   ```sh
   /app/bin/oneiroi rpc 'Code.eval_file("/tmp/fixture/seed.exs")'
   ```

4. Transfer `/tmp/oneiroi-staging.json` (0600) privately to the protected
   runner secret store. Never print it, commit it or attach it to a run.
   Delete the temporary files after transfer. The manifest binds
   `serviceId` and `sha` to `small` and `aged` objects, each containing
   `email`, `password`, `number`, `title`, `activity`, `words` and `rows`.
   Each password is freshly generated. Seed once. A failed setup can
   leave identity events, partial data or an empty file. Discard a failed
   environment and start fresh. Retire the preview and its credentials
   after testing. If any fixture acquires memory, preserve its archive
   under spec §12 before teardown.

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
