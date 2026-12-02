# The succession's rehearsal (janus#27) is a cadence, never a gate: run by
# `mix oneiroi.succession.rehearse` and its workflow, never by `mix test`.
ExUnit.start(exclude: [:rehearsal])

# SPIKE (refactor A4): manual from the start, so a process with no owner
# (an event folded after its async test ended) fails instead of taking
# an auto checkout that commits outside every sandbox.
Ecto.Adapters.SQL.Sandbox.mode(Oneiroi.Repo, :manual)
