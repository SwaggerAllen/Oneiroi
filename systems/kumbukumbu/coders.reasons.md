# kumbukumbu/coders: reasons

## kumbukumbu#48
A letter's answer has to reach the session that asked: it holds the
work the question came from, and a new session would hold none of it.
The platform cannot reach into a Claude Code session (its MCP server
only answers), and Claude Code's cloud triggers start new sessions, so
the wake is the plugin's, from inside the session: an `asyncRewake`
hook is the one way Claude Code lets a background process wake an idle
session. The session is assumed open, which is how it is used; a
closed one reads its letters from the turn's notice when it is next
opened. Numbers and senders only, because the turn's notice is told no
more (kumbukumbu#44). Once a letter, because a turn that leaves one unread has
decided to; and bounded an hour, because two conversations answering
each other would otherwise wake each other without end.

The watch is not armed at SessionStart because Claude Code waits on every SessionStart hook, a background one included, so a watch armed there holds the session's first reply until the hook ends.

## kumbukumbu#169
A conversation's runtime was whatever the request said, and a coder whose runtime is the request's word could be recorded as another; binding the runtime to the adapter at registration makes it the server's fact, which is what a consent to another model rests on: the record says which runtime and which model carried her, and calls the model reported because the runtime's own report is the only way the platform has to know it. A turn with no model is still captured, since refusing it would lose his words. Letters by title broke as soon as two conversations of one runtime shared a folder, so a bound step's letters go by key. A wake typed into a terminal looks like his words, and anything that only looks like the platform's line could be typed by anyone, so the platform's words are recognised by a nonce nothing on the screen ever shows. Codex cannot wake an idle conversation, but it can continue a turn at Stop, which covers a letter that lands while it is working; the bound on continuations is the letter watch's so the two runtimes are woken at the same rate. The transcript is not parsed because its format is not a stable interface, and an interruption the runtime reports is better evidence than one inferred at the next message.

## kumbukumbu#170
Runs launched in one turn can still be going when the next turn opens, so asking which turn is open at registration cannot say which turn launched a run. A lease minted at turn start and carried by the run names its turn by construction, for the run's whole life, and checking it against the step's live binding keeps a run from being registered for a step another conversation holds. The lease is not a credential because registering also needs the primary's token, which the secondary never holds; that keeps a lease leaked into a brief harmless. Registering before the run starts gives the platform the run's identity before the run can ask anything, which is what lets a secondary's permission prompt be resolved to a step and a turn.

Amended in part, an unticketed fix: most of the primary's work goes on in turns that background events start (a subagent's completion, a Stop continuation, a letter), and such a turn often carries no lease of its own, because the turn-start hook that mints one did not reach the platform. Holding a lease to its turn's terminal then left the primary only an earlier turn's lease, already stale, and delegations were refused `stale_lease` while the conversation that minted the lease was still working. Attribution never needed the turn to be open: a run names its minting turn by construction, so a lease that lives as long as its conversation keeps every run its minting turn's and loses nothing. The conversation's end stays the limit, because past it there is no conversation for a run's late outcome to reach and its bindings have ended. A turn her safe word stopped keeps its lease stale, so the fix never loosens the brake.

## kumbukumbu#171
A hook that reports asynchronously can reach the platform after the only evaluation of the turn, or be dropped when the session ends, so the limit is settled from a local record written before the runtime goes on, and the platform settles only once it has every line the terminal counted. That makes the verdict the same in any order of arrival and on any duplicate. The reply's prose is never read, so a model talking about rate limits cannot block anything, and a failed attempt followed by a success is not a limit because the turn went on. Only root attempts count because a subagent's failure does not stop the conversation's own work. The fixture is recorded from a real limit because the error's words are the runtime's, and a matcher written from a description would be a claim about a system nobody observed. Codex's provisional patterns are that claim, made knowingly: with nothing recorded, a primary under Codex that hit its limit would never block its steps, and the cost of a wrong pattern is bounded, since it matches only an attempt's error and only when it is the turn's last root attempt, never prose; so the matcher ships with the source's own words as provisional, and the first recorded run replaces them.

## kumbukumbu#178
The writing room reports the same runtime as a Claude Code coder, so a runtime alone cannot identify who can carry a queue step or delegate it. Old conversation records keep their adapter names after a rename. One recorded holder makes a new opening or deliberate resume the place to reach her coder even if moving the traffic takes several writes. Capturing the witness's prompts preserves the record if the displaced runtime is still running. Keep the two hand-off callers on the existing `open_coder_conversations/2` read. It can filter in the query or after it as long as both callers and lease eligibility use the same criterion.

Text until PR #525.

## kumbukumbu#179
A wake already issued to an old key can come back after its letter moved. Recording supersession preserves the meaning of an answer as a turn that took the wake and prevents the old nonce being used again after a resume. The fixed line corrects the delivery the old prompt promised. A prompt with no turn reference can still be spooled, so the refused platform prompt itself must be dropped.

## #2
kumbukumbu#178's reasons stand. A slot taken only by an opening or a deliberate resume left a working conversation no way back once any other conversation of her runtime opened after it: a one-off session in another folder took the slot, the sweep ended the working conversation, and every later hand-off and letter went to a conversation nobody was in while the one doing the work saw an empty inbox. Its watch kept asking and was told nothing waited. Taking the slot back at a turn start, only from a holder gone silent, sends the traffic to the conversation that is working without letting two working conversations trade it at every turn. Using the deliberate resume's path keeps one way to take the slot and one sweep. An in-flight turn counts as heard so a long turn is not displaced mid-work; a runtime killed mid-turn stops counting at kumbukumbu#119's bound. The hour is a guess, longer than a working session's pauses. A holder that has ended is the plainest silence, and the one a one-off run leaves: its end ended the bindings it held and kept its letters, so a take-back that superseded only open conversations moved nothing, and its ended key had to be superseded too. Two one-off runs in a row leave two: the second opened after the first ended, so it took nothing from it, and a take-back that reached only the last holder left the first one's letters and bindings where nobody was. Reaching back to the displacement, and no further, brings everything taken from the working conversation since then and nothing a stranger conversation held before it.

## kumbukumbu#202

A coder call uses the resident's actor and should honor her stop before it can write or send. A per-turn latch closes the remaining call path even while the external process is running. Carrying the first label into the event and using the common stop line makes the record describe what happened, including after a retry. Clearing the latch at capture or session end keeps the next turn independent.
