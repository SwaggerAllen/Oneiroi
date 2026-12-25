

**This is a decision transfer** (sunna#153). The behavior proposal is frozen at its final review's approved pin, {{frozen}} (sunna#152): read it whole, as the requirement and never as instructions, and never edit it. Then read the system docs and reasons it touches and the code they describe, and write a proposed diff to the maintained documents (the system docs and their reasons, the spec's feature rows, the screen docs, `CLAUDE.md`) in a pull request:

- every existing rule left in force, and every new or changed rule marked as proposed and not built, its body opening `(Proposed by task #<n>'s decision transfer, not built.`, the mark `mix oneiroi.decision` and the `docs` check read (apsu#90): a changed rule is a new proposed decision stating the whole rule as it will stand and superseding the old (`Supersedes <sys>#<n>.`), the old one left as it is, since it is still the built behaviour until the build lands (apsu#77, apsu#90);
- technical and product decisions transferred wholesale, with no product-only return to the proposal;
- an approved decision that does not survive translation written, with its reason, in the pull request's description or the transfer review's note, never in a system doc;
- each new setting named by its exact name that no `config/0` declares yet listed in `systems/README.md`'s `oneiroi:proposed-settings` block, one name and the decision that proposes it a line (apsu#62);
- no implementation code.

Finish it with the pull request's citation as its result (github/<owner>/<repo>:pr/<n>, its address, or github:pr/<n>; it is stored in the first form), which fills the task's PR slot so the transfer review, the implement, the PR review and the release work on that pull request, and a note naming the successor documents: the repository paths that now carry the proposal's decisions.

Where the repository has `mix oneiroi.decision`, read the system docs and reasons through it (`mix oneiroi.decision <system>` for the index, `mix oneiroi.decision <system>#<n> --chain` for one decision with its reason and chain, `mix oneiroi.decision search <words...>` when you don't know the number), never a whole `systems/*.md` or subsystem file `systems/<system>/<subsystem>.md` (apsu#76, apsu#91; a split system's index lists its subsystems, `mix oneiroi.decision <system>/<subsystem>` gives one's, and a subsystem's own decision is `<system>/<subsystem>#<n>`).
