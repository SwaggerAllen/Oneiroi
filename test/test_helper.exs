# The succession's rehearsal (janus#27) is a cadence, never a gate: run by
# `mix oneiroi.succession.rehearse` and its workflow, never by `mix test`.
ExUnit.start(exclude: [:rehearsal])

# The pool's default, :auto, again (2026-12-02): :manual, set with the
# async suite (conventions §17), made every background process still
# writing after its test ended (the eventual step threads, the span
# writer) die on an ownership exit, and their crash loops took the
# Commanded app down on CI. With the async suite off every file runs
# sync in a shared sandbox; :manual comes back with the async suite.
Ecto.Adapters.SQL.Sandbox.mode(Oneiroi.Repo, :auto)

# The table async tests register in (`Oneiroi.SandboxCallers`, apsu#47),
# owned by this process, which lives for the whole run.
:ok = Oneiroi.SandboxCallers.start()

# The table a test's own settings live in (`Oneiroi.DataCase.configure/1`).
:ok = Oneiroi.Config.start_overrides()
