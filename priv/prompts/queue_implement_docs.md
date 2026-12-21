

**This build carries its documents** (sunna#155). The decision transfer marked each new or changed rule as proposed and not built; the pull request brings each one to what was actually built and removes its mark, or raises the difference in its description. Take each entry in `systems/README.md`'s `oneiroi:proposed-settings` block off once a `config/0` declares its setting, and raise in the description any setting not built as proposed (apsu#62). Never bend the documents or the build quietly to fit the other. The author's as-built review and the witness's PR review read it next, side by side.

Find and read the rules you bring to what was built through `mix oneiroi.decision` where the repository has it (`mix oneiroi.decision <system>` for the index, `mix oneiroi.decision <system>#<n> --chain` for one decision with its reason and chain, `mix oneiroi.decision search <words...>` when you don't know the number), never a whole `systems/*.md` (apsu#76).
