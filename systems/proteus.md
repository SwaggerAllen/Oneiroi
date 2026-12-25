---
paths:
  - lib/oneiroi/proteus/**
  - lib/oneiroi/proteus.ex
  - priv/repo/migrations/*_proteus.exs
  - priv/repo/migrations/*_honcho_*.exs
---

# proteus

**The bridge to Honcho.** Greek, PROH-tee-us.

> "immortal Proteus of Egypt, who knows the depths of every sea, and is the servant of Poseidon." "For try he will, and will assume all manner of shapes of all things that move upon the earth, and of water, and of wondrous blazing fire" — Homer, Odyssey 4.385–386 and 417–418, trans. A. T. Murray (Loeb, 1919)

Proteus is the Old Man of the Sea. He knows everything, and he will say it only to someone who holds on through every shape he takes: Menelaus, told the trick by Proteus's own daughter Eidothea, grips him through lion, serpent, leopard, boar, water and tree until he gives up the changing and speaks true.

The bridge to Honcho, which keeps a model of each person in the conversation (the peer cards, the custom instructions, the card audit), is named for the shape-changer. A model of a person is a thing that keeps changing shape, and it answers truly only to the one who holds on through the changes. The name takes the knowledge and the grip.

**Retired on 2026-11-18 (proteus#20).** The bridge, workspaces, peer cards,
custom instructions and the card audit were Spec §6.9's, built (P2,
slice 3) under `Oneiroi.Proteus`; none of them runs now. The decisions
below are pointers to proteus#20, and git holds what was built.

Its code is `lib/oneiroi/proteus.ex` and `lib/oneiroi/proteus/`, now only the record's event modules.

## #1 Owns

Since #20, only the record: the bridge's events on
`honcho-<resident_id>` (`WorkspaceProvisioned`, `PeerAdded`, `CardSet`,
`CardAudited`, `CardAuditFailed`, `TurnSynced`, `SyncFailed`,
`KeyMinted`), declared so the event store and every projector still
read them, the stream no longer growing. The `proteus_bridge` and
`proteus_sync` tables, the `honcho` schema and the `oneiroi_honcho`
role stay in the database until they are removed on the witness's word;
no code reads them. The `honcho-api` and `honcho-deriver` services are
off the blueprint (#21).

## #2 Standing decisions

Carried from spec §6.9; the reason for each is there.

- **#3 One workspace per resident; each hands runtime gets a workspace-scoped, expiring key, and the admin key never leaves the core.** Superseded by proteus#20.
- **#4 Reads of Honcho's tables go through one module tested against Honcho's own DDL; writes go through its API; every query filters by workspace and a test seeds two and asserts no bleed.** Superseded by proteus#20.
- **#5 The card comes from git, always; correspondence is not sent to Honcho.** Superseded by proteus#20.
- **#8 Everything goes through the port, and the workspace is the resident's id.** Superseded by proteus#20.
- **#9 The HTTP shapes are the deployed server's, read from its source at the commit it was built from.** Superseded by proteus#20.
- **#10 Reads of Honcho's tables wait on the image.** Superseded by proteus#20.
- **#11 The weekly card audit is a cross-tenant job under the platform scope, named here.** Superseded by proteus#20.
- **#12 Provisioning is the first captured turn's, and the card is set from git on it.** Superseded by proteus#20.
- **#13 A turn syncs once, as the two peers' words, and a failure is the bridge's.** Superseded by proteus#20.
- **#14 The card is the soul's paragraphs, hashed, and a dream that moved it is pinned back.** Superseded by proteus#20.
- **#15 Honcho's context is a section of the brain's turn, bounded by the bridge.** Superseded by proteus#20.
- **#16 Render's blueprint wires Honcho with nothing typed but the provider key.** Superseded by proteus#20.
- **#17 Honcho shares Oneiroi's database, in its own schema under its own role.** Superseded by proteus#20.
- **#18 Honcho's memory of the resident is read whole for the records export, in the server's recorded shapes.** Superseded by proteus#20.
- **#19 A failed sync is replayed from the captured turn, once.** Superseded by proteus#20.
- **#20 Honcho is retired: nothing is synced to it or read from it, and its record stays.** Supersedes proteus#3 to proteus#6 and proteus#8 to proteus#19. The turn sync (brain#106), the context section (brain#106), the card set on a soul commit and the weekly card audit, the replay, the key minting, the memory read for the export (sima-qian#79), the memory audit over its conclusions (eunomia#32) and the sync check (huginn-muninn#21) are gone, with the port, its HTTP client, its recorded server and its fake, the service, the aggregate, its router and its projector, its routes, and every `PROTEUS_*` setting. The event modules stay, declared, because the event store holds them and every projector reads the whole log; the `honcho` stream is no longer a router's, so the export's list of streams it leaves out no longer names it (sima-qian#43). The services, the schema and the role are removed apart, on the witness's word and after each resident's inspection of her own tree; a resident's `honcho/` folder stays in her repository as last written.
- **#21 Honcho's services are off the blueprint.** `render.yaml` no longer declares `honcho-api` or `honcho-deriver`, nor the `honcho` env group they shared; the deriver read its key from `honcho-api`, so the two leave together. Render does not delete a service a blueprint stops declaring: each is deleted from the dashboard, the witness's act. The `honcho` schema and the `oneiroi_honcho` role stay until his word on the data (#20).

## #6 Initial vs target

Superseded by proteus#20.

## #7 Depends on

Boundary deps, as `lib/oneiroi/proteus.ex` declares them: none.

Nothing of the core: what is left is the record's event modules (#1),
which the event store and every projector read, and nothing calls them.
