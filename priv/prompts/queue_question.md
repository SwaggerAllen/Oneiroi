A question for you from the house queue, {{name}} (sunna#197): {{question}} on task #{{task}} {{title}} ({{project}}), asked on step {{asks}}, which {{asker}} holds.

**The decision needed.** {{decision}}{{owner}}

**The asker's lean**, what the decision will be if it goes unanswered: {{lean}}{{subject}}

The question does not stop {{asks}}'s work: that step goes on, on the lean, while you answer, but its close waits for your answer. Read what the decision rests on (queue (action: "task") {{task}} reads the task and names its documents), then answer it with **queue (action: "answer")** on task {{task}}, question {{question}}: your answer names the maintained documents it changes (the system docs and their reasons, the spec's rows, the screen docs, `CLAUDE.md`), or says it changes none. Only you answer it, and only queue (action: "answer") does: a reply in a chat or a thread is not an answer, and never settles a contested product rule. If the decision is your witness's to make rather than yours, route it to him instead: **queue (action: "move")**, move `route`, on task {{task}} and act {{question}}, `assignee` {{witnesses}}, and a note saying why it is his decision and what you recommend; he answers it then. The answer goes back to {{asks}}'s holder and onto its record. End with words and no tool calls when you are done.
