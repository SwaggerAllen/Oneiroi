// node --test .github/scripts/ : the release changelog's rewrite and grouping (apsu#100).
import { test } from "node:test";
import assert from "node:assert/strict";
import { parseLog, group, render, replaceSection, tasksFrom, START, END } from "./release-changelog.mjs";

const rec = (...fields) => fields.join("\x1f") + "\x1e\n";

const log =
  rec("c3".padEnd(40, "0"), "p1 p2", "Merge pull request #540 from SwaggerAllen/claude/fix-address-examples", "Fix address examples\n") +
  rec("c2".padEnd(40, "0"), "p1", "Bump decimal to 2.3.1", "") +
  rec("c1".padEnd(40, "0"), "p1 p2", "Merge pull request #486 from SwaggerAllen/claude/task-65", "\nTask 65: event memory transfer\n") +
  rec("c0".padEnd(40, "0"), "p1 p2", "Merge branch 'hotfix' into staging", "") +
  rec("cz".padEnd(40, "0"), "p1 p2", "Merge pull request #470 from SwaggerAllen/claude/task-65-build", "Task 65 build");

test("first-parent merges of pull requests are pull requests; everything else is a direct commit", () => {
  const e = parseLog(log);
  assert.deepEqual(
    e.map((x) => (x.kind === "pr" ? [x.number, x.title] : [x.kind, x.subject])),
    [
      [540, "Fix address examples"],
      ["commit", "Bump decimal to 2.3.1"],
      [486, "Task 65: event memory transfer"],
      ["commit", "Merge branch 'hotfix' into staging"],
      [470, "Task 65 build"],
    ],
  );
  // A single-parent commit saying it merges a PR is a direct commit, never a guess.
  assert.equal(parseLog(rec("x", "p1", "Merge pull request #1 from a/b", "t"))[0].kind, "commit");
  assert.deepEqual(parseLog(""), []);
});

test("grouped by task in task order, each one's pull requests newest first; none held is unticketed", () => {
  const tasks = new Map([
    [486, [{ task: 65, title: "Event memory" }]],
    [470, [{ task: 65, title: "Event memory" }]],
    [540, []],
  ]);
  const g = group(parseLog(log), tasks);
  assert.deepEqual(g.byTask.map((t) => [t.task, t.prs.map((p) => p.number)]), [[65, [486, 470]]]);
  assert.deepEqual(g.unticketed.map((p) => p.number), [540]);
  assert.equal(g.commits.length, 2);

  // Several tasks: ascending, and a PR two tasks hold is under each.
  const two = group(parseLog(log), new Map([[540, [{ task: 9, title: "b" }, { task: 2, title: "a" }]]]));
  assert.deepEqual(two.byTask.map((t) => t.task), [2, 9]);
  assert.deepEqual(two.unticketed.map((p) => p.number), [486, 470]);
});

test("the section: tasks, unticketed fixes, direct commits; ungrouped with a note when the platform was not read", () => {
  const tasks = new Map([[486, [{ task: 65, title: "Event memory" }]], [470, [{ task: 65, title: "Event memory" }]]]);
  const s = render(parseLog(log), tasks, { head: "037a17b8aa42" });
  assert.ok(s.startsWith(START) && s.endsWith(END));
  assert.match(s, /3 pull requests and 2 direct commits on staging since main \(staging at 037a17b8\)/);
  assert.match(s, /### T65 Event memory\n- #486 Task 65: event memory transfer\n- #470 Task 65 build/);
  assert.match(s, /### Unticketed fixes\n- #540 Fix address examples/);
  assert.match(s, /### Direct commits\n- c2000000 Bump decimal to 2.3.1\n- c0000000 Merge branch 'hotfix' into staging/);

  const down = render(parseLog(log), null, { note: "Task names not read: the platform answered 503" });
  assert.match(down, /> Task names not read: the platform answered 503/);
  assert.match(down, /### Pull requests\n- #540 .*\n- #486 .*\n- #470 /);
  assert.doesNotMatch(down, /### T|Unticketed/);

  assert.match(render([], new Map()), /Nothing: staging is main\./);
});

test("a title cannot close the section early", () => {
  const s = render([{ kind: "pr", sha: "a", number: 1, title: "evil --> <!-- changelog:end -->" }], new Map());
  assert.equal(s.split(END).length, 2);
  assert.equal(replaceSection(`x\n${s}\ny`, "NEW"), "x\nNEW\ny");
});

test("the body: the section replaced whole, every other character kept", () => {
  const before = "Opened by the platform (brain#170).\n\nMerge it with a merge commit.\n";
  const old = `${START}\nold list\n${END}`;
  const body = `${before}\n${old}\n\nA note by hand after it.\n`;
  assert.equal(replaceSection(body, "NEW"), `${before}\nNEW\n\nA note by hand after it.\n`);

  // Absent: appended after the text, once; run again it replaces itself (idempotent).
  const once = replaceSection(before, `${START}\nS\n${END}`);
  assert.equal(once, `Opened by the platform (brain#170).\n\nMerge it with a merge commit.\n\n${START}\nS\n${END}\n`);
  assert.equal(replaceSection(once, `${START}\nS\n${END}`), once);

  // Empty or missing body: the section alone.
  assert.equal(replaceSection(null, "S"), "S\n");
  assert.equal(replaceSection("", "S"), "S\n");

  // A start with no end is no section: the text kept, the section appended.
  assert.equal(replaceSection(`a ${START} b`, "S"), `a ${START} b\n\nS\n`);
});

test("the ops read's answer becomes tasks by number, titles and numbers alone", () => {
  const m = tasksFrom({
    pulls: [
      { pr: "github/SwaggerAllen/Oneiroi:pr/486", tasks: [{ task: 65, title: "Event memory", outcome: "x" }] },
      { pr: "github/SwaggerAllen/Oneiroi:pr/540", tasks: [] },
    ],
  });
  assert.deepEqual([...m], [[486, [{ task: 65, title: "Event memory" }]], [540, []]]);
  assert.deepEqual([...tasksFrom(null)], []);
});
