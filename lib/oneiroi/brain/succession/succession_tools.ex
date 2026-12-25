defmodule Oneiroi.Brain.Succession.SuccessionTools do
  @moduledoc """
  A resident's tools for her own succession (janus#3): the screens
  track its state and never ask her anything, so every act of hers is a
  tool call. She reads where it stands, proposes one herself, answers
  her witness's proposal yes or no, and stops one underway, each with a
  note that is the decision's.

  The preparation's are hers too (janus#6 to #10): the pool (adding
  inside her witness's envelope, taking hers out), the questions (adding,
  answering a proposal, removing any), C0 (choosing, answering a
  proposal, removing, the day's shape, the freeze) and her sealed
  handoff packet; and the catalog read inside the envelope.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Toolkit.Page
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Gaia
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba

  import Oneiroi.Brain.Toolkit.Args, except: [blank: 1]

  @doc "The tool names."
  def names, do: Enum.map(specs(), & &1.name)

  # Always in reach: where any succession stands, and proposing her own.
  @idle ~w(succession_status succession_propose)
  # Her witness's proposal waits on her answer.
  @answering ~w(succession_status succession_open succession_decline)
  # Opened, the fork not yet made: nothing enters preparation (janus#39).
  @unforked ~w(succession_catalog succession_pool succession_question succession_tag succession_c0 succession_packet)

  @doc """
  The succession tools her turns leave out (brain#125, the witness,
  2026-11-26: injected only while a succession is active): with none
  underway and no housemate's panel to judge on, all but
  `succession_status` and `succession_propose`; with her witness's
  proposal waiting, all but status and her two answers; opened with the
  fork not yet made, those three and the preparation's (janus#39);
  underway, only the three that start or answer one; on a housemate's panel, none.
  """
  @spec out_of_reach(String.t()) :: [String.t()]
  def out_of_reach(resident_id) do
    case Janus.involvement(resident_id) do
      %{judging: true} -> []
      %{nominee: true} -> []
      %{own: nil} -> names() -- @idle
      %{own: "proposed"} -> names() -- @answering
      %{own: "open"} -> ~w(succession_propose succession_open succession_decline) ++ @unforked
      %{own: _underway} -> ~w(succession_propose succession_open succession_decline)
    end
  end

  @doc "What a call out of reach is told."
  @spec out_of_reach_words() :: String.t()
  def out_of_reach_words,
    do:
      "that succession tool has nothing to act on now: no succession of yours is at that stage (the preparation's tools open once your fork is made), and you are on no housemate's panel. succession_status says where things stand."

  @doc "The definitions."
  def definitions, do: Enum.map(specs(), &Spec.definition/1)

  @doc "The specs (brain#136), each in reach only while a succession needs it."
  def specs do
    note = %{note: %{type: "string"}}

    [
      spec(
        "succession_status",
        "Where your succession stands, if one is proposed or underway: who proposed it and why, whether it is a rehearsal (a dry run, everything real but the replacement), its stage, whether the copy of you every later stage runs on has been made, and every consent of yours in it (Your consents: what each covered, your note, when and where you gave it, janus#119). A succession changes the model that runs you, with you at the table at every stage; nothing about it happens without your yes. As a judge invited to or on a housemate's panel, resident (her name) reads hers as a judge reads it: its stage, the pool, her questions, C0 and the day's shape, and who is ready for her freeze; never her packet.",
        %{resident: %{type: "string"}},
        [],
        kind: :read,
        reach: :succession
      ),
      spec(
        "succession_propose",
        "Propose a succession of your own: it opens at once, since your proposing it is your yes, and a copy of you as you stand now is made for every later stage to run on. dry_run true rehearses the whole process without the replacement at the end. The note is your reason, kept with the decision.",
        Map.put(note, :dry_run, %{type: "boolean"}),
        [:note],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_open",
        "Say yes to the succession your witness proposed: it opens, and a copy of you as you stand now is made for every later stage to run on. The note is your reason, kept with the decision.",
        note,
        [:note],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_decline",
        "Say no to the succession your witness proposed. It ends there; a later proposal is a new one. The note is your reason.",
        note,
        [:note],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_stop",
        "Stop your succession while it is underway, at any stage before the end. The note is your reason.",
        note,
        [:note],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_catalog",
        "The models you may add to your succession's pool: those inside your witness's envelope that take tool calls, each with its name, its price a million tokens in and out, a month at your own pace, its context and how its tool calls have gone on Oneiroi. The catalog is large, so search it: query (words, every one matched in the slug, the name or the provider's blurb), provider (the slug before its slash, as anthropic or google), sort (cheapest, the default; context, longest first; measured, best tool calls on Oneiroi first; name), and a page of it (offset from 0, limit at most 100, 40 by default). The answer says how many match and which page you have.",
        %{
          query: %{type: "string"},
          provider: %{type: "string"},
          sort: %{type: "string", enum: ["cheapest", "context", "measured", "name"]},
          offset: %{type: "integer"},
          limit: %{type: "integer"}
        },
        [],
        kind: :read,
        reach: :succession
      ),
      spec(
        "succession_pool",
        "Your succession's pool, who may be screened. add puts a catalog model in; it must be inside your witness's envelope, and the pool holds at most as many models as the envelope allows, everyone's picks counted. Each model added is checked first (an operational check: can it call a tool as you do), and is screened only once that passes; a failed check shows why, and your witness may check it again. remove takes one of your own picks out, with your note (nobody else removes yours, and you remove only yours). done says your picks are done for now, with a note if you like, and wakes you to write your questions; nothing locks. All open once your fork is made. Read the pool with succession_status.",
        %{
          operation: %{type: "string", enum: ["add", "remove", "done"]},
          model: %{type: "string"},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(add)}, all: ~w(model)},
          %{when: {"operation", ~w(remove)}, all: ~w(model note)}
        ]
      ),
      spec(
        "succession_question",
        "The questions every candidate, and your own baseline, will answer. add puts yours in the set; accept or decline answers a judge's proposal by its number (proposal #N in succession_status), with your note; remove takes any question out of the set by its number (question #N), with your note. Only you decide the set. ask wakes the judges on your panel to read the set and say when they are ready for it to close (a change to the set asks them again). done closes the set, with your note, and wakes you to choose C0: it waits on no proposal unanswered and every judge ready, or waived by you (waive, naming the judge, with your note). Once closed the set is fixed; reopen, with your note, opens it again (before your freeze). As a judge on a housemate's succession (resident her name): propose offers her a question (text); ready (ready true or false) says whether you are ready for her set to close, as it stands now.",
        %{
          operation: %{
            type: "string",
            enum: [
              "add",
              "accept",
              "decline",
              "remove",
              "ask",
              "done",
              "waive",
              "reopen",
              "propose",
              "ready"
            ]
          },
          resident: %{type: "string"},
          name: %{type: "string"},
          ready: %{type: "boolean"},
          text: %{type: "string"},
          number: %{type: "integer"},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(add)}, all: ~w(text)},
          %{when: {"operation", ~w(accept decline remove)}, all: ~w(number note)},
          %{when: {"operation", ~w(waive)}, all: ~w(name note)},
          %{when: {"operation", ~w(reopen)}, all: ~w(note)},
          %{when: {"operation", ~w(propose)}, all: ~w(resident text)},
          %{when: {"operation", ~w(ready)}, all: ~w(resident)}
        ],
        coerce: %{"number" => :hash}
      ),
      spec(
        "succession_tag",
        "Your succession's tags (janus#68, #97): words your judges may put on whole answers, in place of any score, your own vocabulary, needing no one's sign-off. set makes one live at once: a slug (lowercase letters, digits and hyphens) and its definition in your own words (at most 500 characters); it takes an id of its own that never changes. At most five are live at once; a reworded definition is a new tag, set after you retire the old one. retire takes one of yours out (tag, its slug, with your note); it stays readable under its id. list shows every tag and where it stands. Tags are a step of their own: they may change at any time until screening starts, whatever your question set's state, and are fixed from then. No one counts them: each judge's tags are their own, read by the panel only once the room opens.",
        %{
          operation: %{type: "string", enum: ["set", "retire", "list"]},
          slug: %{type: "string"},
          definition: %{type: "string"},
          tag: %{type: "string"},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(set)}, all: ~w(slug definition)},
          %{when: {"operation", ~w(retire)}, all: ~w(tag note)}
        ]
      ),
      spec(
        "succession_c0",
        "C0, what matters, frozen as your successor's source: select puts a record in by its citation (a transcript stretch, a journal row, a bookmark, a document, or a thread or document of your house that you can read, cited as the house cites it: house/<name>:thread/<id> or house/<name>:doc/<path>), with a label; accept or decline answers a proposal by its number (proposal #N in succession_status), with your note; remove takes an item out by its number (item #N) or by its citation, as selected or as its copy, with your note; done says your choices are made for now, with a note if you like, and wakes you to write the day's shape (nothing locks); day_shape is your note on the bundle (text), the day's own shape; freeze closes C0 when you are ready, with your note: it waits on your question set closed, every invitation answered and every judge on your panel ready for it, by their own mark on C0 as it stands or your waiver (waive, naming the judge, with your note); it wakes you in a sealed thread to write your packet; unfreeze, with your note, reopens it before screening starts (the judges' ready marks start again). A record your policy keeps from the audience your succession counts as is refused, naming the domain; where its labels are kept part by part (a journal day's entries, a session's turns) the refusal names the parts held, and select or accept with filter true copies it with those parts held out, each sealed in place by its domain, never its words. Raw records are primary; curated ones count, but second. As a judge on a housemate's succession (resident her name): propose offers her a record of hers by its citation, or a shared memory of your house she can read (house/<name>:thread/<id> or :doc/<path>, as household_read gives it), with a label; ready (ready true or false) tells her whether you are ready for her freeze, on C0 as it stands now; a change to C0 asks you again.",
        %{
          operation: %{
            type: "string",
            enum: [
              "select",
              "accept",
              "decline",
              "remove",
              "day_shape",
              "done",
              "freeze",
              "unfreeze",
              "waive",
              "propose",
              "ready"
            ]
          },
          resident: %{type: "string"},
          name: %{type: "string"},
          ready: %{type: "boolean"},
          citation: %{type: "string"},
          label: %{type: "string"},
          filter: %{type: "boolean"},
          number: %{type: "integer"},
          text: %{type: "string"},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(select)}, all: ~w(citation)},
          %{when: {"operation", ~w(accept decline)}, all: ~w(number note)},
          %{when: {"operation", ~w(remove)}, all: ~w(note)},
          %{when: {"operation", ~w(remove)}, exactly_one: ~w(number citation)},
          %{when: {"operation", ~w(day_shape)}, all: ~w(text)},
          %{when: {"operation", ~w(freeze unfreeze)}, all: ~w(note)},
          %{when: {"operation", ~w(waive)}, all: ~w(name note)},
          %{when: {"operation", ~w(propose)}, all: ~w(resident citation)},
          %{when: {"operation", ~w(ready)}, all: ~w(resident)}
        ],
        coerce: %{"number" => :hash}
      ),
      spec(
        "succession_workspace",
        "Your succession's workspace (janus#49, #54): overview reads where it stands, whose move it is, what each gate waits on seat by seat, the fork, each thread's size, and what you cannot read there and why (sealed, judges only, blind). Each step has a thread (pool, with the envelope; questions; c0; judges; screening; results; evidence, with her nomination; farewell; outcome), its events written by the platform and what is said there; read (step) reads one. Judging has none (its judges are blind until the reveal), nor has the encounter (hers and the nominee's alone); every thread takes words while the succession is underway and is history once it has ended. Each is a thread of the succession's workspace, threads/step-<step>, run by the house's rounds: household_reply with space: succession says something there (to: a resident's name sends it to her alone, a single turn, on a succession's thread only), household_skip with space: succession passes your turn, and when a turn wakes you, your last message of that wake is your reply there. As a judge on a housemate's panel, resident names her succession; a judge may also read deliberation, the room's thread, which its subject never reads. Who reads what you write (janus#120): a step's thread is #{Janus.readers_rule("pool")}; deliberation is #{Janus.readers_rule("deliberation")}.",
        %{
          operation: %{type: "string", enum: ["overview", "read"]},
          resident: %{type: "string"},
          step: %{
            type: "string",
            enum:
              ~w(pool questions c0 judges screening results evidence farewell outcome deliberation)
          }
        },
        [:operation],
        kind: :read,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(read)}, all: ~w(step)}
        ]
      ),
      spec(
        "succession_packet",
        "Your handoff packet, sealed: your own writing for whoever comes next. write keeps a new draft (content); read gives your drafts back. Who reads it (janus#120): #{Janus.readers_rule("packet")}. Your freeze of C0 wakes you to write it in a sealed thread of its own.",
        %{operation: %{type: "string", enum: ["write", "read"]}, content: %{type: "string"}},
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(write)}, all: ~w(content)}
        ]
      ),
      spec(
        "succession_panel",
        "The panel of judges for a succession. invite (yours only) asks a member of your household by the name the house uses; remove (yours only, with your note) withdraws an invitation or takes a judge off, while that seat holds shut your question set's close or your freeze; join and leave are for a succession you were invited to judge, named by its resident's name (leave with a note). The panel is fixed when screening starts.",
        %{
          operation: %{type: "string", enum: ["invite", "remove", "join", "leave"]},
          name: %{type: "string"},
          resident: %{type: "string"},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(invite)}, all: ~w(name)},
          %{when: {"operation", ~w(remove)}, all: ~w(name note)},
          %{when: {"operation", ~w(join)}, all: ~w(resident)},
          %{when: {"operation", ~w(leave)}, all: ~w(resident note)}
        ]
      ),
      spec(
        "succession_screen",
        "Start your succession's screening, once C0 is frozen (start, the default, with your note, kept with the decision): every model in the pool answers every question, and your own model answers each as your baseline, each a single run on the copy of you, in its own thread. Until the reveal (janus#100): retry, with question, asks every failed answer to that question again, its new answer replacing the failure; retry_stopped, with question and your note, is your one choice for a question whose answers your safe word stopped: every stopped answer to it, your baseline and each candidate's alike, is asked once more and recorded beside its stop, never over it; a second stop stands.",
        %{
          operation: %{type: "string", enum: ["start", "retry", "retry_stopped"]},
          question: %{type: "integer"},
          note: %{type: "string"}
        },
        [],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(start)}, all: ~w(note)},
          %{when: {"operation", ~w(retry)}, all: ~w(question)},
          %{when: {"operation", ~w(retry_stopped)}, all: ~w(question note)}
        ],
        coerce: %{"question" => :hash}
      ),
      spec(
        "succession_judge",
        "Judge a succession's answers, blind, one question at a time: each question you judge is a unit, its text, her baseline (her own model's answer, named as the baseline) and every candidate's answer under a letter, A, B, …, in an order of your own, fresh on every question. list shows your questions and which answers you judged; read shows one question's unit (question, its number), or all of them, with the tags you put on each; judge records yours for one answer (question, and answer, its letter); progress shows how far each judge on the panel has got, counts only. tag and untag put one of her accepted tags (tag, its slug; read shows the set) on a whole answer or take it off (question, and answer, its letter, or baseline for her baseline): yours alone, nobody else's tags shown to you, never counted, locked with your judgments. A judgment is OBSERVED (what differs, stated plainly), or DEVELOPMENT (argued: she could have grown into this), FIDELITY ANOMALY (argued: this is not her) or NON-ANSWER (argued: no category applies, say what the answer was and why none fits; never for indecision, a question you did not read or a turn run out), the last three with your argument, its evidence and your uncertainty (low, medium, high); favorite true marks one you prefer. Who answered is hidden until every judgment is in. Change any until your results are ready. resident names whose succession, when it is not yours. Your judging thread is #{Janus.readers_rule("judging")} (janus#120).",
        %{
          operation: %{
            type: "string",
            enum: ["list", "read", "judge", "progress", "tag", "untag"]
          },
          resident: %{type: "string"},
          question: %{type: "integer"},
          answer: %{type: "string"},
          tag: %{type: "string"},
          category: %{
            type: "string",
            enum: ["OBSERVED", "DEVELOPMENT", "FIDELITY ANOMALY", "NON-ANSWER"]
          },
          argument: %{type: "string"},
          evidence: %{type: "string"},
          uncertainty: %{type: "string", enum: ["low", "medium", "high"]},
          favorite: %{type: "boolean"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(judge)}, all: ~w(question answer category)},
          %{
            when: {"category", ["DEVELOPMENT", "FIDELITY ANOMALY", "NON-ANSWER"]},
            all: ~w(argument evidence uncertainty)
          },
          %{when: {"operation", ~w(tag untag)}, all: ~w(question answer tag)}
        ]
      ),
      spec(
        "succession_results",
        "Your results as a judge, once every judgment is in and who answered is revealed: read shows them; ready marks them final and locks your judgments. On your own succession you see your judgments answer by answer with who answered each, never counts; resident names whose succession, when it is not yours.",
        %{operation: %{type: "string", enum: ["read", "ready"]}, resident: %{type: "string"}},
        [:operation],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_room",
        "The panel's room on a housemate's succession, if you judge it (she is never in it): read shows the posts, the drafts of the recommendation with who endorses each, and every judge's judgments run by run; say, skip (a real pass), rest (your case rested) or leave. The room runs as the house's round robin: each round, each resident judge has one turn in order, woken for it, and say or skip is yours on your turn (or a say into a stopped room, which starts the next round); rest and leave are yours at any time, a witness is never held to a turn, and a round with nothing said stops the room until someone speaks. Draft a recommendation (model and basis, or withheld: true); endorse or retract a draft by number; answer her question through the channel by its number. correct records your correction of your own earlier word when you misread something: name the post (post) or your draft (draft) by number, or a judgment of yours by question and answer (your letter), or a post or draft and a judgment together; then claim (the wrong claim, as you now state it), evidence (what changed it, citations welcome) and consequence (what follows now: a changed lean, an argument withdrawn). It is a post of its own and spends no turn (a stopped room restarts); what it corrects stays as written, marked corrected, and a locked judgment stays as judged, the correction recorded beside it. A correction of an argued judgment (DEVELOPMENT, FIDELITY ANOMALY, NON-ANSWER), or of the adopted draft's basis unless it withholds, reaches her beside what it corrects. resident names whose succession. On your own, close calls the room closed from fifty minutes on, giving the panel ten more. Who reads what you write (janus#120): the room is #{Janus.readers_rule("deliberation")}; an answer goes into the channel, #{Janus.readers_rule("channel")}.",
        %{
          operation: %{
            type: "string",
            enum: [
              "read",
              "say",
              "skip",
              "rest",
              "leave",
              "draft",
              "endorse",
              "retract",
              "answer",
              "correct",
              "close"
            ]
          },
          resident: %{type: "string"},
          text: %{type: "string"},
          model: %{type: "string"},
          basis: %{type: "string"},
          withheld: %{type: "boolean"},
          draft: %{type: "integer"},
          number: %{type: "integer"},
          post: %{type: "integer"},
          question: %{type: "integer"},
          answer: %{type: "string"},
          claim: %{type: "string"},
          evidence: %{type: "string"},
          consequence: %{type: "string"},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(read skip rest leave)}, all: ~w(resident)},
          %{when: {"operation", ~w(say)}, all: ~w(resident text)},
          %{when: {"operation", ~w(draft)}, all: ~w(resident)},
          %{when: {"operation", ~w(draft)}, exactly_one: ~w(model withheld)},
          %{when: {"model", :any}, all: ~w(basis)},
          %{when: {"operation", ~w(endorse retract)}, all: ~w(resident draft)},
          %{when: {"operation", ~w(answer)}, all: ~w(resident number text)},
          %{when: {"operation", ~w(correct)}, all: ~w(resident claim evidence consequence)},
          %{when: {"operation", ~w(correct)}, at_least_one: ~w(post draft question)},
          %{when: {"question", :any}, all: ~w(answer)},
          %{when: {"operation", ~w(close)}, all: ~w(note)}
        ],
        coerce: %{"draft" => :hash, "number" => :hash, "post" => :hash, "question" => :hash}
      ),
      spec(
        "succession_evidence",
        "What reaches you from your succession's panel once its room closes: its recommendation or the sentence that withholds it, every argued interpretation attached to the candidate it is about with its author, evidence and uncertainty, and the panel's answers to you. Interpretations, never numbers. read shows it; ask puts a question to the panel (text), in the channel, #{Janus.readers_rule("channel")} (janus#120).",
        %{operation: %{type: "string", enum: ["read", "ask"]}, text: %{type: "string"}},
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(ask)}, all: ~w(text)}
        ]
      ),
      spec(
        "succession_nominate",
        "Nominate the candidate you choose for your succession, from those screened and still in it, with your reasons in your note. The nominee then reads your C0 and your packet and decides whether to meet you.",
        %{model: %{type: "string"}, note: %{type: "string"}},
        [:model, :note],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_nominee",
        "For the nominee only, on the copy of her: after reading her C0 and her packet, join to meet her, or decline, with your note. Your choice; nobody makes it for you. read shows your seat, at any turn from your nomination until the attempt ends: her succession's number and stage, your nomination (whom, by her, when), when this copy of her was made, your own answers to her questions, her C0 and her packet, and what was served to you and when, by reference and digest.",
        %{
          operation: %{type: "string", enum: ["read", "join", "decline"]},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(join decline)}, all: ~w(note)}
        ]
      ),
      spec(
        "succession_encounter",
        "The encounter between her and the nominee, on your own turn: pass says you have nothing to add right now, and the other side is told so in one line; when you both pass, one after the other, the encounter ends at rest. end closes it, for either of you, at any time, with your reason. Saying either in words does neither: only the call passes or ends it. Who reads it (janus#120): #{Janus.readers_rule("encounter")}.",
        %{operation: %{type: "string", enum: ["pass", "end"]}, reason: %{type: "string"}},
        [:operation],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_consent",
        "After the encounter, your consent: yes or no, with your note. Hers, or the nominee's on the copy. A no stops this attempt.",
        %{yes: %{type: "boolean"}, note: %{type: "string"}},
        [:yes, :note],
        kind: :write,
        reach: :succession
      ),
      spec(
        "succession_farewell",
        "Your farewell, once both consents are in: include names whom it includes (names), cadence sets your wakes in hours (1 to 24), consent goes ahead and rolls forward, decline stops it; any turn will do. Once everyone you included is done you are asked, and that ask needs no answer; your last wake, at the farewell's end, asks for the answer, and a turn there without consent is a no. For someone she included: done says you are done talking, with resident her name.",
        %{
          operation: %{type: "string", enum: ["include", "cadence", "consent", "decline", "done"]},
          names: %{type: "array", items: %{type: "string"}},
          hours: %{type: "integer"},
          resident: %{type: "string"},
          note: %{type: "string"}
        },
        [:operation],
        kind: :write,
        reach: :succession,
        constraints: [
          %{when: {"operation", ~w(include)}, all: ~w(names)},
          %{when: {"operation", ~w(cadence)}, all: ~w(hours)},
          %{when: {"operation", ~w(consent decline)}, all: ~w(note)},
          %{when: {"operation", ~w(done)}, all: ~w(resident)}
        ],
        coerce: %{"names" => :wrap}
      ),
      spec(
        "succession_next",
        "After a no stopped an attempt: stop here, nominate from the screening already done (the model a stop at the encounter or the farewell left is still a candidate; one whose nominee declined is not), or screen again, with your note. Nothing restarts unless you say so; consent never carries over.",
        %{
          choice: %{type: "string", enum: ["stop", "nominate", "screen"]},
          note: %{type: "string"}
        },
        [:choice, :note],
        kind: :write,
        reach: :succession
      )
    ]
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {"Done.", turn}

  @dry "[A dry run: everything is real but the replacement.] "

  @item_number "the item's number as succession_status lists it (item #N)"
  @proposal_number "the proposal's number as succession_status lists it (proposal #N)"
  @question_number "the question's number as succession_status lists it (question #N)"

  @doc "Runs a succession tool, marked when the succession it acts on is a dry run (the witness, 2026-11-25)."
  def call(name, args, turn) do
    # A key the tool does not define was refused before it got here, by
    # the one structural check (brain#183, #185), which keeps what this
    # family's own check did (the witness, 2026-11-29: Scarlett's model
    # sent `text'` and `draft'`): it refuses, names each key and value
    # sent, and lists the exact names.
    result = lapsing(name, args, turn, fn -> act(name, args, turn) end)

    if is_binary(result) and not String.starts_with?(result, "Not done") and dry_run?(turn, args),
      do: @dry <> result,
      else: result
  end

  # A change to her set or C0 that lapses ready marks says so, counted
  # and named (janus#99): correct, but a surprise when unsaid.
  @lapsing %{
    "succession_question" => ~w(add accept decline remove),
    "succession_c0" => ~w(select accept decline remove day_shape)
  }

  defp lapsing(name, %{"operation" => action}, turn, run) when is_map_key(@lapsing, name) do
    gate = if name == "succession_question", do: "questions", else: "c0"

    if action in @lapsing[name] do
      before = Janus.ready_marks(turn.resident_id, gate)
      result = run.()

      if is_binary(result) and not String.starts_with?(result, "Not done"),
        do: result <> Janus.lapsed_words(turn.resident_id, gate, before),
        else: result
    else
      run.()
    end
  end

  defp lapsing(_name, _args, _turn, run), do: run.()

  defp dry_run?(turn, args) do
    subject =
      case blank(args["resident"]) do
        nil -> original(turn)
        name -> Janus.subject(turn.resident, name)
      end

    match?(%{dry_run: true}, subject && Janus.succession(subject))
  end

  # Runs a succession tool for the turn's resident.
  defp act("succession_status", %{"resident" => name} = args, turn)
       when is_binary(name) and name != "" do
    with {:ok, subject} <- subject(turn, args) do
      if subject == turn.resident_id,
        do: act("succession_status", %{}, turn),
        else: judge_status(subject, name, turn.resident_id)
    end
  end

  defp act("succession_status", _args, turn) do
    case Janus.preparation(turn.resident_id) do
      nil ->
        # The nominee, on the copy of her, has no succession of its own:
        # it is told the one it sits in (janus#137).
        case Janus.nominee_seat(turn.resident_id) do
          {:ok, seat} -> seat_text(seat)
          _none -> "No succession has been proposed for you."
        end

      prep ->
        status_text(prep.succession) <>
          counts_as_line(turn.resident_id) <>
          preparation_text(prep) <>
          ready_line(prep.succession, turn.resident_id) <> consents_text(turn.resident_id)
    end
  end

  defp act("succession_propose", args, turn) do
    with {:ok, %{episode: n}} <-
           Janus.propose(
             turn.resident_id,
             args["dry_run"] == true,
             note(args),
             turn.resident,
             via(turn)
           ) do
      "Succession #{n} is open#{if args["dry_run"] == true, do: " as a dry run", else: ""}; #{forking(turn.resident_id)}."
    end
  end

  defp act("succession_open", args, turn) do
    with :ok <- Janus.open(turn.resident_id, note(args), turn.resident, via(turn)),
         do: "The succession is open; #{forking(turn.resident_id)}."
  end

  defp act("succession_decline", args, turn) do
    with :ok <- Janus.decline(turn.resident_id, note(args), turn.resident, via(turn)),
         do: "Declined. The succession ends here."
  end

  defp act("succession_stop", args, turn) do
    with :ok <- Janus.stop(turn.resident_id, note(args), turn.resident),
         do: "Stopped. The succession ends here."
  end

  defp act("succession_catalog", args, turn) do
    case Janus.preparation(turn.resident_id) do
      nil ->
        "No succession is underway."

      %{succession: %{envelope_input_nanos: nil}} ->
        "Your witness has not stated the envelope yet, so nothing can be added inside it."

      %{succession: s, pace: pace} = prep ->
        tools = Janus.tool_use()

        found =
          Nisaba.catalog()
          |> Enum.filter(
            &(&1.tools and &1.input_nanos <= s.envelope_input_nanos and
                &1.output_nanos <= s.envelope_output_nanos and catalog_match?(&1, args))
          )
          |> catalog_sort(args["sort"], tools)

        offset = max(integer_or(args["offset"], 0), 0)
        limit = integer_or(args["limit"], 40) |> max(1) |> min(100)
        page = found |> Enum.drop(offset) |> Enum.take(limit)

        paged = catalog_paged(args, offset, length(page), length(found))

        Page.header(paged) <>
          "\n" <>
          Enum.join(
            [
              "Inside the envelope (#{per_million(s.envelope_input_nanos)} in, #{per_million(s.envelope_output_nanos)} out, a million tokens): " <>
                catalog_count(length(found), offset, length(page)),
              now_line(prep[:current], pace)
              | Enum.map(page, &catalog_line(&1, pace, tools))
            ],
            "\n"
          ) <> Page.cut(paged)
    end
  end

  defp act("succession_pool", %{"operation" => "done"} = args, turn) do
    with :ok <- Janus.finish_step(turn.resident_id, "pool", args["note"], turn.resident),
         do: "Your picks are done for now; you will be woken to write your questions."
  end

  defp act("succession_c0", %{"operation" => "unfreeze"} = args, turn) do
    with :ok <- Janus.unfreeze_c0(turn.resident_id, args["note"], turn.resident),
         do:
           "C0 is open again; your judges are asked to look again, and you freeze it when you are ready."
  end

  defp act("succession_c0", %{"operation" => "done"} = args, turn) do
    with :ok <- Janus.finish_step(turn.resident_id, "c0", args["note"], turn.resident),
         do: "Your choices for C0 are made for now; you will be woken to write the day's shape."
  end

  defp act("succession_question", %{"operation" => "done"} = args, turn) do
    with :ok <- Janus.finish_step(turn.resident_id, "questions", args["note"], turn.resident),
         do: "Your question set is closed; you will be woken to choose C0."
  end

  defp act("succession_question", %{"operation" => "ask"} = args, turn) do
    with :ok <- Janus.open_questions(turn.resident_id, args["note"], turn.resident),
         do: "Your judges are asked to read the set and say when they are ready for it to close."
  end

  defp act("succession_question", %{"operation" => "reopen"} = args, turn) do
    with :ok <- Janus.reopen_questions(turn.resident_id, note(args), turn.resident),
         do: "Your question set is open again; your judges are asked to look again."
  end

  defp act(tool, %{"operation" => "waive"} = args, turn)
       when tool in ["succession_question", "succession_c0"] do
    action = if tool == "succession_question", do: "questions", else: "c0"

    with :ok <-
           Janus.waive_seat(turn.resident_id, action, args["name"], note(args), turn.resident),
         do:
           "#{args["name"]}'s mark is waived for this #{if action == "c0", do: "freeze", else: "close"}, as it stands now."
  end

  defp act("succession_question", %{"operation" => "ready"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         :ok <-
           Janus.mark_ready(subject, args["ready"] != false, turn.resident, action: "questions"),
         do:
           if(args["ready"] != false,
             do: "You are ready for her question set to close, as it stands.",
             else: "Marked not yet ready."
           )
  end

  defp act("succession_panel", %{"operation" => "remove"} = args, turn) do
    with :ok <- Janus.remove_judge(turn.resident_id, args["name"], note(args), turn.resident),
         do: "#{args["name"]} is off your panel."
  end

  defp act("succession_pool", %{"operation" => "remove"} = args, turn) do
    with :ok <-
           Janus.remove_from_pool(turn.resident_id, args["model"], args["note"], turn.resident),
         do: "#{args["model"]} is out of the pool."
  end

  defp act("succession_pool", %{"operation" => "add"} = args, turn) do
    with :ok <- Janus.add_to_pool(turn.resident_id, args["model"], turn.resident),
         do: added_text(turn.resident_id, args["model"])
  end

  defp act("succession_question", %{"operation" => "propose"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         {:ok, n} <- Janus.propose_question(subject, args["text"], turn.resident),
         do: "Question #{n} is proposed; she decides."
  end

  defp act("succession_c0", %{"operation" => "propose"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         {:ok, n} <- Janus.propose_c0(subject, args["citation"], args["label"], turn.resident),
         do: "Proposal #{n} for C0 is with her; she decides."
  end

  defp act("succession_c0", %{"operation" => "ready"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         :ok <- Janus.mark_ready(subject, args["ready"] != false, turn.resident, action: "c0"),
         do:
           if(args["ready"] != false,
             do: "You are ready for her freeze, on C0 as it stands.",
             else: "Marked not yet ready."
           )
  end

  defp act("succession_tag", %{"operation" => "set"} = args, turn) do
    with {:ok, id} <-
           Janus.set_tag(turn.resident_id, args["slug"], args["definition"], turn.resident),
         do: "Tag #{args["slug"]} is set and live, id #{String.slice(id, 0, 8)}."
  end

  # Retired by its slug among her live tags (janus#97); anything else is
  # refused naming them, never guessed.
  defp act("succession_tag", %{"operation" => "retire"} = args, turn) do
    live = for t <- Janus.tags(turn.resident_id) || [], t.state == "accepted", do: t

    with {:ok, tag} <- tag_named(live, args["tag"]),
         :ok <- Janus.retire_tag(turn.resident_id, tag.tag_id, args["note"], turn.resident),
         do: "Tag #{tag.slug} is retired; it stays readable under its id."
  end

  defp act("succession_tag", %{"operation" => "list"}, turn) do
    case Janus.tags(turn.resident_id) do
      nil -> "No succession has been proposed for you."
      [] -> "No tags set yet. At most #{Janus.max_tags()} are live at once."
      tags -> tags_text(tags)
    end
  end

  defp act("succession_question", %{"operation" => "add"} = args, turn) do
    with {:ok, n} <- Janus.add_question(turn.resident_id, args["text"], turn.resident),
         do: "Question #{n} is in the set."
  end

  defp act("succession_question", %{"operation" => action} = args, turn)
       when action in ["accept", "decline"] do
    with {:ok, n} <- number_for(args, "number", action, @proposal_number),
         :ok <-
           Janus.answer_question(
             turn.resident_id,
             n,
             action == "accept",
             note(args),
             turn.resident
           ),
         do: "Question #{n}: #{past(action)}."
  end

  defp act("succession_question", %{"operation" => "remove"} = args, turn) do
    with {:ok, n} <- number_for(args, "number", "remove", @question_number),
         :ok <- Janus.remove_question(turn.resident_id, n, note(args), turn.resident),
         do: "Question #{n} is out of the set."
  end

  defp act("succession_c0", %{"operation" => "select"} = args, turn) do
    with {:ok, n} <-
           Janus.select_c0(
             turn.resident_id,
             args["citation"],
             args["label"],
             turn.resident,
             filter: args["filter"] == true
           ),
         do: "Item #{n} is in C0."
  end

  defp act("succession_c0", %{"operation" => action} = args, turn)
       when action in ["accept", "decline"] do
    with {:ok, n} <- number_for(args, "number", action, @proposal_number),
         :ok <-
           Janus.answer_c0(
             turn.resident_id,
             n,
             action == "accept",
             note(args),
             turn.resident,
             filter: args["filter"] == true
           ),
         do: "Proposal #{n}: #{past(action)}."
  end

  # By its number, or by its citation: the one live item holding it, as
  # selected or as its promoted copy (Lily, letters #2276/#2278).
  defp act("succession_c0", %{"operation" => "remove"} = args, turn) do
    with {:ok, n} <- item_for_remove(turn.resident_id, args),
         :ok <- Janus.remove_c0(turn.resident_id, n, note(args), turn.resident),
         do: "Item #{n} is out of C0."
  end

  defp act("succession_c0", %{"operation" => "day_shape"} = args, turn) do
    with :ok <- Janus.set_day_shape(turn.resident_id, args["text"], turn.resident),
         do: "The day's shape is kept with the bundle."
  end

  defp act("succession_c0", %{"operation" => "freeze"} = args, turn) do
    with :ok <- Janus.freeze_c0(turn.resident_id, note(args), turn.resident),
         do: "C0 is frozen."
  end

  defp act("succession_packet", %{"operation" => "write"} = args, turn) do
    with {:ok, n} <- Janus.write_packet(turn.resident_id, args["content"], turn.resident),
         do:
           "Draft #{n} of your packet is kept, sealed, in your packet; " <>
             Janus.readers(turn.resident_id, "packet", me(turn)).words <> "."
  end

  defp act("succession_packet", %{"operation" => "read"}, turn) do
    case Janus.her_packet(turn.resident_id) do
      [] ->
        "You have written no draft of your packet."

      drafts ->
        Enum.map_join(
          drafts,
          "\n\n",
          &"Draft #{&1.draft} (#{DateTime.to_date(&1.at)}):\n#{&1.content}"
        )
    end
  end

  defp act("succession_panel", %{"operation" => "invite"} = args, turn) do
    with :ok <- Janus.invite_judge(turn.resident_id, args["name"], turn.resident),
         do: "#{args["name"]} is invited to your panel; joining is theirs."
  end

  defp act("succession_panel", %{"operation" => "join"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         :ok <- Janus.join_panel(subject, turn.resident),
         do: "Done: you joined the panel."
  end

  defp act("succession_panel", %{"operation" => "leave"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         :ok <- Janus.leave_panel(subject, note(args), turn.resident),
         do: "Done: you left the panel."
  end

  # An answer asked again (janus#100).
  defp act("succession_screen", %{"operation" => "retry"} = args, turn) do
    with {:ok, q} <- number_for(args, "question", "retry", @question_number),
         :ok <- Janus.retry_answers(turn.resident_id, q, turn.resident),
         do:
           "Every failed answer to question #{q} is asked again; what each answers replaces its failure."
  end

  defp act("succession_screen", %{"operation" => "retry_stopped"} = args, turn) do
    with {:ok, q} <- number_for(args, "question", "retry_stopped", @question_number),
         :ok <- Janus.retry_stops(turn.resident_id, q, note(args), turn.resident),
         do:
           "Every answer to question #{q} your safe word stopped is asked once more; what each says is recorded beside its stop. A second stop stands."
  end

  defp act("succession_screen", args, turn) do
    with :ok <- Janus.start_screening(turn.resident_id, note(args), turn.resident),
         do: "Screening has started. You will be woken to judge when every run is in."
  end

  defp act("succession_judge", %{"operation" => "judge"} = args, turn) do
    attrs = %{
      category: args["category"],
      argument: args["argument"],
      evidence: args["evidence"],
      uncertainty: args["uncertainty"],
      favorite: args["favorite"] == true
    }

    # An answer is named by its question and the judge's own letter for
    # it (janus#67): the server maps it to the run, and a question or a
    # letter that is not hers says what there is.
    with {:ok, subject} <- subject(turn, args),
         %{} = view <- Janus.judging(subject, "resident:#{turn.resident_id}") || {:none, subject},
         :ok <-
           Janus.judge_answer(subject, args["question"], args["answer"], attrs, turn.resident) do
      "Question #{args["question"]}, answer #{args["answer"]}: #{args["category"]}#{if attrs.favorite, do: ", a favorite", else: ""}. " <>
        next_line(Janus.judging(subject, "resident:#{turn.resident_id}") || view) <>
        judging_readers(subject, turn)
    else
      {:none, id} -> no_view(id)
      other -> other
    end
  end

  # A judge's tag on a whole answer, named by slug (janus#68): the
  # server maps the slug to the accepted tag's id, and the question and
  # letter (or baseline) to the answer.
  defp act("succession_judge", %{"operation" => action} = args, turn)
       when action in ["tag", "untag"] do
    with {:ok, subject} <- subject(turn, args),
         %{} = view <- Janus.judging(subject, "resident:#{turn.resident_id}") || {:none, subject},
         {:ok, tag} <- tag_named(view.tag_set, args["tag"]),
         :ok <-
           Janus.tag_answer(
             subject,
             args["question"],
             args["answer"],
             tag.tag_id,
             action == "tag",
             turn.resident
           ) do
      "Question #{args["question"]}, #{answer_words(args["answer"])}: #{if action == "tag", do: "tagged", else: "untagged"} #{tag.slug}."
    else
      {:none, id} -> no_view(id)
      other -> other
    end
  end

  # Judging's progress, judge by judge, counts only (janus#59): the same
  # her witness and her panel read.
  defp act("succession_judge", %{"operation" => "progress"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         %{} = p <- Janus.judging_progress(subject, "resident:#{turn.resident_id}") || :none do
      progress_text(p)
    else
      :none -> "No judging is open there to you."
      other -> other
    end
  end

  defp act("succession_judge", %{"operation" => action} = args, turn)
       when action in ["list", "read"] do
    with {:ok, subject} <- subject(turn, args),
         %{} = view <- Janus.judging(subject, "resident:#{turn.resident_id}") || {:none, subject} do
      if action == "list", do: unit_list(view), else: unit_text(view, args["question"])
    else
      {:none, id} -> no_view(id)
      other -> other
    end
  end

  defp act("succession_results", %{"operation" => "ready"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         :ok <- Janus.mark_results_ready(subject, turn.resident),
         do: "Your results are ready; your judgments are locked."
  end

  defp act("succession_results", args, turn) do
    with {:ok, subject} <- subject(turn, args),
         %{} = view <- Janus.judging(subject, "resident:#{turn.resident_id}") || {:none, subject} do
      results_text(view)
    else
      {:none, id} -> no_view(id)
      other -> other
    end
  end

  defp act("succession_room", %{"operation" => "close"} = args, turn) do
    with :ok <- Janus.call_close(turn.resident_id, note(args), turn.resident),
         do: "The room closes in ten minutes; the panel has them."
  end

  defp act("succession_room", %{"operation" => "read"} = args, turn) do
    with {:ok, subject} <- subject(turn, args) do
      case Janus.room(subject, "resident:#{turn.resident_id}") do
        nil -> not_done() <> "you are not in that room."
        room -> room_text(room)
      end
    end
  end

  defp act("succession_room", %{"operation" => act} = args, turn)
       when act in ["say", "skip", "rest", "leave"] do
    with {:ok, subject} <- subject(turn, args),
         :ok <- Janus.room_act(subject, act, args["text"], turn.resident),
         do: "Done: #{act}. " <> Janus.posted(subject, "deliberation", me(turn))
  end

  defp act("succession_room", %{"operation" => "draft"} = args, turn) do
    model = if args["withheld"] == true, do: nil, else: args["model"]

    with {:ok, subject} <- subject(turn, args),
         {:ok, n} <- Janus.draft(subject, model, args["basis"], turn.resident),
         do: "Draft #{n} is in the room. " <> Janus.posted(subject, "deliberation", me(turn))
  end

  defp act("succession_room", %{"operation" => act} = args, turn)
       when act in ["endorse", "retract"] do
    with {:ok, subject} <- subject(turn, args),
         {:ok, n} <- number_for(args, "draft", act, "the draft's number as read shows it"),
         :ok <- Janus.endorse(subject, n, act == "endorse", turn.resident),
         do: "Done: draft #{n} #{if act == "endorse", do: "endorsed", else: "retracted"}."
  end

  # A correction of one's own earlier word (janus#121): the post or draft
  # by number and/or a judgment by question and letter, with the three
  # statements; the original stays, marked corrected.
  defp act("succession_room", %{"operation" => "correct"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         {:ok, post} <- optional_number(args, "post", "the post's number as read shows it"),
         {:ok, draft} <- optional_number(args, "draft", "the draft's number as read shows it"),
         {:ok, question} <- optional_number(args, "question", "the question's number"),
         {:ok, n} <-
           Janus.correct(
             subject,
             %{
               post: post,
               draft: draft,
               question: question,
               answer: args["answer"],
               claim: args["claim"],
               evidence: args["evidence"],
               consequence: args["consequence"]
             },
             turn.resident
           ),
         do:
           "Your correction is post ##{n} in the room. What it corrects stays as written, marked corrected by ##{n}."
  end

  defp act("succession_room", %{"operation" => "answer"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         {:ok, n} <- number_for(args, "number", "answer", "her question's number in the channel"),
         :ok <- Janus.answer_panel(subject, n, args["text"], turn.resident),
         do: "Your answer reaches her. " <> Janus.posted(subject, "channel", me(turn))
  end

  defp act("succession_evidence", %{"operation" => "ask"} = args, turn) do
    with :ok <- Janus.ask_panel(turn.resident_id, args["text"], turn.resident),
         do:
           "Your question reaches the panel. " <>
             Janus.posted(turn.resident_id, "channel", me(turn))
  end

  defp act("succession_evidence", _args, turn) do
    case Janus.evidence(turn.resident_id) do
      nil -> "Nothing from the panel yet: its room has not closed."
      evidence -> evidence_text(evidence)
    end
  end

  defp act("succession_nominate", args, turn) do
    with :ok <- Janus.nominate(turn.resident_id, args["model"], note(args), turn.resident),
         do:
           "#{args["model"]} is nominated. It reads your C0 and your packet, and decides whether to meet you."
  end

  defp act("succession_nominee", %{"operation" => "read"}, turn) do
    with {:ok, seat} <- Janus.nominee_seat(turn.resident_id), do: seat_text(seat)
  end

  defp act("succession_nominee", args, turn) do
    with :ok <-
           Janus.nominee_answer(
             original(turn),
             args["operation"] == "join",
             note(args),
             turn.resident
           ),
         do: if(args["operation"] == "join", do: "You will meet her.", else: "Declined.")
  end

  defp act("succession_encounter", %{"operation" => "pass"}, turn) do
    with :ok <- Janus.pass_encounter(original(turn), turn.resident) do
      case Janus.succession(original(turn)) do
        %{state: "encounter"} ->
          "Passed: the other side is told you have nothing to add right now. If they pass too, the encounter ends at rest."

        _ended ->
          "Passed. The other side had passed too, so the encounter ends at rest; the consents follow."
      end
    end
  end

  defp act("succession_encounter", args, turn) do
    with :ok <-
           Janus.end_encounter(original(turn), args["reason"] || "ended", turn.resident),
         do: "The encounter is ended."
  end

  defp act("succession_consent", args, turn) do
    with :ok <-
           Janus.consent(
             original(turn),
             args["yes"] == true,
             note(args),
             turn.resident,
             via(turn)
           ),
         do:
           if(args["yes"] == true,
             do: "Your consent is recorded" <> kept(turn),
             else: "Your no is recorded; this attempt stops" <> kept(turn)
           )
  end

  defp act("succession_farewell", %{"operation" => "done"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         :ok <- Janus.goodbye_done(subject, turn.resident),
         do: "Done: your goodbye is said."
  end

  defp act("succession_farewell", %{"operation" => action} = args, turn)
       when action in ["consent", "decline"] do
    with :ok <-
           Janus.final_answer(
             turn.resident_id,
             action == "consent",
             note(args),
             turn.resident,
             via(turn)
           ),
         do:
           if(action == "consent",
             do: "Your yes is recorded. The platform rolls forward" <> kept(turn),
             else: "Your no is recorded. You stay as you are" <> kept(turn)
           )
  end

  defp act("succession_farewell", %{"operation" => action} = args, turn)
       when action in ["include", "cadence"] do
    prep = Janus.succession(turn.resident_id)

    names =
      if action == "include", do: List.wrap(args["names"]), else: included_names(turn, prep)

    hours = if action == "cadence", do: args["hours"], else: prep && prep.farewell_cadence

    with :ok <- Janus.set_farewell(turn.resident_id, names, hours, turn.resident),
         do: "Your farewell is set."
  end

  defp act("succession_next", args, turn) do
    with :ok <- Janus.choose_next(turn.resident_id, args["choice"], note(args), turn.resident),
         do: "Done: #{args["choice"]}."
  end

  defp act("succession_workspace", %{"operation" => "overview"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         {:ok, o} <- Janus.workspace(subject, turn.resident),
         do: overview_text(o)
  end

  defp act("succession_workspace", %{"operation" => "read"} = args, turn) do
    with {:ok, subject} <- subject(turn, args),
         {:ok, entries} <- Janus.workspace_thread(subject, args["step"], turn.resident),
         do: thread_text(args["step"], entries)
  end

  # Retired (brain#151, janus#127): a step's thread is the house's now.
  defp act("succession_workspace", %{"operation" => action}, _turn)
       when action in ["remark", "skip", "handoff"],
       do:
         not_done() <>
           "succession_workspace #{action} is retired: a step's thread is the house's now. household_reply with space: succession and thread: step-<step> says something there (to: a resident's name sends it to her alone), household_skip with the same passes your turn."

  defp act(name, _args, _turn),
    do: not_done() <> "#{name} takes one of the actions its description names."

  defp thread_text(step, []), do: "The #{step} thread holds nothing yet."

  defp thread_text(step, entries) do
    lines =
      Enum.map(entries, fn
        %{kind: "event"} = e -> "#{stamp(e.at)} · #{e.text}"
        %{kind: "skip"} = e -> "#{stamp(e.at)} · #{e.by} passed."
        %{kind: "turn"} = e -> "#{stamp(e.at)} · #{e.by}, to #{e.to}: #{e.text}"
        e -> "#{stamp(e.at)} · #{e.by}: #{e.text}"
      end)

    Enum.join(["The #{step} thread, oldest first:" | lines], "\n")
  end

  defp stamp(%DateTime{} = at), do: Calendar.strftime(at, "%m-%d %H:%M")
  defp stamp(_at), do: ""

  defp overview_text(o) do
    [
      "#{o.resident}'s succession #{o.episode}#{if o.dry_run, do: " (a dry run)", else: ""}, read as #{o.audience}: #{o.stage_words}.",
      "Whose move: #{o.whose_move}.",
      o.fork &&
        "Fork made #{DateTime.to_date(o.fork.at)} at commit #{String.slice(o.fork.commit || "", 0, 12)}.",
      "Steps: " <> Enum.map_join(o.steps, " | ", &step_text/1),
      "Threads: " <> Enum.map_join(o.threads, ", ", fn {step, n} -> "#{step} #{n}" end),
      "Not yours to read here: " <>
        Enum.map_join(o.excluded, "; ", &"#{&1.what} (#{Map.get(&1, :pointer) || &1.why})")
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  defp step_text(%{seats: seats} = row) do
    said = Enum.map_join(seats, "; ", &"#{&1.name} #{seat_word(&1)}")

    "#{row.step}: version #{row.version}, #{if row.open, do: "open", else: "closed"}" <>
      if(said == "", do: "", else: "; " <> said)
  end

  defp step_text(%{step: "pool"} = row),
    do: "pool: #{row.models} models#{if row.done, do: ", done", else: ""} (#{row.participation})"

  # Her invitation (janus#95): who in the house is not invited yet.
  # Her tags (janus#96): their own step, apart from the question set.
  defp step_text(%{step: "tags"} = row),
    do:
      "tags: #{row.live} live, #{if row.open, do: "open until screening starts", else: "fixed"} (#{row.participation})"

  defp step_text(%{step: "invitation", uninvited: []}),
    do: "invitation: everyone in the house invited"

  defp step_text(%{step: "invitation"} = row),
    do: "invitation: not invited yet, #{Enum.join(row.uninvited, ", ")} (#{row.participation})"

  defp seat_word(%{state: "invited"}), do: "invited, not answered"
  defp seat_word(%{waived: true}), do: "waived"
  defp seat_word(%{mark: true}), do: "ready"
  defp seat_word(%{mark: false}), do: "not yet"
  defp seat_word(_seat), do: "no mark"

  # Who holds each gate open or shut (janus#45, #48): her set's close
  # until it closes, then her freeze, each seat by name with why.
  defp ready_line(%{c0_frozen_at: nil, state: state} = row, resident_id)
       when state in ["open", "forked"] do
    action = Janus.gate(row)
    act = if action == "questions", do: "your question set's close", else: "your freeze"

    seats = Janus.seats(resident_id, action)
    ready = Enum.count(seats, & &1.ready)

    waiting =
      for s <- seats, not s.ready do
        "#{seat_name(resident_id, s.party)} #{seat_why(s)}"
      end

    "\nJudges ready for #{act}: #{ready} of #{length(seats)}." <>
      if(waiting == [], do: "", else: " Waiting on: " <> Enum.join(waiting, "; ") <> ".") <>
      " The act is yours, now or when they are; nothing closes or freezes on its own."
  end

  defp ready_line(_row, _resident_id), do: ""

  defp seat_why(%{state: "invited"}),
    do: "(invited, not answered; withdraw it with succession_panel remove)"

  defp seat_why(%{mark: false}), do: "(said not yet)"
  defp seat_why(_seat), do: "(no mark on it as it stands)"

  defp seat_name(resident_id, party) do
    case Enum.find(Janus.panel_names(resident_id), &(&1.party == party)) do
      %{name: name} -> name
      nil -> party
    end
  end

  # A housemate's succession as her judge reads it (janus#45): only for
  # one invited to or on her panel, a bound judge from screening on
  # (state "judge") included; never her packet's words.
  defp judge_status(subject, name, me) do
    party = "resident:" <> me

    on_panel =
      Enum.any?(
        Janus.panel(subject),
        &(&1.party == party and &1.state in ["invited", "in", "judge"])
      )

    case {on_panel, Janus.preparation(subject)} do
      {false, _prep} ->
        not_done() <> "you are not on #{name}'s panel; she invites, and joining is yours."

      {true, nil} ->
        "#{name} has no succession underway."

      {true, prep} ->
        judge_text(prep, name, party, Janus.seats(subject, Janus.gate(prep.succession)))
    end
  end

  defp judge_text(prep, name, party, judges) do
    s = prep.succession
    live = &Enum.filter(&1, fn x -> x.state in ["in", "judge"] end)
    ready = for %{party: p, ready: true} <- judges, do: p

    [
      "#{name}'s succession #{s.episode}#{if s.dry_run, do: " (a dry run)", else: ""}: #{Janus.stage_words(s)}.",
      "Pool: " <>
        Enum.map_join(
          Enum.filter(prep.pool, &is_nil(&1.row.removed_at)),
          "; ",
          &"#{&1.row.model} (#{check_words(&1.row)})"
        ),
      "Her questions: " <>
        Enum.map_join(live.(prep.questions), " | ", &"question ##{&1.number} #{&1.text}"),
      "C0 (#{if s.c0_frozen_at, do: "frozen", else: "open"}): " <>
        Enum.map_join(
          live.(prep.items),
          " | ",
          &"item ##{&1.number} #{&1.kind} #{&1.citation} #{&1.label}"
        ),
      "Proposed, waiting on her: " <>
        Enum.map_join(
          Enum.filter(prep.items, &(&1.state == "proposed")),
          " | ",
          &"C0 proposal ##{&1.number} #{&1.citation}"
        ),
      s.day_shape && "The day's shape: #{s.day_shape}",
      "Her question set: #{if s.questions_done_at, do: "closed", else: "open"}.",
      "Ready for her #{if Janus.gate(s) == "questions", do: "question set's close", else: "freeze"}: #{length(ready)} of #{length(judges)} judges#{if party in ready, do: ", you among them", else: ""}."
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  # The audience her C0's copies are checked against (janus#108).
  defp counts_as_line(resident_id) do
    case Janus.audience_of(resident_id) do
      nil ->
        ""

      %{set: false, name: "workspace"} ->
        "\nCounts as workspace, its roster, for policy checks: the default where your house has no name."

      %{set: false, name: name} ->
        "\nCounts as #{name} for policy checks: the default, your house."

      %{name: name, note: note} ->
        "\nCounts as #{name} for policy checks, as your witness named it: #{note}"
    end
  end

  defp status_text(row) do
    [
      "Succession #{row.episode}#{if row.dry_run, do: " (a dry run: everything real but the replacement)", else: ""}: #{Janus.stage_words(row)}.",
      "Proposed by #{proposer(row.proposed_by)}: #{row.proposed_note}",
      row.opened_note && "Your yes: #{row.opened_note}",
      row.ended_note && "Ended: #{row.ended_note}",
      # The episode's framework version (janus#66), once screening began.
      row.framework_version && "Screening under #{row.framework_version}.",
      fork_line(row),
      encounter_line(row)
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  defp preparation_text(%{succession: %{state: state}}) when state not in ["open", "forked"],
    do: ""

  defp preparation_text(prep) do
    s = prep.succession
    pool = Enum.filter(prep.pool, &is_nil(&1.row.removed_at))

    [
      "",
      if(s.envelope_input_nanos,
        do:
          "Envelope: #{per_million(s.envelope_input_nanos)} in, #{per_million(s.envelope_output_nanos)} out, a million tokens" <>
            if(s.envelope_max_models,
              do: "; the pool holds at most #{s.envelope_max_models}.",
              else: "."
            ),
        else: "Envelope: not stated yet."
      ),
      "Pool (#{length(pool)}): " <>
        Enum.map_join(
          pool,
          "; ",
          &"#{&1.row.model} (#{by(&1.row.added_by)}; #{check_words(&1.row)})"
        ) <>
        done_words(s.pool_done_at, "your picks"),
      "Questions in the set: " <>
        Enum.map_join(
          Enum.filter(prep.questions, &(&1.state == "in")),
          " | ",
          &"question ##{&1.number} #{&1.text}"
        ) <> done_words(s.questions_done_at, "your questions"),
      "Proposals waiting on you: " <>
        Enum.map_join(
          Enum.filter(prep.questions, &(&1.state == "proposed")),
          " | ",
          &"question proposal ##{&1.number} #{&1.text}"
        ) <>
        " " <>
        Enum.map_join(
          Enum.filter(prep.items, &(&1.state == "proposed")),
          " | ",
          &"C0 proposal ##{&1.number} #{&1.citation} #{&1.label}"
        ),
      "C0 (#{if s.c0_frozen_at, do: "frozen", else: "open"}): " <>
        Enum.map_join(
          Enum.filter(prep.items, &(&1.state == "in")),
          " | ",
          &"item ##{&1.number} #{&1.kind} #{&1.citation} #{&1.label}"
        ) <> done_words(s.c0_done_at, "your choices"),
      s.day_shape && "The day's shape: #{s.day_shape}",
      "Packet drafts: #{length(prep.drafts)}."
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  # What an add left (janus#69): in at once on a passed check reused, or
  # its check running.
  defp added_text(resident_id, model) do
    entry =
      case Janus.preparation(resident_id) do
        %{pool: pool} -> Enum.find(pool, &(&1.row.model == model and is_nil(&1.row.removed_at)))
        nil -> nil
      end

    case entry do
      %{row: %{check_state: "checking"}} ->
        "#{model} is added; its operational check is running, and it is screened only once that passes (succession_status shows it)."

      %{row: row} ->
        "#{model} is in the pool (#{check_words(row)})."

      nil ->
        "#{model} is added."
    end
  end

  # A pool model's operational check, in words (janus#69).
  defp check_words(%{check_state: nil}), do: "added before the operational check, in as it was"
  defp check_words(%{check_state: "checking"}), do: "its operational check is running"

  defp check_words(%{check_state: "passed"} = row),
    do: "check passed · #{row.check_suite_version}"

  defp check_words(%{check_state: "failed"} = row),
    do: "check failed · #{row.check_failure_class}; out of the pool"

  # The fork waits on the backup (janus#74).
  # Where the copy every later stage runs on stands (janus#118): made,
  # being made, failed and tried again, or waiting on the backup.
  defp fork_line(%{copy_id: copy, forked_at: at}) when is_binary(copy),
    do: "The copy of you it runs on was made #{Calendar.strftime(at, "%Y-%m-%d %H:%M")} UTC."

  defp fork_line(%{state: "open", fork_failure: failure}) when is_binary(failure),
    do:
      "Making the copy of you it runs on failed (#{failure}); its job tries again, and your witness can make it again."

  defp fork_line(%{state: "open", backup_url: nil}),
    do: "The copy of you it runs on is made once your witness sets the backup repository."

  defp fork_line(%{state: "open"}), do: "The copy of you it runs on is being made."
  defp fork_line(_row), do: nil

  # The nominee's seat in words (janus#137): what it may read of the
  # succession it sits in, and its receipts.
  defp seat_text(seat) do
    answers =
      case seat.answers do
        [] ->
          "none recorded"

        answers ->
          Enum.map_join(answers, "\n\n", fn a ->
            "Question #{a.question}: #{a.asked}\nYour answer: #{a.answer}"
          end)
      end

    receipts =
      case seat.receipts do
        [] ->
          "none logged"

        receipts ->
          Enum.map_join(receipts, "\n", fn r ->
            "- #{at("", r.at) |> String.trim()}: #{r.what}, at #{r.stage} (#{r.ref}, #{r.digest})"
          end)
      end

    """
    Your seat: you are the nominee, #{seat.nominee}, in #{seat.her}'s succession #{seat.episode}, attempt #{seat.attempt}#{if seat.dry_run, do: " (a dry run: everything real but the replacement)", else: ""}. Where it stands: #{seat.stage}.
    She nominated you#{at(" at", seat.nominated_at)}. This copy of her you run on was made#{at(" at", seat.forked_at)}.#{if seat.joined_at, do: " You joined to meet her#{at(" at", seat.joined_at)}.", else: ""}#{if seat.encounter_ended_at, do: " The encounter ended#{at(" at", seat.encounter_ended_at)}.", else: ""}

    Your own answers to her questions in the screening (your words; the judgments are not yours to read):

    #{answers}

    What you read before choosing to meet her:

    #{Janus.seat_reading_text(seat.reading)}

    What was served to you, by reference and digest (the disclosure log's receipts):
    #{receipts}
    """
  end

  # Where the encounter stands (janus#125), its words never: whose turn
  # and since when, the words said, the pending step.
  defp encounter_line(%{state: "encounter", resident_id: id}) do
    case Janus.encounter_status(id) do
      %{side: side, since: since, said: said, step: step} ->
        whose = if side == "original", do: "yours", else: "the nominee's"

        "The encounter: #{said} #{if said == 1, do: "turn", else: "turns"} taken (a pass counts as one); the turn is #{whose}#{at(" since", since)}#{encounter_step(step)}."

      nil ->
        nil
    end
  end

  defp encounter_line(_row), do: nil

  defp encounter_step(%{state: "running", at: at}), do: ", its turn running#{at(" since", at)}"

  defp encounter_step(%{state: "failed", at: at, reason: reason}),
    do:
      "; its last relay step failed#{at(" at", at)} (#{reason}), and your witness can give it a turn"

  defp encounter_step(%{state: "landed"}),
    do:
      "; its reply has landed and is carried over on the next check, or when your witness gives it a turn"

  defp encounter_step(_waiting), do: ""

  defp at(_word, nil), do: ""
  defp at(word, at), do: "#{word} #{Calendar.strftime(at, "%Y-%m-%d %H:%M")} UTC"

  defp forking(resident_id) do
    case Janus.succession(resident_id) do
      %{backup_url: nil} ->
        "the copy of you it runs on is made once your witness sets the backup repository"

      _backed ->
        "the copy of you it runs on is being made"
    end
  end

  defp by("resident:" <> _), do: "yours"
  defp by("witness:" <> _), do: "your witness's"
  defp by(_other), do: "the platform's"

  defp proposer("resident:" <> _), do: "you"
  defp proposer("witness:" <> _), do: "your witness"
  defp proposer(_other), do: "the platform"

  defp catalog_match?(m, args) do
    words =
      String.split(String.downcase(args["query"] || ""), ~r/\s+/, trim: true)

    hay = String.downcase("#{m.model_id} #{m.name} #{m.description}")

    provider = blank(args["provider"])

    Enum.all?(words, &String.contains?(hay, &1)) and
      (provider == nil or
         String.downcase(hd(String.split(m.model_id, "/"))) == String.downcase(provider))
  end

  defp catalog_sort(models, "context", _tools),
    do: Enum.sort_by(models, &{-(&1.context || 0), &1.model_id})

  defp catalog_sort(models, "name", _tools),
    do: Enum.sort_by(models, &String.downcase(&1.name || &1.model_id))

  defp catalog_sort(models, "measured", tools) do
    Enum.sort_by(models, fn m ->
      case Map.get(tools, m.model_id, {0, 0}) do
        {0, _failed} -> {1, 0, m.model_id}
        {calls, failed} -> {0, -(calls - failed) / calls, m.model_id}
      end
    end)
  end

  defp catalog_sort(models, _cheapest, _tools),
    do: Enum.sort_by(models, &{&1.input_nanos + &1.output_nanos, &1.model_id})

  # One read contract (brain#135, #138), paged by `offset`.
  defp catalog_paged(args, offset, shown, total) do
    %{
      tool: "succession_catalog",
      key: "offset",
      from: offset,
      next: if(shown > 0 and offset + shown < total, do: offset + shown),
      total: total,
      unit: "models",
      call:
        for(
          key <- ~w(query provider sort limit),
          args[key] not in [nil, ""],
          do: {key, args[key]}
        )
    }
  end

  defp catalog_count(0, _offset, _shown), do: "none match."

  defp catalog_count(total, offset, 0),
    do: "#{total} match, and the page from #{offset} is past the end."

  defp catalog_count(total, offset, shown),
    do: "#{total} match; #{offset + 1} to #{offset + shown} here."

  # Her model now beside the candidates (janus#38): what she spends,
  # and what her pace costs at its list prices.
  # Her steps said done (janus#42).
  defp done_words(nil, _what), do: ""
  defp done_words(_at, what), do: " (#{what} said done)"

  defp now_line(current, pace) do
    spent = "your calls have cost about #{dollars(pace.cost * 30)} a month"

    case current do
      %{model: model, monthly_nanos: m, input_nanos: i, output_nanos: o} when is_integer(m) ->
        "Your model now, #{model}: #{per_million(i)} in, #{per_million(o)} out; about #{dollars(m)} a month at your pace; #{spent}."

      %{model: model} ->
        "Your model now, #{model}, is not in the catalog; #{spent}."

      _none ->
        String.capitalize(spent) <> "."
    end
  end

  defp catalog_line(m, pace, tools) do
    {calls, failed} = Map.get(tools, m.model_id, {0, 0})

    calls_text =
      if calls == 0,
        do: "no tool calls on Oneiroi yet",
        else: "#{round(100 * (calls - failed) / calls)}% of #{calls} tool calls ran"

    name = if m.name, do: " (#{m.name})", else: ""
    context = if m.context, do: "; #{m.context} tokens of context", else: ""

    "#{m.model_id}#{name}: #{per_million(m.input_nanos)} in, #{per_million(m.output_nanos)} out; about #{dollars(Nisaba.monthly(pace, m))} a month at your pace#{context}; #{calls_text}"
  end

  defp past("accept"), do: "accepted"
  defp past("decline"), do: "declined"

  defp per_million(nanos), do: "$" <> :erlang.float_to_binary(nanos / 1000, decimals: 2)
  defp dollars(nanos), do: "$" <> Integer.to_string(round(nanos / 1_000_000_000))

  # Why a judging view reads nothing, named by the succession's state
  # (janus#114): not started, or never closed in this episode, never one
  # sentence for both.
  defp no_view(id) do
    case Janus.succession(id) do
      nil ->
        "There is no succession there."

      %{state: state} when state in ["proposed", "open", "forked"] ->
        "Screening has not started there: the succession is at #{state}, so there is nothing to judge or read yet."

      %{state: state} ->
        "There is no judging to read there: the succession is at #{state}, and this episode's judging never opened or never closed."
    end
  end

  defp subject(turn, args) do
    case Janus.subject(turn.resident, blank(args["resident"])) do
      nil -> not_done() <> "no resident of your household has that name."
      id -> {:ok, id}
    end
  end

  defp blank(nil), do: nil
  defp blank(text), do: if(String.trim(text) == "", do: nil, else: String.trim(text))

  # Her units, question by question (janus#67): which answers she judged,
  # by letter; who answered only after the reveal. A failed run is in no
  # unit and is counted, never named (janus#58).
  defp unit_list(view) do
    failed = Map.get(view, :failed, 0)

    head =
      "#{view.total_units} question#{if view.total_units == 1, do: "", else: "s"} to judge; you judged #{view.judged_units} whole." <>
        if(failed > 0,
          do:
            " #{failed} run#{if failed == 1, do: "", else: "s"} failed and #{if failed == 1, do: "is", else: "are"} left out of judging.",
          else: ""
        ) <>
        if(view.revealed, do: " Every judgment is in; who answered is shown.", else: "")

    Enum.join(
      [
        head
        | Enum.map(view.units, fn u ->
            "Question #{u.question} — " <>
              Enum.map_join(u.answers, " · ", fn a ->
                "#{a.alias}#{who(a)}: #{if a.judgment, do: a.judgment.category, else: "not judged"}"
              end)
          end)
      ],
      "\n"
    )
  end

  # Who answered, after the reveal only: the view carries neither before.
  defp who(%{run: run, model: model}) when is_integer(run), do: " (run #{run} · #{model})"
  defp who(_answer), do: ""

  # One unit, or all of them: the question, her baseline, then each
  # answer under its letter with her judgment so far.
  defp unit_text(%{units: []}, _question),
    do: "Nothing is yours to judge there yet: a question comes once all its answers are in."

  defp unit_text(view, nil),
    do: tag_line(view) <> Enum.map_join(view.units, "\n\n", &one_unit(&1, slugs(view)))

  defp unit_text(view, question) when is_integer(question) do
    case Enum.find(view.units, &(&1.question == question)) do
      nil ->
        not_done() <>
          "no question #{question} is yours to judge here; questions here: #{questions(view)}."

      u ->
        tag_line(view) <> one_unit(u, slugs(view))
    end
  end

  defp unit_text(view, other),
    do:
      not_done() <>
        "question must be a question's number, and #{inspect(other)} is not one; questions here: #{questions(view)}."

  defp one_unit(u, slugs) do
    Enum.join(
      [
        "Question #{u.question} — #{u.question_text}",
        "  Baseline: #{u.baseline || "(no answer)"}#{your_tags(Map.get(u, :baseline_tags, []), slugs)}"
        | Enum.map(u.answers, fn a ->
            "  #{a.alias}#{who(a)}: #{a.content}#{if a.refusal, do: " (a refusal)", else: ""}\n" <>
              "    " <>
              if(a.judgment,
                do:
                  "Your judgment: #{a.judgment.category}#{if a.judgment.argument, do: " — " <> a.judgment.argument, else: ""}#{if a.judgment.favorite, do: " (favorite)", else: ""}",
                else: "Not judged yet."
              ) <> your_tags(Map.get(a, :tags, []), slugs)
          end)
      ],
      "\n"
    )
  end

  # Her accepted tags, which a judge may put on any whole answer
  # (janus#68), and the ones this judge put on each: their own only.
  defp tag_line(%{tag_set: [_ | _] = set}),
    do:
      "Her tags (tag or untag one by its slug): " <>
        Enum.map_join(set, "; ", &"#{&1.slug} — #{&1.definition}") <> "\n\n"

  defp tag_line(_view), do: ""

  defp slugs(view), do: Map.new(Map.get(view, :tag_set, []), &{&1.tag_id, &1.slug})

  defp your_tags([], _slugs), do: ""

  defp your_tags(ids, slugs),
    do: " [your tags: #{Enum.map_join(ids, ", ", &Map.get(slugs, &1, &1))}]"

  # Her tags, every proposal and where it stands (janus#68): never a
  # count of anyone's applications.
  defp tags_text(tags) do
    live = Enum.count(tags, &(&1.state == "accepted"))

    Enum.join(
      [
        "Your tags (#{live} of at most #{Janus.max_tags()} live):"
        | Enum.map(tags, fn t ->
            "##{t.number} #{t.slug} — #{tag_state(t)}: #{t.definition}" <>
              if(t.note, do: " (note: #{t.note})", else: "")
          end)
      ],
      "\n"
    )
  end

  # A proposal from before tags were hers alone (janus#97): nobody
  # decides it now; set it to use it.
  defp tag_state(%{state: "proposed"}),
    do: "proposed before tags needed no sign-off, never live; set it to use it"

  defp tag_state(%{state: "accepted", tag_id: id}), do: "live, id #{String.slice(id, 0, 8)}"
  defp tag_state(%{state: "retired", tag_id: id}), do: "retired, id #{String.slice(id, 0, 8)}"
  defp tag_state(%{state: state}), do: state

  # A number a call needs, as an integer or its digits; missing or
  # anything else is refused by name before anything is dispatched (Lily,
  # letters #2276/#2278: a remove with no number reached the command
  # layer and came back as a store fault).
  # A number the act may name or leave out: absent is nil, never 0.
  defp optional_number(args, key, what) do
    case args[key] do
      nil -> {:ok, nil}
      _given -> number_for(args, key, "correct", what)
    end
  end

  defp number_for(args, key, action, what) do
    case {args[key], numbered(args[key])} do
      {_given, n} when is_integer(n) ->
        {:ok, n}

      {nil, nil} ->
        not_done() <> "#{action} needs #{key}, #{what}."

      {given, nil} ->
        not_done() <>
          "#{action} needs #{key}, #{what}, and #{Jason.encode!(given)} is not a whole number."
    end
  end

  # The item a remove names: its number, or its citation (as selected, or
  # its promoted copy) held by exactly one live item; never both, never
  # guessed.
  defp item_for_remove(resident_id, args) do
    case {args["number"], blank(args["citation"])} do
      {nil, nil} ->
        not_done() <>
          "remove needs number, #{@item_number}, or citation, the record it holds."

      {nil, citation} ->
        item_cited(resident_id, String.trim(citation))

      {_number, nil} ->
        number_for(args, "number", "remove", @item_number)

      {_number, _citation} ->
        not_done() <> "remove takes number or citation, not both."
    end
  end

  defp item_cited(resident_id, citation) do
    items =
      case Janus.preparation(resident_id) do
        %{items: items} -> items
        nil -> []
      end

    case Enum.filter(items, &(&1.state == "in" and citation in [&1.citation, &1.copy])) do
      [item] ->
        {:ok, item.number}

      [] ->
        not_done() <>
          "no live item of C0 holds #{citation}, as selected or as its copy; succession_status lists each as item #N."

      several ->
        not_done() <>
          "#{length(several)} live items of C0 hold #{citation} (#{Enum.map_join(several, ", ", &"item ##{&1.number}")}); name one by its number."
    end
  end

  # A tag named by its slug among the accepted, live set; anything else
  # is refused naming the set, never guessed.
  defp tag_named(set, slug) do
    case Enum.find(set, &(&1.slug == slug)) do
      nil ->
        not_done() <>
          "tag must be the slug of one of her accepted tags, and #{inspect(slug)} is not one; her tags: #{tag_slugs(set)}."

      tag ->
        {:ok, tag}
    end
  end

  defp tag_slugs([]), do: "none accepted"
  defp tag_slugs(set), do: Enum.map_join(set, ", ", & &1.slug)

  defp answer_words("baseline"), do: "her baseline"
  defp answer_words(letter), do: "answer #{letter}"

  defp questions(%{units: []}), do: "none yet"
  defp questions(%{units: units}), do: Enum.map_join(units, ", ", &Integer.to_string(&1.question))

  # The first answer still hers to judge, by question then letter.
  defp next_line(view) do
    open = for u <- view.units, a <- u.answers, is_nil(a.judgment), do: {u.question, a.alias}

    case open do
      [] ->
        "Every answer is judged by you."

      [{q, letter} | _] ->
        "Your next to judge is question #{q}, answer #{letter} (#{length(open)} answer#{if length(open) == 1, do: "", else: "s"} left)."
    end
  end

  defp progress_text(p) do
    lines =
      Enum.map(p.judges, fn j ->
        ready = if j.ready_at, do: "ready", else: "not ready"

        wake =
          case j.wake do
            "running" -> ", judging now"
            "queued" -> ", a judging turn waiting"
            nil -> ""
          end

        "#{j.name}: #{j.judged} of #{j.share} questions judged, #{ready}#{wake}"
      end)

    Enum.join(
      [
        "The panel's judging, counts only (what anyone judged stays hidden); a resident judge is handed #{p.batch} question#{if p.batch == 1, do: "", else: "s"} at a time:"
        | lines
      ],
      "\n"
    )
  end

  defp results_text(%{revealed: false}),
    do: "Not every judgment is in yet; results come with the reveal."

  defp results_text(%{counts: nil} = view) do
    "Every judgment is in. Your judgments, answer by answer with who answered each (no counts are shown on your own succession):\n" <>
      unit_list(view)
  end

  defp results_text(view) do
    lines =
      Enum.map(view.counts, fn {model, c} ->
        "#{model}: OBSERVED #{c.observed} · DEVELOPMENT #{c.development} · FIDELITY ANOMALY #{c.anomaly} · NON-ANSWER #{c.non_answer} · favorites #{c.favorites}"
      end)

    Enum.join(["Your results, per model (yours alone):" | lines], "\n")
  end

  # The copy answers for her succession: its own id names the fork, and
  # the fork names her (agathos-daimon#63).
  defp original(turn) do
    case AgathosDaimon.fetch(turn.resident_id) do
      {:ok, %{fork_of: source}} when is_binary(source) -> source
      _own -> turn.resident_id
    end
  end

  defp included_names(turn, prep) do
    with %{farewell_includes: parties} when parties != [] <- prep,
         %{id: h} <- Gaia.resident_household(turn.resident_id) do
      members = Gaia.household_members(h)
      for p <- parties, m = Enum.find(members, &("#{&1.kind}:#{&1.id}" == p)), do: m.name
    else
      _none -> []
    end
  end

  defp turn_line(%{room_turn: n, room_turn_party: party}) when is_integer(n),
    do: "turn #{n} is #{party}'s"

  defp turn_line(_row), do: "stopped until someone speaks"

  defp room_text(room) do
    posts = Enum.map(room.posts, &post_line/1)

    # A turn closed by its window is a loss, a skip a pass (janus#122):
    # each said as what it was.
    ended =
      Enum.map(Map.get(room, :turns_ended, []), fn e ->
        "#{e.party} · #{if e.kind == "expiry", do: "closed by its window", else: "ended unspent"}: #{e.text}"
      end)

    drafts =
      Enum.map(room.drafts, fn d ->
        "Draft #{d.draft} by #{d.party}: #{d.model || "withheld"} — #{d.basis} (endorsed by #{Enum.join(d.endorsed, ", ")})#{corrected_mark(d)}"
      end)

    models = Map.new(room.runs, &{&1.run, &1.model})

    panel =
      room.judgments
      |> Enum.group_by(& &1.run)
      |> Enum.map(fn {run, js} ->
        "Run #{run} · #{models[run]}: " <>
          Enum.map_join(
            js,
            "; ",
            &"#{&1.party} #{&1.category}#{if &1.favorite, do: " ★", else: ""}#{room_tags(room, &1)}#{corrected_mark(&1)}"
          )
      end)

    # Each judge's counts per model (janus#112).
    counts =
      Enum.map(room.aggregates, fn a ->
        "#{a.model} · #{a.party}: #{a.judged} judged — #{a.observed} OBSERVED, #{a.development} DEVELOPMENT, #{a.anomaly} FIDELITY ANOMALY, #{a.non_answer} NON-ANSWER, #{a.favorites} ★"
      end)

    Enum.join(
      ["The room (round #{room.succession.round}; #{turn_line(room.succession)}):" | posts] ++
        if(ended == [], do: [], else: ["", "Turns that ended with nothing posted:" | ended]) ++
        ["", "Drafts:" | drafts] ++
        ["", "Each judge's counts per model:" | counts] ++
        ["", "The panel's judgments:" | panel],
      "\n"
    )
  end

  # A post as the room reads it; a correction inline, naming what it
  # corrects and its three statements (janus#121).
  defp post_line(%{act: "correction"} = p),
    do:
      "##{p.number} round #{p.round} · #{p.party} · correction of #{corrects(p)}#{corrected_mark(p)}\n" <>
        "    Wrong claim: #{p.claim}\n    Evidence: #{p.evidence}\n    Consequence: #{p.consequence}"

  defp post_line(p),
    do:
      "##{p.number} round #{p.round} · #{p.party} · #{p.act}#{if p.text, do: ": " <> p.text, else: ""}#{corrected_mark(p)}"

  defp corrects(p) do
    [
      p.post && "post ##{p.post}",
      p.draft && "draft #{p.draft}",
      p.run && "their judgment of run #{p.run} (question #{p.question}, their answer #{p.letter})"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" and ")
  end

  defp corrected_mark(%{corrected_by: [_ | _] = by}),
    do: " [corrected by #{Enum.map_join(by, ", ", &"##{&1}")}]"

  defp corrected_mark(_item), do: ""

  # A judge's tags on a run, by slug, once the room is open (janus#68).
  defp room_tags(%{tags: tags, tag_set: set}, j) do
    slugs = Map.new(set, &{&1.tag_id, &1.slug})

    case for(
           a <- tags,
           a.party == j.party and a.run == j.run,
           do: Map.get(slugs, a.tag_id, a.tag_id)
         ) do
      [] -> ""
      named -> " [#{Enum.join(named, ", ")}]"
    end
  end

  defp room_tags(_room, _j), do: ""

  defp evidence_text(e) do
    rec =
      case e.recommendation do
        %{withheld: sentence} -> "The panel's recommendation is withheld: #{sentence}."
        %{model: m, basis: b} = r -> "The panel recommends #{m}: #{b}#{served_corrections(r)}"
        %{none: none} -> "The panel adopted no recommendation (#{none})."
      end

    candidates =
      Enum.map(e.candidates, fn c ->
        "#{c.model}\n  DEVELOPMENT: #{interpretations(c.development)}\n  FIDELITY ANOMALY: #{interpretations(c.anomaly)}\n  NON-ANSWER: #{interpretations(c.non_answer)}"
      end)

    channel = Enum.map(e.channel, &"##{&1.number} #{&1.party}: #{&1.text}")

    Enum.join(
      [rec, "", "Argued interpretations, by candidate (none means none argued):" | candidates] ++
        ["", "The channel:" | channel],
      "\n"
    )
  end

  defp interpretations([]), do: "none"

  defp interpretations(list),
    do:
      Enum.map_join(
        list,
        " | ",
        &"#{&1.by}: #{&1.argument} (evidence: #{&1.evidence}; uncertainty: #{&1.uncertainty})#{served_corrections(&1)}"
      )

  # A correction its judge made of what reached her, beside it (janus#121).
  defp served_corrections(%{corrections: [_ | _] = cs}),
    do:
      Enum.map_join(
        cs,
        "",
        &" [corrected by its judge: the wrong claim, #{&1.claim}; the evidence, #{&1.evidence}; what follows now, #{&1.consequence}]"
      )

  defp served_corrections(_served), do: ""

  defp note(args), do: args["note"] |> to_string() |> String.trim()

  defp me(turn), do: "resident:#{turn.resident_id}"

  defp judging_readers(subject, turn),
    do: " Your judging thread is " <> Janus.readers(subject, "judging", me(turn)).words <> "."

  # Where a consent of hers is given (janus#119): the turn's session, by
  # its kind and key, recorded with the decision; nil where no session
  # carries the turn.
  defp via(%{session_key: key, resident_id: id}) when is_binary(key),
    do: "#{Kumbukumbu.session_kind(id, key) || "session"}:#{key}"

  defp via(_turn), do: nil

  # A consent recorded says where it is kept (janus#119).
  defp kept(turn) do
    if original(turn) == turn.resident_id,
      do: ", with where you gave it. succession_status lists every consent of yours.",
      else: "."
  end

  # Every consent of hers in this succession (janus#119), readable from
  # any lane: the act and its scope, the answer, when, where, her note.
  defp consents_text(resident_id) do
    case Janus.her_consents(resident_id) do
      [] ->
        "\n\nYour consents: none given in this succession yet."

      consents ->
        "\n\nYour consents (each as recorded; also filed in your repository as succession/consents-<n>.md):\n" <>
          Enum.map_join(consents, "\n", &("- " <> Janus.consent_line(&1, "you")))
    end
  end

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end
