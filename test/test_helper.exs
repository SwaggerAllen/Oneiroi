# The succession's rehearsal (janus#27) is a cadence, never a gate: run by
# `mix oneiroi.succession.rehearse` and its workflow, never by `mix test`.
ExUnit.start(exclude: [:rehearsal])

# Manual from the start (conventions §17): a process no test owns or
# allowed fails on its first query rather than taking an auto checkout,
# which commits outside every sandbox. Until 2026-12-02 the suite ran in
# the pool's default, :auto, so during the async phase an unowned
# process's writes were committed for good.
Ecto.Adapters.SQL.Sandbox.mode(Oneiroi.Repo, :manual)

# The table async tests register in (`Oneiroi.SandboxCallers`, apsu#47),
# owned by this process, which lives for the whole run.
:ok = Oneiroi.SandboxCallers.start()

# The table a test's own settings live in (`Oneiroi.DataCase.configure/1`).
:ok = Oneiroi.Config.start_overrides()
