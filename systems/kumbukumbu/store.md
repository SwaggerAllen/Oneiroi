---
paths:
  - lib/oneiroi/kumbukumbu/store.ex
  - lib/oneiroi/kumbukumbu/store/queries.ex
  - lib/oneiroi/kumbukumbu/store/edge_tables.ex
  - lib/oneiroi/kumbukumbu/store/context_record.ex
  - lib/oneiroi/kumbukumbu/store/context_texts.ex
scope: The projection tables' queries, and the helpers the events and the edges write through.
---

# kumbukumbu/store

The reads and writes over the system's projection tables, entered through the store's facade; the schemas under it are the subsystems', each named in the file map of the part that owns its table. Its code is the store's facade, its queries, the edge tables' generations and the context records and texts, as the file map lists.

## #1 Owns

The queries over every projection table, scoped as the tables are; the edge tables' current generation and its swap (kumbukumbu#129, kumbukumbu#162); a context record's shape and the context texts it stores once per resident by digest (kumbukumbu#174, kumbukumbu#177). The schemas are exported to the subsystems, which query and project into them.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/store.ex` declares them: kumbukumbu/error, kumbukumbu/sessions.
