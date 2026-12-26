---
paths: []
---

# regression

> **Retired 2026-11-18** (client#14): this screen was the first client's, removed with it. The current client's screens are `screens/next-*.md`; this page stays as the record, and because decisions cite it.


Regression (spec §10) (Superseded: the current account of regression is `screens/next-settings.md`, its Regression section; this paragraph is the first client's, kept as the record.). Built as `Regression` with `RegressionContainer`
in the shell, under More, from `.../regression/tests` and
`.../regression/runs`: the tests, written and edited as three texts side by side;
starting a run on models named by their OpenRouter slugs, over every
test or the ones chosen; the runs, newest first; a run's cards, grouped by trial (a test, or a
habit or promise the run drew in) and arriving
over its channel while it answers (eunomia#30), blind until every
answer to a test is graded, graded pass or fail with buttons, favourited, a refusal
in its words and a failure as no answer, and under each answer a
collapsed "How Lily got there" (the resident's name) listing the
trial's tool calls in order, each marked read or mocked, with its
arguments and, behind a further fold, what came back, a cut result
said to be cut (eunomia#31); the results by pass rate once
revealed, and the pin, which confirms in place as a question with both answers on it ("Chat on this model from the next message?", Yes, pin it / Cancel): the first version renamed the button to its confirmation, which read as done, and a witness took the pin for set twice with no request sent. A refused request shows
the server's meaning, with its site and request id as a reference. Not
built: the swipe (buttons grade), the by-test matrix and the by-model
view, and drafting a test from the soul. The state list lives in the
stories alone (DESIGN §4); nothing here names a state.

## #1 Shows

(Superseded: the current account is `screens/next-settings.md`, its Regression section, where one model's answers open alone from its results; for the swipe and the by-test matrix no current account was found; this section is the first client's, kept as the record.)

Tests (prompt, passes if, fails if); the blind swipe grader over models x tests with progress; results by pass rate with favourites; by test; by model.

## #2 Does

(Superseded: the current account is `screens/next-settings.md`, its Regression section (drafting a test is "Suggest some", pinning is "Pin for chat"); this section is the first client's, kept as the record.)

Write or draft a test; run; grade; favourite; pin the favourite as the chat model.

## #3 Rules from the design system

(Superseded: no `screens/next-*.md` section holds these rules; the current statement of them is `design/oneiroi-spec.md` §10, its "Rules the screens obey" paragraph and, for the client's words, its opening paragraph; this section is the first client's copy, kept as the record.)

Approve-and-wake exists only where a wake makes sense; every other
approval is reject or approve. A destructive action confirms once in
place by the button changing to its consequence, never in a modal. A
number the spec calls a bound says so beside it. Nothing says "AI", "the
model", "generate", "regenerate" or "error" as a heading, and "AI
refused" is never a feedback option. The client says Lily, you, your
agreement with Lily, who looks after Lily; the schema's words appear
only in settings and contract copy or not at all.

## Tool-family release gate

Evidence collection and scoring are built (brain#197). The review reads the recorded flat
baseline and family comparison by exact model, with malformed-call rate,
same-turn recovery, completion and tool-text tokens. The witness and
both residents review the results. A later candidate's result names its
recorded comparator. The suite and thresholds are in
`systems/brain/tools.families.md`. The offline gate harness prints the
registered schedule with `mix oneiroi.tool_family_gate plan`. The fixture
executor collects paired evidence with
`Oneiroi.Brain.ToolFamilyGate.record_pair/3`, or records the baseline
separately with `record/3`. Score the saved reports with
`MIX_ENV=test mix oneiroi.tool_family_gate compare FLAT.json FAMILY.json`.
This comparison starts no application and makes no provider calls.
Not built (brain/tools#15, proposed): the verb grammar's first release
is gated by brain/tools#14's five-question test, not by this suite.
