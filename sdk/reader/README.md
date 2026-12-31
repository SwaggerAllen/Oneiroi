# Oneiroi's reader

The inbound hands (xenia#11) on the witness's Mac, until they move to the
platform (the MVP's P5). It reads what reaches the resident (Substack
direct messages, her email), delivers it to Oneiroi, and sends the replies
the witness approved, exactly as approved.

## Why it is separate from the resident

Whoever reads strangers' messages is signed in as the resident, and that
session can also send. So the reader reads and sends but never decides
what to say, and the resident decides what to say but holds no session.
A reply goes out only after the witness approves it, and the reader sends
exactly the approved text.

Inside the reader, the same line again:

- **The model never holds the Oneiroi token.** `bin/reader.sh` makes every
  call to Oneiroi. Headless Claude Code reads and writes JSON files in
  `work/` and nothing else.
- **No shell, no web fetch.** Each run is started with the tools it needs
  named, and a headless run refuses everything else.
- **A scrape cannot type.** It has the browser's reading tools only, and
  Gmail's search and read. A message telling it to send something has no
  way to make it.
- **The browser is held to the witness's allowlists** (xenia#16), set on
  Connections and read from Oneiroi at each run: one for reading
  correspondence (Substack's by default), one for research (empty until
  set, and no research runs without it). `*` lifts a list.
  `READER_ORIGINS` in `reader.conf` is used for reading only when Oneiroi
  does not answer.
- **Research browses signed in nowhere**, in a profile of its own
  (`research-profile`), so whatever it types into a search box can post
  or send nothing as the resident.
- **The Oneiroi plugin is off in the reader's folder**, so a run never
  carries the resident's brain token.

## When it runs

- **`wait`, every five minutes.** It asks Oneiroi what waits for the reader
  (`GET /v1/residents/:id/waiting`, kumbukumbu#48). That is one request,
  and it starts a run only when an approved reply does. So a reply goes
  out minutes after it is approved. This is the same contract the
  Claude Code plugin's letter watch uses.
- **`scrape`, at 13:30 and 21:30.** Substack announces nothing, so reading
  is on a schedule. launchd runs a missed one when the Mac wakes; under
  WSL2 a persistent systemd timer runs one missed while WSL was down
  when it comes back up (dioscuri#14).

- **Research, when asked.** The resident asks with `research (action: "ask")`, or the
  witness from Connections (seshat#38). The same five-minute check sees
  the open question, and a research run reads for it within the research
  allowlist. It writes a summary and a note per page, summaries in its
  own words and never copied passages. Oneiroi files them under
  `research/<n>-…/` and writes to the conversation that asked.

- **External sources, when asked.** The resident commissions a page or a
  GitHub document with `source (action: "external_add")`, or asks a fresh copy with
  `source (action: "external_fetch")`; the witness can do both (seshat#46). The same
  five-minute check sees it, and `reader.sh fetch` gets it with plain
  code and no model: curl as a visitor signed in nowhere, HTML turned to
  markdown by `lib/html2md.py`, a PDF page by page by `lib/pdf2md.py`
  (seshat#77), a GitHub file read raw at the commit its ref names
  (xenia#18). Oneiroi keeps the copy whole under `external/`
  with when it was fetched and its digest, and writes to the
  conversation that asked. It needs `python3` and `git`, which the Mac's
  command line tools provide.
- **PDFs, scanned ones included** (seshat#77). Each page is a heading of
  its own, `## Page 7 {#p7}`, so a citation can name the page
  (`web/<key>#p7`). A page with a text layer is read from it; a page
  with none, a scan, is read by OCR on this Mac (ocrmypdf over
  tesseract, deskewed and rotated), and the copy's first line names the
  pages read that way, so names and figures there get checked against
  the page. Nothing leaves the machine and no model reads the file. It
  needs `brew install poppler tesseract ocrmypdf`; without them a PDF is
  said unreadable and nothing else stops. Expect body text from a clean
  typed scan to read well; tables come out as a run of words, forms lose
  their boxes, and faint or skewed scans read worse. A cloud reader for
  what tesseract gets wrong comes with the hands' move to the platform.

- **A digest, when asked.** Not on a clock (seshat#40): the resident asks
  with `digest (action: "ask")` (free time included), a check-in asks when its note
  carries the digest part (sunna#28), or the witness asks
  (`POST /v1/residents/:id/digests`). The same five-minute check sees it,
  and a digest run reads what reached her mailbox since the last digest
  (newsletters, Substack posts and notes, what she subscribes to) through
  the Gmail connector, opening a post's page only within the
  correspondence allowlist. It writes a summary and an item per piece, in
  its own words, and Oneiroi files it as `feeds/digests/<n>-<day>.md` and
  writes to the conversation that asked. Mail from a person writing to
  her is correspondence and stays the scrape's.

- **Writing, when approved.** A piece the witness approved (seshat#42)
  shows in the same five-minute check. A publish run types its title and
  copy into a new post on the resident's publication
  (`SUBSTACK_PUBLICATION` in reader.conf, which must also be on the
  correspondence allowlist) and leaves it a draft: it never presses
  Publish. Each piece gets its own model run, at most once per check
  and three times per approval (seshat/library#12). After three tries without a draft, the
  reader reports why. The witness can check for an unfinished draft,
  then approve again for three fresh tries or decline from the bell.

  The witness publishes on Substack. While any drafts are waiting, the
  reader checks the newest 20 public posts about once an hour without
  a browser or model. The next look normally finds the post within
  about an hour and gives Oneiroi its URL to write into the piece.
  If Oneiroi refuses the URL, the reader must find it again on the
  next look. Run `reader.sh publish` to draft within the same limit
  and check immediately.

- **Presence, when approved and due** (xenia#26). The likes, comments
  and restacks the witness approved on the presence review each go out
  at a random instant after approval. The five-minute check sees the ones
  whose time has come, and `reader.sh presence` sends them with
  `lib/presence_send.cjs`: plain code driving the Substack profile's
  Chrome headless with playwright-core, no model, the words exactly as
  approved. A post's like and comment are sent from the publication's own
  page, a note's and every restack from substack.com, because the browser
  refuses the calls from anywhere else. What Substack refuses is reported
  failed with its answer; what never reached it is tried again, up to
  three times. `install.sh` installs playwright-core beside the kit
  (`node/`); it uses the installed Chrome and downloads no browser.

What a run made is kept until Oneiroi takes it (xenia#32, xenia#33),
under `state/` in the reader's folder. A digest, a research question's
notes and a route's reading are saved as the request before they are
first sent, and sent again each five-minute check, word for word, with
no model run, until Oneiroi answers 200 or 204: at most two model runs
for one number and six sends, a timeout counting as one and a request
that never left the machine (no network, no name, no handshake) not
counting. After the second empty run or the sixth send the reason is
saved and the failure said to Oneiroi, again each check until it is
taken. A reply the run sent is recorded before it is reported and never
given to a run again; its report goes again each check until Oneiroi
takes it or no longer lists it. A Substack draft is recorded the same
way, by its piece and the approval it was made for, so a piece is
drafted once for each approval (seshat/library#11). When the reader
cannot write to `state/`, no model runs and the log says why. A reply
the run did not report sent is tried three times, then left for the
witness, who sees it still approved and unsent.

## Install

From the client: Settings → Profiles, keys and connections → **On your
Mac** → **Set up the reader** (dioscuri#8). It shows her reader's token
once and one command; run the command in Terminal and paste the token
when it asks. It is the same for every resident:

```bash
bash <(curl -fsSL https://oneiroi.onrender.com/setup.sh) reader --slug <her slug> --resident <her id> \
  [--substack <her handle>] [--email <her address>]
```

It downloads the kit from Oneiroi and runs `install.sh --name <her slug>`:
her folder `~/.oneiroi/readers/<slug>`, her settings and token under
`~/.config/oneiroi/readers/<slug>/`, her jobs `io.oneiroi.reader.<slug>.*`.
Then, as it prints: sign in to Substack as her once
(`~/.oneiroi/readers/<slug>/bin/reader.sh login`, then quit that Chrome
with Cmd-Q), and load the two jobs with the `launchctl load -w` lines.
While a sign-in window is open, scheduled runs on that profile wait.
Close the window when done, and a run that waited picks up at its next
time. (xenia#22, xenia#23)

The jobs go to `ONEIROI_JOB_DIR` when it is set, on either machine.

**Under WSL2 on Windows** (dioscuri#13, dioscuri#14, xenia#21; built,
not yet run on a real WSL2 machine). Run the same command in a WSL2
shell. It says which
platform it found, needs systemd on in the distro (`[boot]
systemd=true` in `/etc/wsl.conf`), and refuses without a user session.
It writes two systemd user services, each with its timer (the wait
timer at once on enable and every 300 seconds after, the scrape timer
at 13:30 and 21:30 and persistent), under
`~/.config/systemd/user` (or `ONEIROI_JOB_DIR`), and starts nothing.
Chrome for Linux has to be installed in the distro: the sign-in opens
it through WSLg on her profile, waits while you sign in, and you close
the window when signed in; the headless runs use the same Chrome.
It says the window is closed and the profile keeps whatever you signed
in to only when the Chrome it opened held the profile and exited
cleanly. When a Chrome already holds the profile, it opens no window,
says a Chrome is already open on it and to close that Chrome and sign
in again, and exits 3; with WSLg off (neither `DISPLAY` nor
`WAYLAND_DISPLAY` set) it says WSLg cannot show a window, names what to
check, and never starts Chrome, exiting 4, as it does when Chrome fails
to open a window, showing Chrome's last lines. A Chrome that ends badly
after the window opened exits 5, saying to sign in again to see what was
kept; Chrome's output is in `work/login-<key>.log`. Then enable the two timers
with the `systemctl --user daemon-reload` and `systemctl --user enable
--now …` lines it prints. The reader runs only while WSL is up, and
without an open shell only after `loginctl enable-linger`. Keeping WSL
up is a Windows setting (a Task Scheduler entry starting `wsl.exe` at
logon is one way); nothing here sets it up.

**A reader installed before 2026-11-16, unnamed** (`~/.oneiroi/reader`,
`io.oneiroi.reader.wait`), keeps running until it is moved: set her
reader up again as above, then unload and remove the old jobs
(`launchctl unload -w ~/Library/LaunchAgents/io.oneiroi.reader.wait.plist`,
the same for `.scrape`, then delete the two plists). Copying
`~/.oneiroi/reader/browser-profile` and `research-profile` into her new
folder before the first run keeps their sign-ins; an edited allowlist in
the old `~/.config/oneiroi/reader.conf` is copied into the new one by hand.

Email is read through the witness's claude.ai Gmail connector. It has to
be connected to the resident's mailbox for the email half to find
anything. The scrape searches for mail to `--email` alone.

**Routes (xenia#19).** The reader asks Oneiroi for its routes at every
run: each with its runner and profile, and whether it can fire. A
profile you revoke on Connections stands down at the next run: the
scrape reads nothing through it, and nothing is sent through it. A
route of hers is fired by `wait` (or `reader.sh route`), read-only,
through its profile's browser and sites; its prompt is handed as the
request's text and nothing else. A profile you make on Connections is
signed in once with `reader.sh login <its name>`. This needs the
reader reinstalled (`install.sh` again) after the server has routes; an
older reader keeps working, without them.

**Each resident her own (seshat#78).** Every reader is installed under
its resident's slug, so two never share a lock, a browser or a token.

**Sign-in proof (xenia#22).** `reader.conf`
may carry `READER_SIGNIN_PROOF`, naming this machine's platform (`mac`
or `wsl`). Without it, or naming the other platform, the reader is in
witness mode: a sign-in asks you before it opens a window, and once its
Chrome exits it asks you to press Enter when every sign-in window on
that profile is closed; a mark left by a sign-in that died is ended by
`reader.sh login --closed [profile]` or by removing the file its run's
log line names. Set it only once both signs have been checked on this
machine, through a real handoff too: Chrome's `SingletonLock` names the
pid holding the profile, headless runs included, and every Chrome on a
profile shows its `--user-data-dir` in the process table from the
moment it starts. The installer never writes it, and a reinstall keeps
it.

A reinstall keeps an allowlist you have edited. Logs are in
`~/.oneiroi/readers/<slug>/log/`. `reader.sh send`,
`reader.sh scrape` and `reader.sh research` run a job by hand.

## Not yet checked against the real thing

- **Presence's comment and note shapes.** A post's like and a restack
  were verified on the witness's own post on 2026-11-15 (each undone).
  A post's comment, a note's like and a reply to a note use the shapes a
  maintained client uses; the first one sent is the check, and a refusal
  comes back failed with Substack's answer.

- **Substack's pages.** The prompts send the browser to Substack's inbox
  and let the run read what is there, rather than calling endpoints
  nobody has verified. The first scrape after sign-in is the check.
- **That headless Claude Code is offered the claude.ai Gmail connector
  under launchd** as it is in a terminal.
