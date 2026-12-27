# Unowned paths, deliberately

The protocol's rule: every path is either in exactly one system's file
map, or it is unowned on purpose and listed here. For unowned paths,
git's textual conflict detection is the mutex; nothing else arbitrates.

A map claims a path by its exact name or by a glob, and the exact name
is the narrower claim: `priv/prompts/brain.md` in the brain's map is the
brain's although Nisaba's `priv/prompts/**` covers it too. Two globs, or
two exact names, claiming one path is a collision. A path a system's map
claims is that system's even under an entry here (`sdk/reader/**` is
Xenia's), so the list below covers what no map claims. `mix
oneiroi.audit`'s `docs` check holds all of this (apsu#37) against every
file git tracks, reading the list from the block at the end.

- **Repo-root prose and build files**: `README.md`, `SETUP.md`,
  `LICENSING.md`, `LICENSE`, `CLAUDE.md`, `AGENTS.md`, `mix.exs`, `mix.lock`,
  `.formatter.exs`, `.credo.exs`, `.tool-versions`, `.gitignore`,
  `pipeline.config.json`. Shared by construction: a system claiming any
  of these would take a mutex over every ticket that adds a dependency
  or touches the toolchain.
- **`.github/workflows/**`**: author-owned by GitHub's own rule, since an
  agent's push token carries no `workflow` scope and the push is
  rejected. The twelve pipeline stubs are copied from orchestration's
  `examples/stubs` and kept in step by hand.
- **`design/**`**: the spec, the conventions, the plan, the decisions
  log (archived at round 49) and the critiques. Governed by review of the documents themselves;
  no system has standing to own the record of decisions that shaped all
  of them.
- **`systems/*.md`** (this file and each doc's `.reasons.md` sibling),
  with **`systems/*/*.md`**, a split system's subsystem files and their
  siblings (apsu#91),
  **`screens/**`**, **`CHANGE.md`**, **`non-asks.md`** and
  **`tests/manual/**`**: design-owned via `designOwnedPaths`; the owner
  is the design process, not a system.
- **`components/daedalus/**`** and **`sdk/**`**: each its own mix
  project with its own gate block, owned by `systems/daedalus.md` and,
  for the SDK, by the adapter contract spec §8 once P1 writes it; listed
  here because the SDK has no system doc yet. The repository's Claude
  Code marketplace (`.claude-plugin/marketplace.json`, which points at
  `sdk/claude-code`) and its `.mcp.json` sit beside it for the same
  reason.
- **`priv/static/client/**`**: the client's build output, written by
  `vite build` and never by hand, and ignored by git, so no file map
  needs it; the client system owns the source.

Everything else in the tree belongs to a file map. A new unowned path is
a decision: it gets an entry and a reason here, in the same change that
creates it.

The list as the `docs` check reads it, one path or glob a line:

```oneiroi:unowned
README.md
SETUP.md
LICENSING.md
LICENSE
CLAUDE.md
AGENTS.md
mix.exs
mix.lock
.formatter.exs
.credo.exs
.tool-versions
.gitignore
pipeline.config.json
.github/workflows/**
design/**
systems/*.md
systems/*/*.md
screens/**
CHANGE.md
non-asks.md
tests/manual/**
sdk/**
.claude-plugin/**
.mcp.json
```

## Settings retired

A setting a standing decision still names after the code stopped
declaring it, with the decision that retired it. The `docs` check takes
a setting named in `systems/`, `screens/`, the spec, `CLAUDE.md` or
`SETUP.md` as drift unless some `config/0` declares it or it is here,
and reports a name here that is declared again.

```oneiroi:retired-settings
EUNOMIA_AUDIT_CONCLUSIONS eunomia#32
KUMBUKUMBU_EDGE_ALPHA_PERMILLE kumbukumbu#160
KUMBUKUMBU_EDGE_BETA_PERMILLE kumbukumbu#160
KUMBUKUMBU_EDGE_HALF_LIFE_DAYS kumbukumbu#53
KUMBUKUMBU_EDGE_HALF_LIFE_OPPORTUNITIES kumbukumbu#160
KUMBUKUMBU_INDEX_EXPLORE_PERCENT kumbukumbu#54
PROTEUS_CLIENT proteus#20
PROTEUS_CONTEXT_TOKENS proteus#20
PROTEUS_HONCHO_ADMIN_KEY proteus#20
PROTEUS_HONCHO_JWT_SECRET proteus#20
PROTEUS_HONCHO_URL proteus#20
SESHAT_HOUSEHOLD_WITNESS_READS seshat#170
SUNNA_LETTER_SETTLE_SECONDS sunna#72
SUNNA_LETTER_SETTLE_MAX_SECONDS sunna#72
```

## Settings proposed

A setting a decision transfer names before any `config/0` declares it,
with the decision that proposes it: one name and one citation a line,
the form a retired entry has (apsu#62). The `docs` check takes a name
listed here in a well-formed entry as no drift in any doc the settings
rule reads, and reports, at the entry's line, an entry that is not one
name and one citation, a name some `config/0` declares, a name also
listed retired, a name no doc names outside these two lists, and a name
that begins with no system's spine. A name that two or more
well-formed entries list is reported at each repeat's own line, naming
the first entry's line, and only the first entry draws the reports
above (apsu#66). The transfer adds each entry, and the
build that declares the setting takes it off.

```oneiroi:proposed-settings
KUMBUKUMBU_SPLAT_REACHED_LINES kumbukumbu/retrieval#11
KUMBUKUMBU_SPLAT_REACHED_TOKENS kumbukumbu/retrieval#11
KUMBUKUMBU_SPLAT_REACHED_PER_ANCHOR kumbukumbu/retrieval#11
KUMBUKUMBU_SPLAT_TRAVERSAL_MS kumbukumbu/retrieval#11
KUMBUKUMBU_SPLAT_MAX_ANCHORS brain/bookmarks#2
KUMBUKUMBU_SPLAT_MAX_REACHED_LINES brain/bookmarks#2
KUMBUKUMBU_SPLAT_MAX_REACHED_TOKENS brain/bookmarks#2
```
