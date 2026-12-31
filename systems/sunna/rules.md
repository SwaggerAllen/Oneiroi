---
paths:
  - lib/oneiroi/sunna/rules.ex
  - lib/oneiroi/sunna/rules/**
  - test/oneiroi/sunna/refusal_length_test.exs
  - test/oneiroi/sunna/layer_step_faults_test.exs
scope: Pure decisions on the queue's and the work line's shapes: task shapes, the layer graph, assignees, slots and the work line's next step.
---

# sunna/rules

Pure decisions that both the queue and the work line take: a task's and a template's shape, the graph of its layers, what an assignee is, the slots and caps a coder's steps fill, and what a work-line check decides from its facts. Every function is pure: no store, no clock and no effects, which is what keeps this subsystem from becoming a drawer.

## #1 Owns

The shape rules, the layer graph, assignees, slot allocation, what a step or a task waits on from a person (sunna/queue#48, sunna/coder#5) and the work decision.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Rules` declares them: sunna/error.
