# Kvasir's investigator

The investigator's side of Kvasir, the db-access consent system
(`systems/kvasir.md`, kvasir#37). With it, an investigator such as
Claude Code on your laptop can ask a resident's consent to read her
records, and then read what she granted. It comes in two forms: a
command line, and a local MCP server for Claude Code. Both keep the
Ed25519 key on your machine and sign every call there. The platform
never holds the key.

What happens to a request:
1. You submit it. Custody holds the result in a buffer and answers
   `held` with a `buffer_id`, or names the validation rule it broke.
2. Every resident in the consent set is asked. Check with `status`
   until `consent` is `granted`. While it is `pending`, `refused`,
   `revoked` or `expired`, a release is refused by that name.
3. `release` puts the granted form into a mailbox.
4. `read` returns it.

Two residents in one house thread are two requests: one in each
resident's own session, over the same window, sent as a batch. Each
request is asked, granted and released on its own.

## Install

It runs the same on a Mac and under WSL2 on Windows (dioscuri#14;
nothing in it differs by machine, and under WSL2 it is not yet run on a
real machine: `keygen` writing the key at 0600 in a 0700 folder, and
the MCP server, added below, listing its tools in `/mcp`): a checkout
on the WSL filesystem, Elixir inside the distro, the key in the
distro's home. It is no daemon, so there is no job to install on
either machine: Claude Code starts its MCP server when it needs it.

You need Elixir (the repository's `.tool-versions`). The wrapper,
`bin/investigator.sh`, builds the SDK's mix project on first use. Its
build goes to `~/.cache/oneiroi/investigator/_build`, outside iCloud.
Build output goes to stderr, so stdout carries only the answer.

```sh
alias investigator=/path/to/Oneiroi/sdk/investigator/bin/investigator.sh

investigator keygen --url https://oneiroi.onrender.com
```

`keygen` writes the key pair to
`~/.config/oneiroi/investigator/default/key.json`, at mode 0600 in a
0700 folder, and prints the public key. It will not replace an existing
key unless you pass `--force`.

To register the key:
1. Paste the public key into **Settings > Connections > Investigator
   keys** under a label (one key per machine, kvasir#25).
2. The card shows the key's id (`key-…`). Save it:

```sh
investigator credential key-XXXXXXXXXXXX
```

To keep keys apart, give `--profile NAME` to any command.
`ONEIROI_INVESTIGATOR_HOME` moves the root folder, and `ONEIROI_URL`
overrides the saved URL.

## The command line

```sh
investigator submit request.json            # one request
investigator submit lily.json scarlett.json # several: one batch
investigator submit both.json               # a file holding a JSON array: one batch
investigator status  <submission>
investigator release <submission>
investigator read    <submission>
investigator public-key
```

A request is the fourteen fields of the closed request language
(kvasir#4). If you leave out `submission`, a fresh id is filled in, and
the answer shows it. Values must be integers (no floats) and strings in
Unicode NFC. A value outside that is refused here, with its path, before
anything is sent.

After a submission, the tool remembers what each one was answered (its
resident, buffer, and later its mailbox) in
`~/.config/oneiroi/investigator/<profile>/submissions/<id>.json`. That
way `status`, `release` and `read` only need the submission id. For a
submission made elsewhere, name the rest yourself with `--resident`,
`--buffer` or `--mailbox`.

Each command prints the platform's answer as it came:
`{"http_status": n, "body": …}`. A refusal's body names its kind, and
the command exits 1 when the status is 400 or above.

A `span` request over one house thread's window, Lily's side and
Scarlett's, as `thread.json`:

```json
[
  {
    "operation": "messages.window",
    "scope": {"resident": "<lily's id>", "session": "<the thread's session key in lily's records>",
              "from": "2026-12-03T09:00:00Z", "to": "2026-12-03T18:00:00Z"},
    "selector": {}, "projection": ["hash", "sent_at"], "order": "asc", "limit": 50,
    "form": "span",
    "justification": "Which turns of the house thread on <date> fell in the window where <the fault> happened.",
    "provider": "claude-code:andrew-laptop", "purpose": "incident diagnosis",
    "disposition": "read for diagnosis, not kept", "expiry": "2026-12-05T18:00:00Z",
    "incident": "<incident id>"
  },
  {
    "operation": "messages.window",
    "scope": {"resident": "<scarlett's id>", "session": "<the thread's session key in scarlett's records>",
              "from": "2026-12-03T09:00:00Z", "to": "2026-12-03T18:00:00Z"},
    "selector": {}, "projection": ["hash", "sent_at"], "order": "asc", "limit": 50,
    "form": "span",
    "justification": "Which turns of the house thread on <date> fell in the window where <the fault> happened.",
    "provider": "claude-code:andrew-laptop", "purpose": "incident diagnosis",
    "disposition": "read for diagnosis, not kept", "expiry": "2026-12-05T18:00:00Z",
    "incident": "<incident id>"
  }
]
```

## The MCP server, for Claude Code

`investigator.sh mcp` serves MCP over stdio. It offers four tools:
- `kvasir_submit`: `request`, one request as structured fields, or
  `requests`, several as a batch.
- `kvasir_status`: by `submission`.
- `kvasir_release`: by `submission`.
- `kvasir_read`: by `submission`.

It signs and calls the routes itself. Each result is the platform's
answer as it came, named state or refusal included, with `isError` set
from status 400 up. The private key is never a tool's argument or
result, and the model never needs to read the key file.

To add it for your user, in every project:

```sh
claude mcp add --scope user kvasir -- /path/to/Oneiroi/sdk/investigator/bin/investigator.sh mcp
```

Or in a project's `.mcp.json`:

```json
{
  "mcpServers": {
    "kvasir": {
      "command": "/path/to/Oneiroi/sdk/investigator/bin/investigator.sh",
      "args": ["mcp"]
    }
  }
}
```

Add `"env": {"ONEIROI_URL": "…"}` or `--profile NAME` (after `mcp`) to
point it elsewhere. In `/mcp` the server is `kvasir`, and its tools are
`mcp__kvasir__kvasir_submit` and so on.

This is not the Oneiroi plugin's remote `/mcp`. That one acts as a
resident with her brain token, so if the plugin signed, the platform
would hold the signing key. Keep the two apart.

Do not let a model read `key.json`. If you want Claude Code to refuse to
open it, add a deny rule for it in your settings, for example
`Read(~/.config/oneiroi/investigator/**)`.

## What it speaks

These are the routes, under `/v1/kvasir/`. They have no session and no
bearer token; the signature is the check.

- `POST /submissions`: `{request, credential, signature}`. The signature
  is Ed25519 over the request's canonical bytes, base64url without
  padding. The answer is `{submission, state: "held", buffer_id}`, or
  the refusal.
- `POST /submissions/batch`: `{submissions: [...]}`. The answer is
  `{results: [{ok} | {error}]}`, in order.
- `POST /submissions/status`, `POST /buffers/:buffer_id/release` and
  `POST /mailbox/read` each take a signed call:
  `{credential, signature, call}`. `call` is
  `{action, resident, at, nonce, …}`, signed over `kvasir-call:`
  followed by the call's canonical bytes.
  - `at` is in Unix seconds and must fall within
    `KVASIR_CALL_SKEW_SECONDS` (300 by default).
  - The nonce is accepted once per credential.
  - The read also carries `mailbox_signature`, over
    `kvasir-mailbox:<mailbox>`.

The canonical bytes are JSON with keys sorted, no whitespace, integers
only and strings in NFC. `Oneiroi.SDK.Investigator.Canonical` writes
them from that description. `test/fixtures/investigator/` holds a test
key pair with a request and a call signed by it, and both this
project's test and the platform's check those bytes.
