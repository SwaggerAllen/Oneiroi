// The release pull request's "What's merging" section (apsu#100): every
// pull request merged into staging since main, grouped by the house task
// that holds it, rewritten whole between its markers on each push to
// staging by .github/workflows/release-changelog.yml. Everything else in
// the body (brain#170's words, anything written by hand) is left as it is.
//
// No dependencies: node 22, git and gh, as the runner has them.
//
//   node .github/scripts/release-changelog.mjs            write the open release PR
//   node .github/scripts/release-changelog.mjs --dry-run  print the section, write nothing
//   --base <ref> --head <ref>                             another range (default origin/main, origin/staging)

import { execFileSync } from "node:child_process";
import { writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

export const START = "<!-- changelog:start -->";
export const END = "<!-- changelog:end -->";
const MAX_ASK = 300; // the ops read's own bound

// ---- pure: what git says ----

// One record a first-parent commit of `git log --format=%H%x1f%P%x1f%s%x1f%b%x1e`:
// a merge of a pull request ("Merge pull request #n from ..."), its title
// the body's first line as GitHub writes it; anything else a direct commit.
export function parseLog(text) {
  return text
    .split("\x1e")
    .map((r) => r.replace(/^\n+/, ""))
    .filter((r) => r.trim() !== "")
    .map((r) => {
      const [sha, parents = "", subject = "", body = ""] = r.split("\x1f");
      const merge = parents.trim().split(/\s+/).length > 1;
      const m = merge && /^Merge pull request #(\d+) from /.exec(subject);
      if (m) {
        const title = body.split("\n").map((l) => l.trim()).find((l) => l !== "") || null;
        return { kind: "pr", sha, number: Number(m[1]), title };
      }
      return { kind: "commit", sha, subject: subject.trim() };
    });
}

// ---- pure: the section ----

const clean = (s) => String(s ?? "").replace(/<!--|-->/g, "").replace(/\s+/g, " ").trim();

// `entries` newest first, as git log gives them; `tasks` a Map from a
// pull request's number to its tasks ([{task, title}]), or null when the
// platform was not read, with `note` saying why.
export function group(entries, tasks) {
  const prs = entries.filter((e) => e.kind === "pr");
  const commits = entries.filter((e) => e.kind === "commit");
  if (tasks === null) return { byTask: [], unticketed: [], prs, commits, read: false };

  const byTask = new Map();
  const unticketed = [];
  for (const pr of prs) {
    const held = tasks.get(pr.number) || [];
    if (held.length === 0) unticketed.push(pr);
    for (const t of held) {
      if (!byTask.has(t.task)) byTask.set(t.task, { task: t.task, title: t.title, prs: [] });
      byTask.get(t.task).prs.push(pr);
    }
  }
  const ordered = [...byTask.values()].sort((a, b) => a.task - b.task);
  return { byTask: ordered, unticketed, prs, commits, read: true };
}

const prLine = (pr) => `- #${pr.number} ${clean(pr.title) || "(title not read)"}`;
const commitLine = (c) => `- ${c.sha.slice(0, 8)} ${clean(c.subject)}`;

export function render(entries, tasks, { head = null, note = null } = {}) {
  const g = group(entries, tasks);
  const lines = [START, "## What's merging", ""];
  const counts = `${g.prs.length} pull request${g.prs.length === 1 ? "" : "s"} and ${g.commits.length} direct commit${g.commits.length === 1 ? "" : "s"}`;
  lines.push(`${counts} on staging since main${head ? ` (staging at ${head.slice(0, 8)})` : ""}. Tasks in task order, each one's pull requests newest first.`);
  if (note) lines.push("", `> ${clean(note)}`);

  if (g.read) {
    for (const t of g.byTask) lines.push("", `### T${t.task} ${clean(t.title)}`, ...t.prs.map(prLine));
    if (g.unticketed.length) lines.push("", "### Unticketed fixes", ...g.unticketed.map(prLine));
  } else if (g.prs.length) {
    lines.push("", "### Pull requests", ...g.prs.map(prLine));
  }
  if (g.commits.length) lines.push("", "### Direct commits", ...g.commits.map(commitLine));
  if (!g.prs.length && !g.commits.length) lines.push("", "Nothing: staging is main.");

  lines.push(
    "",
    "<sub>Rewritten on every push to staging by `.github/workflows/release-changelog.yml` (apsu#100); an edit inside this section is lost on the next one.</sub>",
    END,
  );
  return lines.join("\n");
}

// The body with its section replaced whole, or appended when it has none;
// every other character kept. A start marker with no end after it is
// treated as no section, and the new one appended.
export function replaceSection(body, section) {
  const text = body ?? "";
  const s = text.indexOf(START);
  const e = s === -1 ? -1 : text.indexOf(END, s);
  if (s !== -1 && e !== -1) return text.slice(0, s) + section + text.slice(e + END.length);
  return text.replace(/\s*$/, "") + (text.trim() === "" ? "" : "\n\n") + section + "\n";
}

// The ops read's answer as the Map `group` takes, by number.
export function tasksFrom(answer) {
  const map = new Map();
  for (const p of answer?.pulls ?? []) {
    const m = /:pr\/(\d+)$/.exec(p.pr || "");
    if (m) map.set(Number(m[1]), (p.tasks || []).map((t) => ({ task: t.task, title: t.title })));
  }
  return map;
}

// ---- impure: git, gh, the platform ----

const run = (cmd, args, opts = {}) => execFileSync(cmd, args, { encoding: "utf8", maxBuffer: 64 << 20, ...opts });

function arg(name, dflt) {
  const i = process.argv.indexOf(name);
  return i === -1 ? dflt : process.argv[i + 1];
}

async function readTasks(repo, numbers) {
  const url = (process.env.ONEIROI_URL || "https://oneiroi.onrender.com").replace(/\/+$/, "");
  const token = process.env.ONEIROI_OPS_TOKEN || "";
  if (!token) return { tasks: null, note: "Task names not read: the ONEIROI_OPS_TOKEN secret is not set, so every pull request is listed ungrouped." };
  if (numbers.length === 0) return { tasks: new Map(), note: null };

  const tasks = new Map();
  try {
    for (let i = 0; i < numbers.length; i += MAX_ASK) {
      const prs = numbers.slice(i, i + MAX_ASK).map((n) => `github/${repo}:pr/${n}`).join(",");
      const res = await fetch(`${url}/v1/ops/pulls/tasks?prs=${encodeURIComponent(prs)}`, {
        headers: { authorization: `Bearer ${token}`, accept: "application/json" },
        signal: AbortSignal.timeout(20_000),
      });
      if (!res.ok) throw new Error(`the platform answered ${res.status}`);
      for (const [k, v] of tasksFrom(await res.json())) tasks.set(k, v);
    }
    return { tasks, note: null };
  } catch (e) {
    return { tasks: null, note: `Task names not read: ${e.message}; every pull request is listed ungrouped.` };
  }
}

// GitHub's own title, the merge commit's line when it cannot be read.
function titles(repo, entries) {
  for (const e of entries) {
    if (e.kind !== "pr") continue;
    try {
      e.title = run("gh", ["api", `repos/${repo}/pulls/${e.number}`, "--jq", ".title"]).trim() || e.title;
    } catch {
      // keep the merge commit's
    }
  }
}

function releasePr(repo) {
  const open = JSON.parse(
    run("gh", ["pr", "list", "--repo", repo, "--base", "main", "--head", "staging", "--state", "open", "--json", "number,body,headRefName,baseRefName,isCrossRepository"]),
  );
  return open.find((p) => p.headRefName === "staging" && p.baseRefName === "main" && !p.isCrossRepository) || null;
}

async function main() {
  const dry = process.argv.includes("--dry-run");
  const repo = process.env.GH_REPO || "SwaggerAllen/Oneiroi";
  const base = arg("--base", "origin/main");
  const head = arg("--head", "origin/staging");

  const pr = dry ? null : releasePr(repo);
  if (!dry && !pr) {
    console.log("No release pull request (staging into main) is open: nothing to write.");
    return;
  }

  const log = run("git", ["log", "--first-parent", "--format=%H%x1f%P%x1f%s%x1f%b%x1e", `${base}..${head}`]);
  const entries = parseLog(log);
  titles(repo, entries);
  const numbers = entries.filter((e) => e.kind === "pr").map((e) => e.number);
  const { tasks, note } = await readTasks(repo, numbers);
  if (note) console.log(`::warning::${note}`);
  const section = render(entries, tasks, { head: run("git", ["rev-parse", head]).trim(), note });

  if (dry) {
    console.log(section);
    return;
  }

  const body = replaceSection(pr.body, section);
  if (body === (pr.body ?? "")) {
    console.log(`#${pr.number}: its section is already current.`);
    return;
  }
  const file = join(mkdtempSync(join(tmpdir(), "changelog-")), "body.json");
  writeFileSync(file, JSON.stringify({ body }));
  run("gh", ["api", "-X", "PATCH", `repos/${repo}/pulls/${pr.number}`, "--input", file, "--silent"]);
  console.log(`#${pr.number}: section rewritten (${numbers.length} pull requests).`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.log(`::warning::release changelog not written: ${e.message}`);
    process.exit(1);
  });
}
