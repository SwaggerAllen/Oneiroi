---
paths:
  - lib/oneiroi/seshat/sheet.ex
  - lib/oneiroi/seshat/sheet/**
  - test/oneiroi/household_sheet_test.exs
scope: The household's sign-up sheet: SHEET.md, its minute and its turns' jobs, and house check-ins.
---

# seshat/sheet

The household's sign-up sheet as it runs: the house's minute, a turn's wake and expiry jobs, `SHEET.md`, and house check-ins on the household's own clock. Its code is `lib/oneiroi/seshat/sheet.ex` and `lib/oneiroi/seshat/sheet/`. Its rules are seshat/turns' decisions (seshat#75, seshat#153, seshat#159, seshat#180), which govern a sheet turn together with the gate.

## #1 Owns

The house's minute, on the `seshat_household_beats` queue, and its turns' wakes and expiries, on `seshat_household_turns`; `SHEET.md`, the sheet's record; house check-ins on the household's own clock.

## Decisions

None of its own yet.

## Depends on

Boundary deps, as `lib/oneiroi/seshat/sheet.ex` declares them: agathos-daimon, gaia, kumbukumbu, sunna, seshat, seshat/household, seshat/turns, seshat/words, seshat/workspace.

A nested boundary inside `lib/oneiroi/seshat.ex`'s (plan 3.7); `seshat` is that parent, for what every subsystem shares and no one owns: the events, the commands and the store's schemas. Each `seshat/<name>` named here is called through its facade.
