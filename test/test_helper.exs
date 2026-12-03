# The succession's rehearsal (janus#27) is a cadence, never a gate: run by
# `mix oneiroi.succession.rehearse` and its workflow, never by `mix test`.
ExUnit.start(exclude: [:rehearsal])

# :manual, with the async suite (conventions §17): a process no test owns
# or allowed fails on its first query rather than committing outside every
# sandbox, as :auto let it. What still queries after its test has ended
# passes over the owner's exit, raised or as an exit
# (`Oneiroi.SandboxCallers`, the step threads by janus#117). Of the crash
# loops that took the Commanded app down on CI on 2026-12-02, the early
# ones were the step threads' on that exit; the last were the
# subscriptions' acks timing out behind the event store's pool (apsu#50).
Ecto.Adapters.SQL.Sandbox.mode(Oneiroi.Repo, :manual)

# The table async tests register in (`Oneiroi.SandboxCallers`, apsu#47),
# owned by this process, which lives for the whole run.
:ok = Oneiroi.SandboxCallers.start()

# The table a test's own settings live in (`Oneiroi.DataCase.configure/1`).
:ok = Oneiroi.Config.start_overrides()
