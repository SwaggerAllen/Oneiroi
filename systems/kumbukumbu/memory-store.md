---
paths:
  - lib/oneiroi/kumbukumbu/memory_store.ex
  - lib/oneiroi/kumbukumbu/memory_store/queries.ex
  - lib/oneiroi/kumbukumbu/memory_store/memory.ex
  - lib/oneiroi/kumbukumbu/memory_store/reacts.ex
  - lib/oneiroi/kumbukumbu/memory_store/scene_fact.ex
scope: The memory tables' schemas and queries, at the bottom of the system.
---

# kumbukumbu/memory-store

The schemas of the memory tables and the queries over them, entered through the store's facade, so every subsystem that reads a bookmark, a tag, a revision, a house letter, a label or a react depends on this store and not on the subsystem whose behaviour writes them. Its code is the store's facade, its queries, and the memory, react and traversal-run, and scene-fact schemas, as the file map lists.

## #1 Owns

The tables of kumbukumbu/memory (the bookmarks and their proposals, the tags, taggings and revisions), of kumbukumbu/letters (the house letters and the reacts), of kumbukumbu/domains (the derived labels, the record proposals and the scene facts) and of kumbukumbu/traversal (the traversal runs): their schemas, exported to the subsystems, which query and project into them, and the queries over them, scoped as the tables are. What the tables record and when is the behaviour of the subsystem named for each; this store holds no rule of its own beyond their scoping. It depends on no subsystem that reads its tables, only on kumbukumbu/conversation-store, whose sessions and thread replies its reads join.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/memory_store.ex` declares them: kumbukumbu/conversation-store.
