# Oneiroi

## Reading the system docs

Read decisions through `mix oneiroi.decision`, never by opening a whole
`systems/*.md` or a subsystem file `systems/<system>/<subsystem>.md`
(apsu#56, apsu#76, apsu#91):

- `mix oneiroi.decision <system>`: the doc's index, every decision id
  with its title, and a split system's subsystems with their scopes;
  `mix oneiroi.decision <system>/<subsystem>` for one subsystem's.
- `mix oneiroi.decision <system>#<n> [--chain]` (or
  `<system>/<subsystem>#<n>`): one decision with its
  reason, what changes it, what cites it and the code citing it;
  `--chain` follows it to its latest amendments, and `--text` adds each
  pointer's old text, read from git (apsu#77).
- `mix oneiroi.decision search <words...> [--system <name>]`: the
  decisions matching the words, for when you don't know the number.

Everything else about this repository is in `CLAUDE.md`: read it first.
