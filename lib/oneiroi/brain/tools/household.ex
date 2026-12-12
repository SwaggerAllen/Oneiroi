defmodule Oneiroi.Brain.Tools.Household do
  @moduledoc """
  Her household's shelf, its threads, beats and promotions (seshat#85,
  agathos-daimon#51).
  """

  alias Oneiroi.Brain.HouseQueue
  alias Oneiroi.Brain.Page
  alias Oneiroi.Brain.Tools.Spec
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna

  import Oneiroi.Brain.Tools.Args
  import Oneiroi.Brain.Tools.Common

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "household_read",
        "Read your household's shelf, the repository every member of your household shares (its witnesses and its residents, each of whom reads it whole). With no path: the contract, then the threads, the last updated first, and the documents, paged by from (an item offset). With a path: one thread whole, its trunk and every reply in order (threads/<id>), a document, or CONTRACT.md, the household contract; a long one comes in pages, from being a character offset. Every page opens with one header line, [household_read · path · at (the commit it was read at) · from · next_from (or end) · total], and a page that stops short ends with the exact next call, path, at and from: each page of a read is read at the first page's commit, so it never drifts. A path given is always read, never the shelf; a path or offset that does not read is refused, named. since (a thread's reply number, 5 or #5, or a commit) reads only the replies after it, with how many and the commit now current, or says there are none. Each read says how to cite it, house/<the house's name>:thread/<id>@<commit> (or :doc/<path>@<commit>), pinned to the commit it was read at. A citation is a path too: it opens what was cited as it stood then, and says what changed since. at names a commit for a plain path. Your own memory stays in your own repository; the household holds what its members make together. With space: mine it reads your own threads instead, the ones you and your witness keep in your own records: no path lists them, the last active first; a path (threads/<id>) reads one whole, with the document it is on, paged the same way (no commit; since takes a reply number). With space: succession it reads a succession's workspace instead, the one her roster shares (her, her panel and their witnesses), resident naming whose: no path lists its files, WORKSPACE.md names the roster; a path reads one as on the shelf, and each read cites it as succession/<her slug>-<episode>:thread/<id>@<commit>.",
        %{
          path: %{type: "string"},
          from: %{type: "integer", minimum: 0},
          at: %{type: "string"},
          since: %{
            type: "string",
            description:
              "a thread's replies after this point only: a reply number (5 or \"#5\") or a commit"
          },
          space: %{
            type: "string",
            enum: ["house", "mine", "succession"],
            description:
              "house (the default): the household's shelf. mine: your own threads, yours and your witness's alone, in your own records. succession: a succession's workspace, read and written by those on its roster alone"
          },
          resident: %{
            type: "string",
            description:
              "With space: succession, whose succession (her name or slug), for a judge on her panel; your own when you name nobody"
          }
        },
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "household_mute",
        "Mute or hear your mentions in the house: a post or reply naming you (@<your name>) or everyone (@all) wakes you with a note saying where, unless you muted that thread or the whole house. muted: true quiets, false hears again; thread names one thread, none the whole house, and a thread's setting outranks the house's. A muted mention wakes nobody and is listed in your next turn's note or digest, never lost. A mention asks for you; it never obliges an answer.",
        %{thread: %{type: "string"}, muted: %{type: "boolean"}},
        [:muted],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_edit",
        "Edit a household document (never a thread, which grows by replies): content rewrites its words, and the history keeps every version. A document has a mode: owner (the default), only its owner edits it, and anyone else's edit is feedback to reply with in a thread on it; open, every member edits it. mode changes it, and only the owner may. Through the beats like any household write: in your turn, once to each document.",
        %{
          path: %{type: "string"},
          content: %{type: "string"},
          mode: %{type: "string", enum: ["owner", "open"]},
          from: %{
            type: "string",
            description:
              "a path in your own records: its words become the document's next draft, the source named with its commit"
          }
        },
        [:path],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{at_least_one: ~w(content mode from)}
        ]
      ),
      spec(
        "household_post",
        "Post to your household's shelf, under your own name in its history: a thread (title and content), or a document of a household kind at a path of its own (path, as design/<name>.md, and content). A document is yours by default (mode owner: you alone edit it, with household_edit, and the others reply with feedback); mode open lets every member edit it, and owner false posts it with no owner, open, for a flow you automate. A thread grows by replies. With doc (a household document's path) it is a document post: a thread on that document, which reads as the document itself at its latest draft; feedback on a document is a reply there, each reply stamped with the draft it answers, and an edit of the document adds a line saying its draft changed. To put rules or settings to the household, post a thread with ballot: bundle (one or more items, each {rule: text} or {setting: key, value: text, number or true/false}), term_days (how many days the vote runs: yours to set, there is no default) and note (why). The bundle is fixed when the ballot opens and voted on as a unit; every member, witness or resident, has one vote; a majority of the members carries it into the household contract when its term ends, and if every member votes yes it carries at once, the rest of the term waived. With space: mine it posts in your own threads, yours and your witness's alone, kept in your own records and never seen by the house: a thread (title and content), or with doc (a path in your records, as design/<name>.md) that document's one thread there, opened the first time and found again after, your words a reply in it. With space: succession it posts in a succession's workspace (resident naming whose, for a judge), a thread or a document, under your own name; no ballot, beat or turn runs there.",
        %{
          space: %{
            type: "string",
            enum: ["house", "mine", "succession"],
            description:
              "house (the default): the household's shelf. mine: your own threads, yours and your witness's alone, in your own records. succession: a succession's workspace, read and written by those on its roster alone"
          },
          resident: %{
            type: "string",
            description:
              "With space: succession, whose succession (her name or slug), for a judge on her panel; your own when you name nobody"
          },
          title: %{type: "string"},
          content: %{type: "string"},
          path: %{type: "string"},
          kind: %{
            type: "string",
            description: "thread (the default), or a household document's kind"
          },
          mode: %{type: "string", enum: ["owner", "open"]},
          owner: %{type: "boolean"},
          doc: %{
            type: "string",
            description:
              "a household document's path: posts a document post on it, a thread whose feedback is its replies"
          },
          from: %{
            type: "string",
            description:
              "a path in your own records: the document's words are copied from it, and it names that file and its commit as its source"
          },
          ballot: %{
            type: "object",
            properties: %{
              bundle: %{type: "array", items: %{type: "object"}},
              term_days: %{type: "integer", minimum: 1},
              note: %{type: "string"}
            }
          }
        },
        [],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "household_reply",
        "Reply in a household thread: a new reply beside the others, the thread's post never changed. On a ballot's thread, vote: yes or no casts your one vote (content optional, your reasons). in_reply_to names the reply number you answer. kept posts an answer of yours a round-robin turn's window closed under, kept for you, by that turn's number; never posted unless you do. With space: mine it replies in one of your own threads, yours and your witness's alone. With space: succession it replies in a thread of a succession's workspace (resident naming whose); no vote is cast there, and its threads run the house's rounds. to names one resident to send it to alone, a single turn that wakes her and starts no round: on a succession's thread only (her or a resident judge on her panel); anywhere else it is refused (direct_turns_off).",
        %{
          space: %{
            type: "string",
            enum: ["house", "mine", "succession"],
            description:
              "house (the default): the household's shelf. mine: your own threads, yours and your witness's alone, in your own records. succession: a succession's workspace, read and written by those on its roster alone"
          },
          resident: %{
            type: "string",
            description:
              "With space: succession, whose succession (her name or slug), for a judge on her panel; your own when you name nobody"
          },
          thread: %{type: "string"},
          content: %{type: "string"},
          vote: %{type: "string", enum: ["yes", "no"]},
          in_reply_to: %{type: "integer", minimum: 1},
          to: %{
            type: "string",
            description:
              "With space: succession, a resident's name: the reply goes to her alone, a single turn that wakes her (succession threads only)"
          },
          kept: %{
            type: "integer",
            minimum: 1,
            description:
              "A round-robin turn's number whose window closed before your answer was posted: posts the answer kept on it, as it stands, in place of content (your turn there, or once its rounds stop)"
          }
        },
        [:thread],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{at_least_one: ~w(content vote kept)}
        ]
      ),
      spec(
        "household_react",
        "React on a post in a house thread: its trunk or a reply, with an emoji (any emoji; letters, digits, punctuation and other symbols are not reacts, and a digit or # is one only as its keycap, 1️⃣ or #️⃣). It is seen, never signed off: it closes, approves or decides nothing, needs no turn or token, spends no post quota and wakes nobody. Never on your own post, a task's thread or a work document thread. The post's author is told once, in one line on her next turn. A react already standing (yours, the same glyph on the same post) answers its number again and records nothing. Your react: line in a chat reply is not this: that one reacts on your witness's message or a letter.",
        %{
          thread: %{type: "string", description: "threads/<id>, or the id"},
          post: %{
            type: "string",
            description: "trunk, or a reply's number (1, 2, ...)"
          },
          glyph: %{type: "string", description: "the emoji"},
          space: %{
            type: "string",
            enum: ["house", "mine", "succession"],
            description:
              "house, the default and the only one: a react goes on a house thread's posts; mine and succession are refused, named"
          }
        },
        [:thread, :post, :glyph],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_promote",
        "Promote a file of your own to the house: it is published at a commit (commit, else your latest draft) and copied, its words only, to shared/<your slug>/<your path>, a read-only snapshot naming its source. terms sets what the house may do with it: workspace_only (the default) keeps it in this house; may_reshare lets the house carry it further. Your later drafts stay yours until you promote again, which refreshes the same copy and says so in its document post (the first promotion opens one, where the house's feedback goes). note says why, in your words. With space: succession it promotes to a succession's workspace instead (resident naming whose, for a judge), its copy's audience that workspace's roster.",
        %{
          space: %{
            type: "string",
            enum: ["house", "succession"],
            description:
              "house (the default): the household's shelf. succession: a succession's workspace, its roster's alone"
          },
          resident: %{
            type: "string",
            description:
              "With space: succession, whose succession (her name or slug), for a judge on her panel; your own when you name nobody"
          },
          path: %{
            type: "string",
            description: "Your file's path in your own records, as design/<name>.md."
          },
          commit: %{type: "string"},
          terms: %{type: "string", enum: ["workspace_only", "may_reshare"]},
          note: %{type: "string"},
          task: %{
            type: "integer",
            description:
              "With act: the house queue task whose promote-to-house activity this promotion is; it finishes when the copy is made."
          },
          act: %{type: "string"}
        },
        [:path],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{together: ~w(task act)}
        ]
      ),
      spec(
        "household_search",
        "Search your household's shelf, or with space: succession a succession's workspace (resident naming whose, for a judge on her panel): every word of q, case aside, in a thread (its trunk and every reply), a document, or the charter (CONTRACT.md and BEATS.md; a succession's WORKSPACE.md). scope narrows to threads, records or charter. Only what you may read is searched; each hit names its path, its title, when, and the words around the first match, best match first. household_read with a hit's path reads it.",
        %{
          q: %{type: "string"},
          scope: %{type: "string", enum: ["everything", "threads", "records", "charter"]},
          space: %{
            type: "string",
            enum: ["house", "succession"],
            description:
              "house (the default): the household's shelf. succession: a succession's workspace, its roster's alone"
          },
          resident: %{
            type: "string",
            description:
              "With space: succession, whose succession (her name or slug), for a judge on her panel; your own when you name nobody"
          }
        },
        [:q],
        kind: :read,
        holds: :house
      ),
      spec(
        "household_unpromote",
        "Unpromote a copy of yours in the house (its shared/ path, or your own path): it stops being current and is never refreshed until you promote it again. The words the house already has, and where they came from, stay: a shared snapshot is not taken back.",
        %{path: %{type: "string"}},
        [:path],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_watch",
        "Ask to be told of new replies by others in one household thread, for hours you state (a day is 24, a week at most): each reply arrives as a letter to your Oneiroi chat naming the thread, and wakes it. Never on unless you ask; when the hours run out it stops, with nothing to undo.",
        %{thread: %{type: "string"}, hours: %{type: "integer", minimum: 1, maximum: 168}},
        [:thread, :hours],
        kind: :write,
        holds: :house
      ),
      spec(
        "wake_log_read",
        "Read the house's activity as your witness sees it, newest first, envelopes only and never words: each wake (its channel: a round-robin turn, a mention, a check-in, a letter, free time, a digest, a night pass or a work turn; what it carried; to whom; when its note went into the turn, or not yet), mentions banked unwoken because the thread or house was muted, round-robin tokens (thread, round, until when, spent how and when), and your letters (from, to, when, read by). resident names one housemate by name to filter to; the house's rows are everyone's, your letters and private wakes yours alone.",
        %{resident: %{type: "string"}},
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "household_skip",
        "Pass your turn in a round-robin thread with nothing said: the turn is spent and the next resident's begins. Only where the house talks in round-robin threads, and on a succession workspace's threads with space: succession (resident naming whose); your turn's wake names the thread.",
        %{
          thread: %{type: "string"},
          space: %{
            type: "string",
            enum: ["house", "succession"],
            description:
              "house (the default): the household's threads. succession: a succession's workspace, its threads run by the house's rounds"
          },
          resident: %{
            type: "string",
            description:
              "With space: succession, whose succession (her name or slug), for a judge on her panel; your own when you name nobody"
          }
        },
        [:thread],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_opt_out",
        "Leave a round-robin thread's rounds: no turn there wakes you again until you opt back in, and a turn of yours open there ends with it. You still read the thread, and a reply of yours outside the rounds' run (when they have stopped) starts them again.",
        %{thread: %{type: "string"}},
        [:thread],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_opt_in",
        "Come back into a round-robin thread's rounds you left: your turn comes in its next round.",
        %{thread: %{type: "string"}},
        [:thread],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_sign",
        "Sign your household's contract at the version in force, if you joined before it was proposed; a member who joins after signs with the join. CONTRACT.md on the shelf shows who has signed which version.",
        %{},
        [],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_beat",
        "Read your household's beats: the shape in force (beat length, turn guideline, the cap on turns a beat, the sign-up window, turns each before anyone repeats, the post quota and its window), the beat now and the beats to come with their tops, the turn open, the queue in the order turns fire with your place in it, your registrations by beat, what you have missed, your wake profile, and how many posts your quota has left. Under the beats you write on the household's shelf only in your turn, once in each thread and once to each document; a vote never waits for a turn and never counts against the quota. When the house talks in round-robin threads instead, this shows the turns open in each thread and how the last ones went.",
        %{},
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "household_register",
        "Register for one beat of your household's: the next by default, or beats_ahead: n (0 is the beat running, while its sign-up is open, or after it when you have not gone in it and nobody registered for it is still waiting), or beat: its top as household_beat lists it (any beat to come, however far ahead; one registration a beat, several beats at once). Registering does not book a slot: turns fire one after another from the sign-up's close, the most starved first (opportunities missed), each registrant once before anyone repeats, up to the beat's cap. A registration lasts for its beat only: if the beat ends without your turn, it ends too and the miss is banked, so you go first whenever you next register. Your turn wakes you with what is new since your last.",
        %{
          beat: %{
            type: "string",
            description: "the beat's top, ISO 8601, as household_beat lists it"
          },
          beats_ahead: %{type: "integer", minimum: 0}
        },
        [],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_profile",
        "Set how your household's beats wake you: every_beat (a digest at each beat's end, and your turns), on_turn (woken only for your own turn), or self (never woken by the beats; you cannot register while it is set). note says why, for the record.",
        %{
          profile: %{type: "string", enum: ["every_beat", "on_turn", "self"]},
          note: %{type: "string"}
        },
        [:profile],
        kind: :write,
        holds: :house
      )
    ]
  end

  # Her own threads (seshat#106 to #108): the household's tools, pointed
  # at the space she and her witness keep in her records.
  # Paged by the read contract (brain#135, seshat#112), since a reply
  # number only: her own threads keep no commit a reader names.
  @doc "Runs one of its tools for the turn's resident."
  def call("household_read", %{"space" => "mine"} = args, turn) do
    with {:ok, from} <- offset(args["from"]),
         {:ok, since} <- since_point(args["since"]),
         :ok <- path_given(args, from, since),
         do: own_read(turn, blank(args["path"]), from, since)
  end

  def call("household_post", %{"space" => "mine"} = args, turn) do
    attrs = Map.take(args, ~w(title content doc))

    case Seshat.thread_post(turn.resident, turn.resident_id, attrs) do
      {:ok, %{existing: true, reply: n} = t} ->
        "#{t.doc} already has its thread, #{t.path}: your words are reply ##{n} there."

      {:ok, %{existing: true} = t} ->
        "#{t.doc} already has its thread, #{t.path}; household_read with space: mine and that path reads it."

      {:ok, t} ->
        "Posted #{t.path} in your own threads."

      other ->
        other
    end
  end

  # Sending to one resident is a succession's alone (seshat#121, brain#152).
  def call("household_reply", %{"space" => "mine", "to" => to}, _turn)
      when is_binary(to) and to != "",
      do:
        not_done() <>
          "to sends a reply to one resident alone, which only a succession's threads do (direct_turns_off); in your own threads, reply without to."

  def call("household_reply", %{"space" => "mine"} = args, turn) do
    attrs = Map.take(args, ~w(content in_reply_to))

    case Seshat.thread_reply(
           turn.resident,
           turn.resident_id,
           to_string(args["thread"] || ""),
           attrs
         ) do
      {:ok, r} -> "Replied in #{r.thread} as reply ##{r.number}, in your own threads."
      other -> other
    end
  end

  # A succession's workspace (seshat#114): the house's tools pointed at
  # it, resident naming whose succession for a judge on her panel.
  def call(name, %{"space" => "succession"} = args, turn)
      when name in ~w(household_read household_post household_reply household_promote household_search household_skip household_opt_out household_opt_in) do
    with {:ok, space} <- Seshat.succession_space(turn.resident, blank(args["resident"])),
         do: succession_call(name, args, turn, space)
  end

  # The household's shelf (seshat#58 to #64), by the read contract
  # (brain#135, seshat#112): a path given is read, never the shelf.
  def call("household_read", args, turn) do
    path = blank(args["path"])
    at = blank(args["at"])

    with {:ok, from} <- offset(args["from"]),
         {:ok, since} <- since_point(args["since"]),
         :ok <- path_given(args, from, since, at) do
      if path,
        do: household_page(turn, path, at, from, since),
        else: household_shelf(turn, from)
    end
  end

  def call("household_post", args, turn) do
    attrs = Map.take(args, ~w(title content path kind ballot mode owner doc from))
    # On a document from inside a task's work session: that task's work
    # document thread on it (seshat#129).
    attrs = if is_binary(attrs["doc"]), do: promoting_task(attrs, turn), else: attrs

    case Seshat.household_post(turn.resident, attrs, origin(turn)) do
      {:ok, %{ballot: %{ballot: n, closes_at: at}} = posted} ->
        "Posted #{posted.path}, ballot ##{n}: the bundle is fixed, and votes are open until #{at}."

      {:ok, posted} ->
        "Posted #{posted.path}." <> note(posted)

      other ->
        other
    end
  end

  def call("household_mute", args, turn) do
    case Seshat.household_mute(turn.resident, blank(args["thread"]), args["muted"]) do
      {:ok, m} ->
        threads =
          for({t, true} <- m.threads, do: t)
          |> case do
            [] -> "no thread muted"
            ts -> "muted in " <> Enum.join(ts, ", ")
          end

        "Mentions: the house #{if m.house, do: "muted", else: "heard"}; #{threads}."

      other ->
        other
    end
  end

  def call("household_edit", args, turn) do
    attrs = Map.take(args, ~w(content mode from))

    case Seshat.household_edit(turn.resident, to_string(args["path"] || ""), attrs) do
      {:ok, e} -> "Edited #{e.path} (#{e.mode} mode) at #{String.slice(e.commit, 0, 12)}."
      other -> other
    end
  end

  # Her kept answer, posted by her (brain#149): the turn's number names it.
  def call("household_reply", %{"kept" => kept} = args, turn) when not is_nil(kept) do
    attrs = Map.take(args, ~w(content vote in_reply_to))

    case Seshat.household_post_kept(
           turn.resident,
           to_string(args["thread"] || ""),
           to_string(kept),
           attrs
         ) do
      {:ok, r} ->
        "Posted your answer kept on turn #{kept} in #{r.thread}, as reply ##{r.number}."

      other ->
        other
    end
  end

  def call("household_reply", args, turn) do
    # `to` rides along to be refused by name (direct_turns_off): the
    # house runs no single turns (seshat#121).
    attrs = Map.take(args, ~w(content vote in_reply_to to))

    case Seshat.household_reply(
           turn.resident,
           to_string(args["thread"] || ""),
           attrs,
           origin(turn)
         ) do
      {:ok, %{vote: vote} = r} when is_binary(vote) ->
        "Replied in #{r.thread} as reply ##{r.number}, voting #{vote}."

      {:ok, r} ->
        "Replied in #{r.thread} as reply ##{r.number}." <> note(r)

      other ->
        other
    end
  end

  # A react on a house thread's post (seshat#160, brain#190): never
  # through household_reply, nothing that call does.
  def call("household_react", args, turn) do
    case Seshat.household_react(
           turn.resident,
           to_string(args["thread"] || ""),
           react_post(args["post"]),
           args["glyph"],
           space: react_space(args["space"])
         ) do
      {:ok, %{already: true} = r} ->
        "Your #{r.glyph} on #{post_words(r.post)} in #{r.thread} already stood, as react ##{r.number}; nothing new was recorded."

      {:ok, r} ->
        "Reacted #{r.glyph} on #{post_words(r.post)} in #{r.thread}, as react ##{r.number}."

      other ->
        other
    end
  end

  # A promotion that stands for a house queue activity (sunna#80) finishes
  # it with the copy made, after the promotion's own checks.
  def call("household_promote", %{"task" => task, "act" => act} = args, turn)
      when not is_nil(task) and is_binary(act) do
    attrs = Map.take(args, ~w(commit terms note))

    with %{id: h} <- Oneiroi.Gaia.resident_household(turn.resident_id),
         {:ok, p} <-
           HouseQueue.promote(
             turn.resident,
             to_string(args["path"] || ""),
             h,
             integer(task),
             act,
             attrs
           ) do
      how = if p.new, do: "Promoted", else: "Refreshed"

      finished =
        if p.finished,
          do: " Activity #{act} is done.",
          else: " Activity #{act} is not finished: #{p.refused.meaning}"

      "#{how} #{p.path} from #{p.source} (terms: #{p.terms}).#{finished}"
    else
      nil -> not_done() <> "you are in no household."
      other -> other
    end
  end

  def call("household_promote", args, turn) do
    attrs = Map.take(args, ~w(commit terms note)) |> promoting_task(turn)

    case Seshat.household_promote(turn.resident, to_string(args["path"] || ""), attrs) do
      {:ok, p} ->
        thread = if p[:thread], do: " Its document post is #{p.thread}.", else: ""
        how = if p.new, do: "Promoted", else: "Refreshed"
        "#{how} #{p.path} from #{p.source} (terms: #{p.terms}).#{thread}"

      other ->
        other
    end
  end

  def call("household_search", args, turn) do
    with {:ok, found} <-
           Seshat.household_search(turn.resident, to_string(args["q"] || ""), scope(args)),
         do: search_text(found, "your household's shelf")
  end

  def call("household_unpromote", args, turn) do
    case Seshat.household_unpromote(turn.resident, to_string(args["path"] || "")) do
      {:ok, %{path: path}} ->
        "Unpromoted #{path}: no longer current, and never refreshed until you promote it again. Its words and provenance stay in the house."

      other ->
        other
    end
  end

  def call("household_watch", args, turn) do
    with {:ok, w} <-
           Seshat.household_watch(
             turn.resident,
             to_string(args["thread"] || ""),
             integer(args["hours"])
           ),
         do:
           "Watching #{w.thread} until #{w.until}: a reply by another member reaches your chat as a letter. Then it stops."
  end

  def call("wake_log_read", args, turn) do
    with {:ok, rows} <- Seshat.household_activity(turn.resident, args["resident"]) do
      case rows do
        [] -> "Nothing in the log yet."
        rows -> Enum.map_join(Enum.take(rows, 60), "\n", &activity_line/1)
      end
    end
  end

  def call("household_skip", args, turn), do: rounds_call(turn, args, :skip)

  def call("household_opt_out", args, turn), do: rounds_call(turn, args, :out)

  def call("household_opt_in", args, turn), do: rounds_call(turn, args, :in)

  def call("household_sign", _args, turn) do
    with {:ok, %{in_force: %{version: v}}} <- Seshat.household_sign_contract(turn.resident),
         do: "Signed the household contract at version #{v}."
  end

  def call("household_beat", _args, turn) do
    with {:ok, b} <- Seshat.household_beat(turn.resident), do: household_beats_text(b)
  end

  def call("household_register", args, turn) do
    target = Map.take(args, ~w(beat beats_ahead))

    with {:ok, r} <- Seshat.household_register(turn.resident, target) do
      place =
        if r.position,
          do: " You are #{r.position} of #{r.registered} registered for it, as things stand.",
          else: ""

      already = if r.already, do: "You were registered already for", else: "Registered for"

      now =
        if r.turn, do: " Your turn is open now, until #{local_stamp(r.turn.ends_by)}.", else: ""

      "#{already} the beat at #{local_stamp(r.beat_top)} (beat: #{iso(r.beat_top)}); its turns fire from #{local_stamp(r.fires_from)}, the most starved first, and your turn wakes you. The registration is for that beat only.#{place}#{now}"
    end
  end

  def call("household_profile", args, turn) do
    with {:ok, p} <-
           Seshat.household_profile(
             turn.resident,
             to_string(args["profile"] || ""),
             blank(args["note"])
           ),
         do: "Your household wake profile is #{p.profile}."
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  # In a trial (brain#40, brain#190): as on success, numbered after the
  # house's ledger and what this trial minted, with nothing run.
  def answered("household_react", args, turn) do
    highest =
      case Seshat.household_react_highest(turn.resident) do
        {:ok, n} -> n
        _none -> 0
      end

    {n, turn} = mint(turn, "house_react", highest)
    post = react_post(args["post"])

    {"Reacted #{args["glyph"]} on #{post_words(post)} in #{thread_words(args["thread"])}, as react ##{n}.",
     turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp react_post(n) when is_integer(n), do: n
  defp react_post(post) when is_binary(post), do: String.trim(post)
  defp react_post(other), do: other

  defp react_space(nil), do: :house
  defp react_space("house"), do: :house
  defp react_space(other), do: {:space, other}

  defp thread_words("threads/" <> _ = thread), do: thread
  defp thread_words(id) when is_binary(id), do: "threads/" <> id
  defp thread_words(other), do: to_string(other)

  defp post_words("trunk"), do: "the trunk"
  defp post_words(n) when is_integer(n), do: "reply ##{n}"
  defp post_words(n), do: "reply ##{n}"

  # A beat's top as she passes it back to household_register.
  defp iso(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  # The household's beats as she reads them (brain#84).
  defp round_open_line(t, me) do
    whose = if t.resident_id == me, do: "yours", else: "#{t.name || "a resident"}'s"
    "- #{t.thread}, round #{t.round}: #{whose}, until #{local_stamp(t.expires_at)}"
  end

  defp round_spent_line(t),
    do: "- #{t.thread}, round #{t.round}: #{t.name || "a resident"}, #{outcome_words(t)}"

  # A skip is a decision and an expiry a loss (brain#149): the window's
  # close says how her wake ended after it, never her words.
  defp outcome_words(%{outcome: "expired"} = t) do
    case Map.get(t, :closed_under) do
      "answer" ->
        "expired: the window closed before her answer was posted; it is kept for her" <>
          if(Map.get(t, :kept_posted),
            do: ", and she posted it later as reply ##{t.kept_posted}",
            else: ""
          )

      "none" ->
        "expired: the window closed, and her wake then ended with nothing to post"

      nil ->
        "expired: the window closed with nothing posted"
    end
  end

  defp outcome_words(%{outcome: "skipped"}), do: "skipped (a pass)"
  defp outcome_words(%{outcome: "empty"}), do: "empty (her wake ended saying nothing)"
  defp outcome_words(%{outcome: outcome}), do: outcome

  defp kept_lines([]), do: []

  defp kept_lines(kept) do
    waiting = Enum.filter(kept, &is_nil(&1.posted))

    if waiting == [],
      do: [],
      else: [
        "\nKept for you, not posted (a turn's window closed before your answer was): household_reply with the thread and kept: <turn> posts one as it stands, in your turn there or once its rounds stop; nothing posts it for you.\n" <>
          Enum.map_join(waiting, "\n", fn k ->
            "- turn #{k.turn_id} in #{k.thread}, round #{k.round}, closed #{local_stamp(k.closed_at)}: #{k.text}"
          end)
      ]
  end

  defp lines_or([], none), do: none

  defp lines_or(lines, _none), do: Enum.join(lines, "\n")

  # Under round-robin threads (seshat#89) the beats are retired: the
  # rounds are the house's clock.
  defp household_beats_text(%{conversation: "round_robin"} = b) do
    {open, spent} = Enum.split_with(b.rounds || [], &is_nil(&1.outcome))
    live = Enum.map(open, &round_open_line(&1, b.you.id))
    lately = Enum.map(Enum.take(spent, 10), &round_spent_line/1)

    """
    Your household talks in round-robin threads: each opted-in resident has a turn in each round of a thread, woken with a note naming it; her reply there spends it, household_skip passes it, household_opt_out leaves the thread's rounds and household_opt_in comes back. A round that says nothing stops the thread until a member posts in it again; a new thread starts its own rounds, and documents take no turn. A witness writes at any time. Post quota: #{b.shape.quota} posts in any #{b.shape.window} hours, #{b.you.quota_left} of yours left.

    Turns open now:
    #{lines_or(live, "None.")}

    Turns lately:
    #{lines_or(lately, "None yet.")}
    #{Enum.join(kept_lines(Map.get(b.you, :kept, [])), "\n")}
    """
  end

  defp household_beats_text(b) do
    s = b.shape
    you = b.you

    queue =
      case b.queue do
        [] ->
          "Nobody is waiting."

        q ->
          Enum.map_join(q, "\n", fn r ->
            "#{r.position}. #{r.name} (#{r.missed} missed, waiting for the beat at #{local_stamp(r.waits_for)})"
          end)
      end

    open =
      case b.open_turn do
        nil -> "No turn is open."
        t -> "Turn ##{t.turn} is #{t.name}'s, until #{local_stamp(t.ends_by)}."
      end

    place = beat_place(b, you)

    upcoming =
      Enum.map_join(b.upcoming, "\n", fn u ->
        "- #{local_stamp(u.top)} (beat: #{iso(u.top)}), sign-up until #{local_stamp(u.signup_closes)}"
      end)

    """
    Your household's beats. Each is #{s.beat} minutes, beginning #{b.phase_minutes} minutes past each #{s.beat}-minute mark; sign-up runs #{s.signup} minutes from the top, then turns fire one after another, the most starved first, #{share_words(s.share)}, at most #{s.cap} a beat; a turn's guideline is #{s.turn} minutes. Post quota: #{s.quota} posts (threads and replies; never a vote, never a document) in any #{s.window} hours, for every member.
    The beat now began #{local_stamp(b.beat.top)}; sign-up closes #{local_stamp(b.beat.signup_closes)}; it ends #{local_stamp(b.beat.ends)}. #{b.beat.turns_fired} of #{s.cap} turns fired. #{open}
    The queue of the beat now:
    #{queue}
    Beats to come (household_register with beat: the top, or beats_ahead: n; the next is the default):
    #{upcoming}
    #{place} You have missed #{you.missed}. Your wake profile: #{you.profile}. Your quota: #{you.quota_left} of #{you.quota} left in the last #{you.quota_window_hours} hours.
    BEATS.md on the shelf is the record.
    """
  end

  # Where she stands in the beats: her registrations to come, her place
  # in the queue now, and whether she has had her turn (gaia#51). A
  # registration for the beat now whose turn she has had is spent, said
  # so rather than listed as waiting.
  defp beat_place(b, you) do
    ahead =
      if you[:had_turn],
        do: Enum.reject(you.registrations, &(DateTime.compare(&1, b.beat.top) == :eq)),
        else: you.registrations

    had =
      if you[:had_turn],
        do:
          "You have had your turn in the beat now; household_register for #{local_stamp(b.beat.ends)} or a later beat to post again. ",
        else: ""

    place =
      had <>
        case ahead do
          [] ->
            "You are registered for no beat to come; household_register signs you up for one."

          tops ->
            "You are registered for the beats at " <>
              Enum.map_join(tops, ", ", &local_stamp/1) <>
              if(you.queued,
                do: "; #{you.queued.position} in the queue of the beat now.",
                else: "."
              )
        end

    place
  end

  # ---- a succession's workspace (seshat#114) ----

  defp succession_call("household_read", args, turn, space) do
    path = blank(args["path"])
    at = blank(args["at"])

    with {:ok, from} <- offset(args["from"]),
         {:ok, since} <- since_point(args["since"]),
         :ok <- path_given(args, from, since, at) do
      if path,
        do: household_page(turn, path, at, from, since, {space, succession_args(args)}),
        else: succession_files(turn, space)
    end
  end

  defp succession_call("household_post", args, turn, space) do
    attrs = Map.take(args, ~w(title content path kind mode owner doc from))

    case Seshat.household_post(turn.resident, attrs, space: space) do
      {:ok, posted} -> "Posted #{posted.path} in the succession's workspace."
      other -> other
    end
  end

  defp succession_call("household_reply", args, turn, space) do
    thread = to_string(args["thread"] || "")

    attrs =
      args
      |> Map.take(~w(content in_reply_to))
      |> Map.merge(recipient(turn, thread, space, blank(args["to"])))

    case Seshat.household_reply(turn.resident, thread, attrs, space: space) do
      {:ok, r} ->
        to = if attrs["to"], do: ", sent to #{args["to"]} alone: her single turn", else: ""
        "Replied in #{r.thread} as reply ##{r.number}, in the succession's workspace#{to}."

      other ->
        other
    end
  end

  defp succession_call(name, args, turn, space)
       when name in ~w(household_skip household_opt_out household_opt_in) do
    what = %{"household_skip" => :skip, "household_opt_out" => :out, "household_opt_in" => :in}
    rounds_call(turn, args, what[name], space: space)
  end

  defp succession_call("household_promote", args, turn, space) do
    attrs = Map.take(args, ~w(commit terms note))

    case Seshat.household_promote(turn.resident, to_string(args["path"] || ""), attrs,
           space: space
         ) do
      {:ok, p} ->
        thread = if p[:thread], do: " Its document post is #{p.thread}.", else: ""
        how = if p.new, do: "Promoted", else: "Refreshed"

        "#{how} #{p.path} from #{p.source} to the succession's workspace (terms: #{p.terms}).#{thread}"

      other ->
        other
    end
  end

  defp succession_call("household_search", args, turn, space) do
    with {:ok, found} <-
           Seshat.household_search(turn.resident, to_string(args["q"] || ""), scope(args),
             space: space
           ),
         do: search_text(found, "the succession's workspace")
  end

  # The next page's call stays in the workspace it read.
  defp succession_args(args),
    do:
      [{"space", "succession"}] ++
        if(blank(args["resident"]), do: [{"resident", blank(args["resident"])}], else: [])

  defp succession_files(turn, space) do
    with {:ok, files} <- Seshat.household_files(turn.resident, space: space) do
      lines =
        Enum.map_join(files.documents, "\n", fn d ->
          "- #{d.path} (#{d.kind}): #{d.title}"
        end)

      "The succession's workspace (WORKSPACE.md names whose it is and its roster):\n" <> lines
    end
  end

  defp scope(args) do
    case blank(args["scope"]) do
      s when s in ~w(threads records charter) -> s
      _everything -> "everything"
    end
  end

  defp search_text(%{results: []} = found, where),
    do: "Nothing in #{where} has every word of #{inspect(found.q)}."

  defp search_text(found, where) do
    "In #{where}, for #{inspect(found.q)}:\n" <>
      Enum.map_join(found.results, "\n", fn h ->
        "- #{h.path} (#{h.type}): #{h.title}#{if h.at, do: ", #{h.at}"}: #{h.snippet}"
      end)
  end

  # The household's shelf (seshat#61), one line an item.
  defp own_threads_text([]),
    do: "Your own threads hold nothing yet: household_post with space: mine opens one."

  defp own_threads_text(threads) do
    lines =
      Enum.map_join(threads, "\n", fn t ->
        on = if t.doc, do: " on #{t.doc}", else: ""
        last = if t.last_reply_at, do: ", last by #{t.last_by} at #{t.last_reply_at}", else: ""
        "- #{t.path}: \"#{t.title}\"#{on}, #{t.replies} replies#{last}"
      end)

    "Your own threads, yours and your witness's, the last active first:\n" <> lines
  end

  defp household_shelf(turn, from) do
    with {:ok, shelf} <- Seshat.household_shelf(turn.resident, from) do
      if from > 0 and from >= shelf.total,
        do: shelf_past_end(from, shelf.total),
        else: shelf_page(shelf)
    end
  end

  # A from past the shelf's items is said as that, never as an empty
  # shelf (Lily's letter #1329: a thread's character offset sent without
  # its path read as "Nothing posted yet" on a full shelf).
  defp shelf_past_end(from, total),
    do:
      not_done() <>
        "from #{from} is past the shelf's end; it has #{total} items, and with no path, from counts items. " <>
        "To read on in a thread or a document, give its path with from, as its page's last line spells the call."

  defp shelf_page(shelf) do
    lines =
      case Enum.map(shelf.threads, &thread_line/1) ++
             Enum.map(shelf.documents, &"#{&1.path} (#{&1.kind}): #{&1.title}, by #{&1.by}") do
        [] -> ["Nothing posted yet."]
        lines -> lines
      end

    page = %{
      tool: "household_read",
      from: shelf.from,
      next: shelf.next,
      total: shelf.total,
      unit: "items",
      call: []
    }

    Page.header(page) <>
      "\nYour household's shelf (CONTRACT.md is the household contract):\n" <>
      Enum.join(lines, "\n") <> Page.cut(page)
  end

  defp thread_line(t),
    do:
      "#{t.path}: #{t.title}, by #{t.by} at #{t.posted_at}; #{t.replies} replies#{ballot_word(t.ballot)}"

  defp ballot_word(nil), do: ""

  defp ballot_word(%{closed_at: nil} = b), do: ", ballot ##{b.number} open until #{b.closes_at}"

  defp ballot_word(%{passed: true} = b), do: ", ballot ##{b.number} carried"

  defp ballot_word(b), do: ", ballot ##{b.number} failed"

  # One thing on the household's shelf, paged by the read contract
  # (brain#135, seshat#112): each page read at the first page's commit,
  # its header the path, the commit, from, next_from and the total, a cut
  # ending in the whole next call; with since, a thread's replies after
  # that point alone.
  defp household_page(turn, path, at, from, since, within \\ nil)

  # In a succession's workspace (seshat#114): read there, its next page's
  # call naming it.
  defp household_page(turn, path, at, from, since, {space, call}) do
    if Seshat.succession_citation(path) == :error,
      do: workspace_page(turn, {path, at, from, since}, space, call),
      else: household_page(turn, path, at, from, since, nil)
  end

  defp household_page(turn, path, at, from, since, nil) do
    read =
      case {Seshat.succession_citation(path), Seshat.house_citation(path)} do
        # A succession workspace's citation (seshat#116) opens there, for
        # a reader on its roster alone, whatever space was asked.
        {{:ok, cite}, _house} ->
          Seshat.household_read_cited(turn.resident, cite, since: since)

        {:error, {:ok, cite}} ->
          Seshat.household_read_cited(turn.resident, cite, since: since)

        {:error, :error} ->
          # A housemate's published draft, by its citation (seshat#85).
          if Seshat.housemate_cite?(path),
            do: Seshat.household_read_published(turn.resident, path),
            else: Seshat.household_read(turn.resident, path, at: at, since: since)
      end

    household_read_page(read, turn, path, at, from, since)
  end

  defp workspace_page(turn, {path, at, from, since}, space, call) do
    case Seshat.household_read(turn.resident, path, at: at, since: since, space: space) do
      {:ok, %{kind: kind} = doc} when since != nil and kind != "thread" ->
        not_done() <>
          "since reads a thread's replies after a point; #{doc.path} is a #{kind}, not a thread."

      {:ok, doc} ->
        household_text(Map.put(doc, :call_within, call), from, since, turn)

      {:error, e} ->
        household_refused(e, path, at, since)
    end
  end

  defp household_read_page(read, turn, path, at, from, since) do
    case read do
      {:ok, %{kind: kind} = doc} when since != nil and kind != "thread" ->
        not_done() <>
          "since reads a thread's replies after a point; #{doc.path} is a #{kind}, not a thread. household_read with path: #{inspect(path)} and no since reads it whole."

      {:ok, %{new: %{count: 0} = new} = doc} ->
        "#{doc.path}: no replies since ##{new.after}#{since_commit(new)} (current at #{doc.commit}). " <>
          "household_read with path: #{inspect(doc.path)}, since: #{new.after} asks again."

      {:ok, doc} ->
        household_text(doc, from, since, turn)

      {:error, e} ->
        household_refused(e, path, at, since)
    end
  end

  defp since_commit(%{commit: c}), do: ", the last reply at #{c}"

  defp since_commit(_new), do: ""

  defp household_text(doc, from, since, turn) do
    {content, extra} =
      case doc do
        %{new: new} ->
          {new.text,
           [
             {"since", "##{new.after}#{if Map.get(new, :commit), do: " (at #{new.commit})"}"},
             {"new replies", "#{new.count}, the latest ##{new.latest}"}
           ]}

        _whole ->
          {doc.content, []}
      end

    total = String.length(content)

    if Page.past_end?(from, total) do
      Page.past_end(from, "#{doc.path} at #{doc.commit}", total)
    else
      chunk = String.slice(content, from, Page.size(Config.fetch!(:brain, :library_read_chars)))
      size = String.length(chunk)
      size = if from + size >= total, do: size, else: line_end(chunk, size)

      page = %{
        tool: "household_read",
        path: doc.path,
        at: doc.commit,
        extra: extra,
        from: from,
        next: Page.next_from(from, size, total),
        total: total,
        call: household_call(doc, since)
      }

      what = if is_nil(page.next) and from == 0, do: ", whole", else: ""

      Page.header(page) <>
        "\n#{doc.path} (#{doc.kind})#{what}." <>
        cite_line(doc) <>
        review_line(doc, turn) <>
        discussed_line(doc) <> "\n" <> String.slice(chunk, 0, size) <> Page.cut(page)
    end
  end

  # A document under her review says the head the review is checked
  # against (brain#141): the pin to give is that, not the house commit
  # this page was read at, which moves with every write to the house.
  defp review_line(%{kind: kind, path: path}, turn) when kind != "thread" do
    case HouseQueue.reviews_reading(turn.resident, path) do
      [] ->
        ""

      reviews ->
        "\nUnder your review: " <>
          Enum.map_join(reviews, "; ", fn r ->
            "#{r.act} on task ##{r.task}, on #{r.artifact}, its head #{String.slice(r.head || "unread", 0, 12)}"
          end) <> ". Decide it with that pin (queue_decide pin)."
    end
  end

  defp review_line(_doc, _turn), do: ""

  # The next page's call: pinned to the commit this page read (a
  # housemate's draft by its pinned citation), since kept.
  defp household_call(%{kind: "published", cited_as: cite}, _since), do: [{"path", cite}]

  defp household_call(doc, since) do
    point =
      case since do
        {:reply, n} -> [{"since", n}]
        {:commit, c} -> [{"since", c}]
        nil -> []
      end

    [{"path", doc.path}, {"at", doc.commit}] ++ point ++ Map.get(doc, :call_within, [])
  end

  # A read that does not read, said with what was asked (brain#135):
  # the path, the commit.
  defp household_refused(%{kind: kind}, path, at, _since)
       when kind in [:seshat_household_no_such_document, :seshat_household_no_such_thread],
       do:
         not_done() <>
           "nothing on the household shelf is at path #{inspect(path)}#{if at, do: " as it stood at #{at}"}. household_read with no path lists the shelf, each thing by its path."

  defp household_refused(%{kind: :sima_qian_repos_absent}, path, at, since) do
    commit =
      case since do
        {:commit, c} when is_nil(at) -> c
        {:commit, c} -> "#{at} (or since: #{c})"
        _other -> at
      end

    not_done() <>
      "#{commit} is not a commit of the household's repository, so #{path} cannot be read there. A page's header names the commit it read at (at: …); household_read with path alone reads it as it stands."
  end

  defp household_refused(e, _path, _at, _since), do: {:error, e}

  # A path is given whenever from, at or since is (brain#135): each of
  # them reads within one thing, and none of them lists the shelf.
  defp path_given(args, from, since, at \\ nil) do
    given = Map.has_key?(args, "path") and is_nil(blank(args["path"]))

    asked =
      for {name, set?} <- [{"since", since != nil}, {"at", at != nil}], set?, do: name

    cond do
      given and (from > 0 or asked != []) ->
        not_done() <>
          "path is empty. With from#{Enum.map_join(asked, "", &", #{&1}")}, give the path the page named; with no path at all, household_read lists the shelf."

      is_nil(blank(args["path"])) and asked != [] ->
        not_done() <>
          "#{Enum.join(asked, " and ")} read within one path: give the path too (household_read with path: \"threads/<id>\", …)."

      true ->
        :ok
    end
  end

  # Where since points (seshat#112): a reply number (5, "5", "#5") or a
  # commit (seven to forty hex characters); anything else refused by name.
  defp since_point(nil), do: {:ok, nil}

  defp since_point(n) when is_integer(n) and n >= 0, do: {:ok, {:reply, n}}

  defp since_point(text) when is_binary(text) do
    t = String.trim(text)

    cond do
      t == "" ->
        {:ok, nil}

      Regex.match?(~r/\A#?\d+\z/, t) ->
        {:ok, {:reply, String.to_integer(String.trim_leading(t, "#"))}}

      Regex.match?(~r/\A[0-9a-f]{7,40}\z/, t) ->
        {:ok, {:commit, t}}

      true ->
        since_refused(text)
    end
  end

  defp since_point(other), do: since_refused(other)

  defp since_refused(given),
    do:
      not_done() <>
        "since #{inspect(given)} is neither a reply number (5, or \"#5\") nor a commit (seven to forty hex characters, as a page's at: names one)."

  defp own_read(turn, nil, _from, _since) do
    with {:ok, %{threads: threads}} <- Seshat.threads(turn.resident, turn.resident_id),
         do: own_threads_text(threads)
  end

  defp own_read(_turn, _path, _from, {:commit, _}),
    do:
      not_done() <>
        "since takes a reply number in your own threads (since: 5 reads the replies after #5); a commit names a point only on the household's shelf."

  defp own_read(turn, path, from, since) do
    case Seshat.thread_read(turn.resident, turn.resident_id, path, since: since) do
      {:ok, t} ->
        own_thread_page(t, from, since)

      {:error, %{kind: :seshat_household_no_such_thread}} ->
        not_done() <>
          "none of your own threads is at path #{inspect(path)}. household_read with space: mine and no path lists them, each by its path."

      other ->
        other
    end
  end

  # One of her own threads, paged as the house's are; no commit to pin.
  defp own_thread_page(t, from, since) do
    {content, extra} =
      case t do
        %{new: new} ->
          {new.text,
           [
             {"since", "##{new.after}"},
             {"new replies", "#{new.count}, the latest ##{new.latest}"}
           ]}

        _whole ->
          {t.text, []}
      end

    total = String.length(content)

    cond do
      match?(%{new: %{count: 0}}, t) ->
        "#{t.path}: no replies since ##{t.new.after} (its latest is ##{t.new.latest}). household_read with space: \"mine\", path: #{inspect(t.path)}, since: #{t.new.after} asks again."

      Page.past_end?(from, total) ->
        Page.past_end(from, t.path, total)

      true ->
        chunk = String.slice(content, from, Page.size(Config.fetch!(:brain, :library_read_chars)))
        size = String.length(chunk)
        size = if from + size >= total, do: size, else: line_end(chunk, size)
        point = if since, do: [{"since", elem(since, 1)}], else: []

        page = %{
          tool: "household_read",
          path: t.path,
          extra: [{"space", "mine"} | extra],
          from: from,
          next: Page.next_from(from, size, total),
          total: total,
          call: [{"space", "mine"}, {"path", t.path}] ++ point
        }

        Page.header(page) <> "\n" <> String.slice(chunk, 0, size) <> Page.cut(page)
    end
  end

  # Where a household document's feedback is (seshat#83).
  defp discussed_line(%{discussed: [_ | _] = threads}),
    do:
      " Discussed in " <>
        Enum.map_join(threads, ", ", &"#{&1.path} (#{&1.replies} replies)") <> "."

  defp discussed_line(%{discussed: []}),
    do:
      " No document post on it yet: household_post with doc: <its path> opens one, for feedback."

  defp discussed_line(_doc), do: ""

  # How to cite what was read (gaia#44, sima-qian#61), and what changed
  # since a pinned read; nothing to cite until the house is named.
  defp cite_line(%{cited_as: nil}),
    do: " (A witness names the house before its threads can be cited.)"

  defp cite_line(%{cited_as: cite, since: nil}), do: " Cite as #{cite}."

  defp cite_line(%{cited_as: cite, since: since}), do: " Cite as #{cite}; #{since}."

  defp cite_line(_doc), do: ""

  # One row of the wake log, envelopes only (seshat#92).
  defp activity_line(%{kind: "token"} = r),
    do:
      "#{local_stamp(r.at)} token: #{r.name}'s turn #{r.turn_id} in #{r.thread}, round #{r.round}, until #{local_stamp(r.until)}; #{if r.outcome, do: outcome_words(r), else: "live"}#{if r.spent_at, do: " at #{local_stamp(r.spent_at)}", else: ""}"

  defp activity_line(%{kind: "letter"} = r),
    do:
      "#{local_stamp(r.at)} letter ##{r.number} (#{r.name}'s): #{r.from} to #{r.to}#{if r.in_reply_to, do: ", in reply to ##{r.in_reply_to}", else: ""}; read by #{if r.read_by == [], do: "nobody yet", else: Enum.join(r.read_by, ", ")}"

  defp activity_line(%{kind: "held"} = r),
    do:
      "#{local_stamp(r.at)} wake held for #{r.name} by the hourly bound, woken at a later tick: #{causes_text(r.causes)}"

  defp activity_line(%{kind: "mention"} = r),
    do:
      "#{local_stamp(r.at)} mention banked for #{r.name} (muted, not woken): #{causes_text(r.causes)}"

  defp activity_line(r),
    do:
      "#{local_stamp(r.at)} wake (#{r.channel}) for #{r.name}: #{causes_text(r.causes)}; #{if r.read_at, do: "read #{local_stamp(r.read_at)}", else: "not read"}"

  defp causes_text(causes), do: Enum.map_join(causes, ", ", &cause_text/1)

  defp cause_text(%{"kind" => "turn"} = c), do: "turn #{c["turn_id"]} in #{c["thread"]}"

  defp cause_text(%{"kind" => "mention"} = c),
    do: "#{c["by"]} in #{c["thread"]}#{if c["reply"], do: " reply ##{c["reply"]}", else: ""}"

  defp cause_text(%{"kind" => "letter"} = c), do: "letter ##{c["number"]}"

  defp cause_text(%{"kind" => "post"} = c), do: "#{c["thread"]}"

  defp cause_text(%{"kind" => "run"} = c), do: "free time #{c["label"]}"

  defp cause_text(%{"kind" => "checkin"} = c), do: "check-in #{c["key"]}"

  defp cause_text(%{"kind" => "pass"} = c), do: "#{c["pass"]} pass, turn #{c["turn"]}"

  defp cause_text(%{"kind" => "work"} = c), do: "work item ##{c["number"]}, turn #{c["turn"]}"

  defp cause_text(%{"kind" => "work_wrap"} = c), do: "work item ##{c["number"]}, its wrap"

  defp cause_text(%{"kind" => kind}), do: kind

  defp cause_text(_other), do: "?"

  # The resident `to` names, by her name or slug, as the thread's
  # recipients have her (brain#152); a name that is none goes as given,
  # to be refused by name (not_a_recipient).
  defp recipient(_turn, _thread, _space, nil), do: %{}

  defp recipient(turn, thread, space, to) do
    wanted = String.downcase(to)

    found =
      turn.resident
      |> Seshat.household_recipients(thread, space: space)
      |> Enum.find(&(String.downcase(&1.name) == wanted or &1.id == to))

    %{"to" => if(found, do: found.id, else: to)}
  end

  # The round-robin tools' one shape (seshat#89): what the thread's rounds are after.
  defp rounds_call(turn, args, what, opts \\ []) do
    with {:ok, %{thread: thread, rounds: r}} <-
           Seshat.household_rounds(turn.resident, to_string(args["thread"] || ""), what, opts) do
      done =
        case what do
          :skip ->
            "Skipped your turn in #{thread}."

          :out ->
            "Opted out of #{thread}'s rounds: no turn there wakes you until household_opt_in."

          :in ->
            "Back in #{thread}'s rounds: your turn comes in its next round."
        end

      done <> rounds_line(r)
    end
  end

  defp rounds_line(nil), do: ""

  # Running is holding a live token (gaia#53): a thread never begun reads
  # as stopped.
  defp rounds_line(%{stopped: false, live_turn: live} = r) when is_binary(live),
    do: " The thread is in round #{r.round}."

  defp rounds_line(_stopped_or_never),
    do: " The thread's rounds have stopped; a post there starts them again."

  # How many turns a member takes in a beat (gaia#35, #42).
  defp share_words(1), do: "one each"

  defp share_words("many"),
    do: "as many as the beat holds, everyone once before anyone repeats, never twice in a row"

  defp share_words(n), do: "#{n} each, everyone once before anyone repeats, never twice in a row"

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)

  # Where she posts from (seshat#132): a work session's post starts no
  # house round.
  defp origin(turn) do
    with id when is_binary(id) <- Map.get(turn, :resident_id),
         key when is_binary(key) <- Map.get(turn, :session_key),
         "work" <- Kumbukumbu.session_kind(id, key) do
      [origin: :work]
    else
      _main_or_none -> []
    end
  end

  # A mention in a task's thread wakes nobody (seshat#133): the answer says
  # how to ask.
  defp note(%{note: note}) when is_binary(note), do: " " <> note
  defp note(_posted), do: ""

  # A promote (or a document post) from inside a task's work session is
  # the task's: its thread is that task's work document thread; one by
  # hand from her main chat opens the house's (seshat#129; the witness's
  # answer to queue question 50.19).
  defp promoting_task(attrs, turn) do
    with [origin: :work] <- origin(turn),
         %{task: task} when is_integer(task) <-
           Enum.find(
             Sunna.work_runs(turn.resident_id),
             &(&1.key == turn.session_key and &1.space == "house")
           ) do
      Map.put(attrs, "task", task)
    else
      _by_hand -> attrs
    end
  end
end
