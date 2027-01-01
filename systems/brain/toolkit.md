---
paths:
  - lib/oneiroi/brain/toolkit.ex
  - lib/oneiroi/brain/toolkit/**
scope: The kit every tool family is written with: arguments and their checks, the shared phrasing, the answer and its delivery, paging and cuts, the tool spec, the read contract's reach, and the citable table.
---

# brain/toolkit

The kit the tool families are written with, whichever subsystem holds a family (spec §5, §8). Its code is `lib/oneiroi/brain/toolkit.ex`, the subsystem's boundary, and under `lib/oneiroi/brain/toolkit/` the arguments, the shared phrasing, the answer and its delivery, a page and the read contract's structure, the action's receipts, the tool spec, the reach's capture and context, read access, the cut, the citable table, what retrieval did with each target and the ports a family reaches the turn through, as the file map lists.

## #1 Owns

The helpers a family needs to say, check and answer a call as every other family does: reading and refusing arguments by name, the words the families share, the answer struct and its delivery check, paging and the bound on one answer, the tool spec struct, the reach a call carries, the citable table of write parameters, and the ports (apsu#93's brain registry) through which a family wakes a session or queues a forward without naming the turn's modules. The rules they carry out are the tool set's (`systems/brain/tools.md`): this subsystem is the code those rules share, so a family in any subsystem writes to one kit and never reaches into the tools' runtime for it.

## Decisions

The read contract, the citable table, the cut and the reach are `systems/brain/tools.md`'s.

- **#2 A tool's refusal whose named part is a whole reason says it alone, then its remedy.** (Adds to brain#132.) A refusal that names a part opens with it, then the rule and its remedy, each a sentence (brain#132). When the check gives the named part as its whole reason, the rule of its kind is not said after it: the tool says that reason, then the remedy where the refusal carries one; one whose reason already says what to do carries none, and the tool ends with the reason (sunna/queue#45). A named part that only names something keeps the rule after it. The queue's list and a refused press say the same (sunna/queue#45).

## Depends on

Boundary deps, as `lib/oneiroi/brain/toolkit.ex` declares them: brain/error, agathos-daimon, ethos, eunomia, gaia, kumbukumbu, kvasir, seshat, sima-qian, sunna.
