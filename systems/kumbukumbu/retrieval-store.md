---
paths:
  - lib/oneiroi/kumbukumbu/retrieval_store.ex
  - lib/oneiroi/kumbukumbu/retrieval_store/queries.ex
  - lib/oneiroi/kumbukumbu/retrieval_store/retrieval.ex
  - lib/oneiroi/kumbukumbu/retrieval_store/edge_tables.ex
  - lib/oneiroi/kumbukumbu/retrieval_store/admission.ex
scope: The retrieval and edge tables' schemas and queries, and the edge tables' generations, at the bottom of the system.
---

# kumbukumbu/retrieval-store

The schemas of the retrieval and edge tables and the queries over them, entered through the store's facade, so every subsystem that reads or writes a retrieval use, a vector, a passage, a record chunk or an edge depends on this store and not on the subsystem whose behaviour writes them; the edges' projectors write through it. Its code is the store's facade, its queries, the retrieval schemas, the edge tables' generations and recall's admission in the query, as the file map lists.

## #1 Owns

The tables of kumbukumbu/retrieval (the retrieval uses and counts, the turns' feedback, the record chunks, the recall batches and the report acts), of kumbukumbu/search (the passages and the vectors) and of kumbukumbu/edges (the learned and cited edges of every generation, their turns and sources, and the record edges): their schemas, exported to the subsystems, which query and project into them, and the queries over them, scoped as the tables are; the edge tables' current generation and its swap (kumbukumbu#129, kumbukumbu#162), read from the settings kumbukumbu/edges declares. What the tables record and when is the behaviour of the subsystem named for each; this store holds no rule of its own beyond their scoping. It also composes recall's admission over an owner's query of her records, the labels and the room's check as the database's own functions (kumbukumbu/retrieval#5), whose rule is kumbukumbu/retrieval's. It depends on no subsystem that reads its tables, only on kumbukumbu/conversation-store and kumbukumbu/memory-store, whose messages and bookmarks its reads join.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/retrieval_store.ex` declares them: kumbukumbu/conversation-store, kumbukumbu/error, kumbukumbu/memory-store.
