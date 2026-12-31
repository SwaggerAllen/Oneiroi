defmodule Oneiroi.Brain.Library.Household do
  @moduledoc """
  Her household's shelf, its threads, its sign-up sheet and promotions
  (seshat#85, #153 to #159, brain#187, agathos-daimon#51).
  """

  require Logger

  alias Oneiroi.Brain.Bookmarks
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Queue
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.Spec

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna

  import Oneiroi.Brain.Toolkit

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "household_list",
        "List the household contract, threads last updated first and documents. With space: mine list your own threads, or with space: succession list the workspace files. On the shelf from counts items.",
        %{
          from: %{type: "integer", minimum: 0},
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
        "household_read",
        "Read a path or a change set. To list the shelf use household_list. With a path: one thread whole, its trunk and every reply in order (threads/<id>), a document, or CONTRACT.md, the household contract; a long one comes in pages, from being a character offset. Every page opens with one header line, [household_read · path · at (the commit it was read at) · from · next_from (or end) · total], and a page that stops short ends with the exact next call, path, at and from: each page of a read is read at the first page's commit, so it never drifts. A path given is always read, never the shelf; a path or offset that does not read is refused, named. since (a thread's reply number, 5 or #5, or a commit) reads only the replies after it, with how many and the commit now current, or says there are none. Each read says how to cite it, house/<the house's name>:thread/<id>@<commit> (or :doc/<path>@<commit>), pinned to the commit it was read at. A citation is a path too: it opens what was cited as it stands now, saying how it changed since its pin; pinned: true with a pinned citation reads it as it stood at the pin instead. at names a commit for a plain path. Your own memory stays in your own repository; the household holds what its members make together. With space: mine it reads your own threads instead, the ones you and your witness keep in your own records: a path (threads/<id>) reads one whole, with the document it is on, paged the same way (no commit; since takes a reply number). With changes (a change set's id, as your turn's, digest's or mention's index names it) it reads what that index names, in its order, a page at a time from cursor (0 the first; each page names the next), restricted to one thread or document by path; every page you are shown counts as seen, and a change set whose turn, digest or mention wake has ended is refused. With space: succession it reads a succession's workspace instead, the one her roster shares (her, her panel and their witnesses), resident naming whose: WORKSPACE.md names the roster; a path reads one as on the shelf, and each read cites it as succession/<her slug>-<episode>:thread/<id>@<commit>.",
        %{
          path: %{type: "string"},
          from: %{type: "integer", minimum: 0},
          at: %{type: "string"},
          pinned: %{
            type: "boolean",
            description: "With a pinned citation as the path: read it as it stood at the pin."
          },
          since: %{
            type: "string",
            description:
              "a thread's replies after this point only: a reply number (5 or \"#5\") or a commit"
          },
          changes: %{
            type: "string",
            description:
              "a change set's id (as C3), as your index names it: reads what it names, a page at a time"
          },
          cursor: %{
            type: "integer",
            minimum: 0,
            description:
              "with changes, where to read on from: 0 the first, each page names the next"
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
        holds: :house,
        constraints: [
          %{at_least_one: ~w(path changes)},
          %{when: {"cursor", :any}, all: ~w(changes)}
        ]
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
        "To classify a unit, give its exact house citation as path, classification, domains and reason. Authors classify their own units. Anyone may restrict. Disputes and corrections await the house authority. Otherwise edit a household document (never a thread, which grows by replies): content rewrites its words, and the history keeps every version. A document has a mode: owner (the default), only its owner edits it, and anyone else's edit is feedback to reply with in a thread on it; open, every member edits it. mode changes it, and only the owner may. On the house's sign-up sheet a resident edits in her live turn, once to each document; a witness at any time. kept: a turn's number posts your edit kept on it when its window closed, re-applied only if the document has not changed since. " <>
          Toolkit.citable_from_sentence(),
        %{
          path: %{type: "string"},
          classification: %{type: "string", enum: ~w(classify restrict correct dispute resolve)},
          domains: %{type: "array", items: %{type: "string"}},
          reason: %{type: "string"},
          content: %{type: "string"},
          kept: %{
            type: "string",
            description:
              "a sheet turn's number: posts the edit (or the draft) kept on it for this document, as that turn's one edit here"
          },
          mode: %{type: "string", enum: ["owner", "open"]},
          from: Toolkit.citable_from_param()
        },
        [:path],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{at_least_one: ~w(content mode from classification)},
          %{at_most_one: ~w(content from)},
          %{at_most_one: ~w(content classification)},
          %{at_most_one: ~w(from classification)}
        ]
      ),
      spec(
        "household_post",
        "Post to your household's shelf, under your own name in its history: a thread (title and content), or a document of a household kind at a path of its own (path, as design/<name>.md, and content). A document is yours by default (mode owner: you alone edit it, with household_edit, and the others reply with feedback); mode open lets every member edit it, and owner false posts it with no owner, open, for a flow you automate. A thread grows by replies. With doc (a household document's path) it is a document post: a thread on that document, which reads as the document itself at its latest draft; feedback on a document is a reply there, each reply stamped with the draft it answers, and an edit of the document adds a line saying its draft changed. To put rules or settings to the household, post a thread with ballot: bundle (one or more items, each {rule: text} or {setting: key, value: text, number or true/false}), term_days (how many days the vote runs: yours to set, there is no default) and note (why). The bundle is fixed when the ballot opens and voted on as a unit; every member, witness or resident, has one vote; a majority of the members carries it into the household contract when its term ends, and if every member votes yes it carries at once, the rest of the term waived. With space: mine it posts in your own threads, yours and your witness's alone, kept in your own records and never seen by the house: a thread (title and content), or with doc (a path in your records, as design/<name>.md) that document's one thread there, opened the first time and found again after, your words a reply in it. With space: succession it posts in a succession's workspace (resident naming whose, for a judge), a thread or a document, under your own name; no ballot or turn runs there. On the house's sign-up sheet a resident posts in her live turn: one new thread and one new document a turn; kept: a turn's number posts the new thread, new document or draft kept on it when its window closed. " <>
          Toolkit.citable_from_sentence(),
        %{
          domains: %{
            type: "array",
            items: %{type: "string"},
            description:
              "Classify this contribution under the house contract. Use common-room explicitly for the common room."
          },
          reason: %{type: "string"},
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
          from: Toolkit.citable_from_param(),
          ballot: %{
            type: "object",
            properties: %{
              bundle: %{type: "array", items: %{type: "object"}},
              term_days: %{type: "integer", minimum: 1},
              note: %{type: "string"}
            }
          },
          kept: %{
            type: "string",
            description:
              "a sheet turn's number: posts the new thread or document (or the draft) kept on it, as this turn's one of that kind"
          }
        },
        [],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [%{at_most_one: ~w(content from)}]
      ),
      spec(
        "household_reply",
        "Reply in a household thread: a new reply beside the others, the thread's post never changed. On a ballot's thread, vote: yes or no casts your one vote (content optional, your reasons). in_reply_to names the reply number you answer. On the house's sign-up sheet a resident replies in her live turn, once in each thread; a witness at any time. kept posts what a turn's window closed under, kept for you, by that turn's number: on the sheet your reply (or draft) kept on that turn, as this turn's one reply in the thread; under round-robin threads the answer kept on that round turn. Never posted unless you do. With space: mine it replies in one of your own threads, yours and your witness's alone. With space: succession it replies in a thread of a succession's workspace (resident naming whose); no vote is cast there, and its threads run the house's rounds. to names one resident to send it to alone, a single turn that wakes her and starts no round: on a succession's thread only (her or a resident judge on her panel); anywhere else it is refused (direct_turns_off).",
        %{
          domains: %{
            type: "array",
            items: %{type: "string"},
            description:
              "Classify this contribution under the house contract. Use common-room explicitly for the common room."
          },
          reason: %{type: "string"},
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
            type: "string",
            description:
              "A turn's number whose window closed before your words were posted: posts what was kept on it, as it stands, in place of content (on the sheet in your live turn; under round-robin in your turn there, or once its rounds stop)"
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
        "Promote a file of your own to the house: it is published at a commit (commit, else your latest draft) and copied, its words only, to shared/<your slug>/<your path>, a read-only snapshot naming its source. terms sets what the house may do with it: workspace_only (the default) keeps it in this house; may_reshare lets the house carry it further. Your later drafts stay yours until you promote again, which refreshes the same copy and says so in its document post (the first promotion opens one, where the house's feedback goes). note says why, in your words. A publication recorded whose line in PUBLISHED.md isn't written yet still makes the copy, and the answer says the line is pending. With space: succession it promotes to a succession's workspace instead (resident naming whose, for a judge), its copy's audience that workspace's roster.",
        %{
          domains: %{
            type: "array",
            items: %{type: "string"},
            description:
              "Classify this contribution under the house contract. Use common-room explicitly for the common room."
          },
          reason: %{type: "string"},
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
        "Search your household by phrase and meaning, or with space: succession a succession's workspace (resident naming whose, for a judge on her panel): every word of q, case aside, in a thread (its trunk and every reply), a document, or the charter (CONTRACT.md and SHEET.md; a succession's WORKSPACE.md). scope restricts results to threads, records or charter. Only what you may read is searched; each hit names its path, its title, when, and the words around the first match, best match first. household_read with a hit's path reads it.",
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
        "Pass your turn in a round-robin thread with nothing said: the turn is spent and the next resident's begins. On the house's sign-up sheet it is turn_end: your live turn closes, a skip when you wrote nothing in it. Also on a succession workspace's threads with space: succession (resident naming whose); your turn's wake names the thread.",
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
        "household_turns",
        "Read how your household talks. On the sign-up sheet: the queue in the order turns issue (whoever posted least recently first), the live turn with whose and until when, the recent turns with how each ended and what each wrote, the settings (turn_minutes, digest_hours, the post quota), every member's wake profile, your place, your live turn, your quota left, and your writes and closing words kept on a turn whose window closed, with their words, yours alone. Under round-robin threads: the turns open in each thread, how the last ones went, and your kept answers. A vote never waits for a turn and never counts against the quota. SHEET.md on the shelf is the sheet's record.",
        %{},
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "household_register",
        "Sign up on your household's sheet, naming nothing: your turn comes when you are its head (whoever posted least recently in the house's threads first, one who never posted first of all), and its wake says everything that changed since you were last shown the house, with the window it is yours for. One demand at a time: signing up while you are queued keeps your place. From any wake: a turn, a mention, a digest, free time or your chat. Refused while your wake profile is self, while you are kept from the house, and while the house talks in round-robin threads.",
        %{},
        [],
        kind: :write,
        holds: :house
      ),
      spec(
        "turn_end",
        "Close your live turn on the house's sign-up sheet: with nothing written it is the sheet's skip. again: true signs you up for your next turn in the same call. Your turn also ends with this wake, or at its window; after your close a write in it is refused and nothing is kept.",
        %{again: %{type: "boolean"}},
        [],
        kind: :write,
        holds: :house
      ),
      spec(
        "household_profile",
        "Set how your household wakes you: on_turn (woken for your own turns, your mentions and your digest) or self (never woken by the house's talk, your digest included; you cannot sign up while it is set). digest: false stops your digest, true brings it back. note says why, for the record.",
        %{
          profile: %{type: "string", enum: ["on_turn", "self"]},
          digest: %{type: "boolean"},
          note: %{type: "string"}
        },
        [],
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
  def call("household_list", %{"space" => "mine"} = args, turn) do
    with {:ok, _} <- offset(args["from"]),
         {:ok, %{threads: threads}} <- Seshat.threads(turn.resident, turn.resident_id),
         do: own_threads_text(threads)
  end

  def call("household_read", %{"space" => "mine"} = args, turn) do
    with {:ok, from} <- offset(args["from"]),
         {:ok, since} <- since_point(args["since"]),
         do: own_read(turn, blank(args["path"]), from, since)
  end

  def call("household_post", %{"space" => "mine"} = args, turn) do
    attrs =
      args |> Map.take(~w(title content doc)) |> Map.put("written_in", Map.get(turn, :turn_ref))

    case Seshat.thread_post(turn.resident, turn.resident_id, attrs) do
      {:ok, %{existing: true, reply: n} = t} ->
        Toolkit.uses_output(
          turn,
          "thread",
          "#{t.path}##{n}",
          args["content"],
          "#{t.doc} already has its thread, #{t.path}: your words are reply ##{n} there."
        )

      {:ok, %{existing: true} = t} ->
        "#{t.doc} already has its thread, #{t.path}; household_read with space: mine and that path reads it."

      {:ok, t} ->
        Toolkit.uses_output(
          turn,
          "thread",
          t.path,
          args["content"],
          "Posted #{t.path} in your own threads."
        )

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
    attrs =
      args |> Map.take(~w(content in_reply_to)) |> Map.put("written_in", Map.get(turn, :turn_ref))

    case Seshat.thread_reply(
           turn.resident,
           turn.resident_id,
           to_string(args["thread"] || ""),
           attrs
         ) do
      {:ok, r} ->
        Toolkit.uses_output(
          turn,
          "thread",
          "#{r.thread}##{r.number}",
          args["content"],
          "Replied in #{r.thread} as reply ##{r.number}, in your own threads."
        )

      other ->
        other
    end
  end

  # A succession's workspace (seshat#114): the house's tools pointed at
  # it, resident naming whose succession for a judge on her panel.
  def call(name, %{"space" => "succession"} = args, turn)
      when name in ~w(household_list household_read household_post household_reply household_promote household_search household_skip household_opt_out household_opt_in) do
    with {:ok, space} <- Seshat.succession_space(turn.resident, blank(args["resident"])),
         do: succession_call(name, args, turn, space)
  end

  def call("household_list", args, turn) do
    with {:ok, from} <- offset(args["from"]), do: household_shelf(turn, from)
  end

  # What her index names (seshat#154): a change set's page from a cursor,
  # narrowed to a thread or document by path; each page counts as seen.
  def call("household_read", %{"changes" => set} = args, turn)
      when is_binary(set) and set != "" do
    cursor = if is_integer(args["cursor"]) and args["cursor"] >= 0, do: args["cursor"], else: 0
    budget = Toolkit.page_size(Config.fetch!(:brain, :library_read_chars))

    with {:ok, page} <-
           Seshat.household_changes(
             turn.resident,
             set,
             cursor,
             blank(args["path"]),
             budget
           ),
         do: Bookmarks.house_changes(turn, page)
  end

  # The household's shelf (seshat#58 to #64), by the read contract
  # (brain#135, seshat#112): a path given is read, never the shelf.
  def call("household_read", args, turn) do
    asked = blank(args["path"])
    at = blank(args["at"])

    with {path, notices} <- current_of(turn, asked, args["pinned"] == true),
         {:ok, from} <- offset(args["from"]),
         {:ok, since} <- since_point(args["since"]) do
      household_page(turn, path, at, from, since) |> followed_line(asked, notices)
    end
  end

  # A new thread or document kept on a sheet turn, posted by her as this
  # turn's one of its kind (seshat#158).
  def call("household_post", %{"kept" => kept} = args, turn) when kept not in [nil, ""] do
    path = blank(args["path"])
    kind = if path, do: "new_doc", else: "new_thread"

    case Seshat.household_post_kept_write(turn.resident, to_string(kept), kind, path, fn k ->
           Seshat.household_post(turn.resident, kept_attrs(kind, path, k, args), written_by(turn))
         end) do
      {:ok, posted} ->
        Toolkit.uses_output(
          turn,
          "household",
          posted.path,
          nil,
          "Posted #{posted.path}, the #{kind_words(kind)} kept on turn #{kept}."
        )

      other ->
        other
    end
  end

  def call("household_post", args, turn) do
    attrs =
      Map.take(args, ~w(title content path kind ballot mode owner doc from copied domains reason))

    # On a document from inside a task's work session: that task's work
    # document thread on it (seshat#129).
    attrs = if is_binary(attrs["doc"]), do: promoting_task(attrs, turn), else: attrs

    case Seshat.household_post(turn.resident, attrs, contributing(turn, attrs)) do
      {:ok, %{ballot: %{ballot: n, closes_at: at}} = posted} ->
        Toolkit.uses_output(
          turn,
          "household",
          posted.path,
          args["content"],
          "Posted #{posted.path}, ballot ##{n}: the bundle is fixed, and votes are open until #{at}." <>
            stored(posted)
        )

      {:ok, %{existing: true, reply: n} = posted} ->
        Toolkit.uses_output(
          turn,
          "household",
          "#{posted.path}##{n}",
          args["content"],
          "Posted #{posted.path}." <> note(posted) <> stored(posted)
        )

      {:ok, %{existing: true} = posted} ->
        "Posted #{posted.path}." <> note(posted) <> stored(posted)

      {:ok, posted} ->
        Toolkit.uses_output(
          turn,
          "household",
          posted.path,
          args["content"],
          "Posted #{posted.path}." <> note(posted) <> stored(posted)
        )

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

  # An edit kept on a sheet turn, re-applied by her (seshat#158).
  def call("household_edit", %{"classification" => action} = args, turn) do
    case Seshat.house_classify(
           turn.resident,
           args["path"],
           args["domains"],
           action,
           args["reason"]
         ) do
      {:ok, act} ->
        "House classification recorded (#{act["state"]})."

      {:error, check} when is_atom(check) ->
        not_done() <> "House classification refused by #{check}."

      refused ->
        refused
    end
  end

  def call("household_edit", %{"kept" => kept} = args, turn) when kept not in [nil, ""] do
    path = to_string(args["path"] || "")

    case Seshat.household_post_kept_write(turn.resident, to_string(kept), "edit", path, fn k ->
           Seshat.household_edit(turn.resident, path, %{"content" => k.content}, written_by(turn))
         end) do
      {:ok, e} ->
        Toolkit.uses_output(
          turn,
          "household",
          e.path,
          nil,
          "Edited #{e.path}, the edit kept on turn #{kept}, at #{String.slice(e.commit, 0, 12)}."
        )

      other ->
        other
    end
  end

  def call("household_edit", args, turn) do
    attrs = Map.take(args, ~w(content mode from copied domains reason))

    case Seshat.household_edit(
           turn.resident,
           to_string(args["path"] || ""),
           attrs,
           contributing(turn, attrs)
         ) do
      {:ok, e} ->
        Toolkit.uses_output(
          turn,
          "household",
          e.path,
          args["content"],
          "Edited #{e.path} (#{e.mode} mode) at #{String.slice(e.commit, 0, 12)}." <> stored(e)
        )

      other ->
        other
    end
  end

  # On the sheet, her reply or draft kept on a turn (seshat#158), as this
  # turn's one reply in the thread; under round-robin, her kept answer
  # (brain#149). The turn's number names it either way.
  def call("household_reply", %{"kept" => kept} = args, turn) when kept not in [nil, ""] do
    if Seshat.household_actor_on_sheet?(turn.resident),
      do: sheet_kept_reply(args, kept, turn),
      else: rounds_kept_reply(args, kept, turn)
  end

  def call("household_reply", args, turn) do
    # `to` rides along to be refused by name (direct_turns_off): the
    # house runs no single turns (seshat#121).
    attrs = Map.take(args, ~w(content vote in_reply_to to domains reason))

    case Seshat.household_reply(
           turn.resident,
           to_string(args["thread"] || ""),
           attrs,
           contributing(turn, attrs)
         ) do
      {:ok, %{vote: vote} = r} when is_binary(vote) ->
        "Replied in #{r.thread} as reply ##{r.number}, voting #{vote}." <> stored(r)

      {:ok, r} ->
        Toolkit.uses_output(
          turn,
          "household",
          "#{r.thread}##{r.number}",
          args["content"],
          "Replied in #{r.thread} as reply ##{r.number}." <> note(r) <> stored(r)
        )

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
    attrs = Map.take(args, ~w(commit terms note domains reason))

    with %{id: h} <- Oneiroi.Gaia.resident_household(turn.resident_id),
         {:ok, p} <-
           Queue.promote(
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

      "#{how} #{p.path} from #{p.source} (terms: #{p.terms}).#{finished}" <> line_pending(p)
    else
      nil -> not_done() <> "you are in no household."
      other -> other
    end
  end

  def call("household_promote", args, turn) do
    attrs = Map.take(args, ~w(commit terms note domains reason)) |> promoting_task(turn)

    case Seshat.household_promote(
           turn.resident,
           to_string(args["path"] || ""),
           attrs,
           contributing(turn, attrs)
         ) do
      {:ok, p} ->
        thread = if p[:thread], do: " Its document post is #{p.thread}.", else: ""
        how = if p.new, do: "Promoted", else: "Refreshed"
        "#{how} #{p.path} from #{p.source} (terms: #{p.terms}).#{thread}" <> line_pending(p)

      other ->
        other
    end
  end

  def call("household_search", args, turn) do
    with {:ok, found} <-
           Seshat.household_search(turn.resident, to_string(args["q"] || ""), scope(args)),
         do: Bookmarks.house_search(turn, found)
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

  # On the sheet a skip is her close (gaia#71); a succession workspace's
  # threads run the house's rounds whatever the house's mode.
  def call("household_skip", args, turn) do
    case skip_mode(args["space"], turn.resident) do
      :sheet -> call("turn_end", %{}, turn)
      :rounds -> rounds_call(turn, args, :skip)
      {:refused, reason} -> not_done() <> reason
    end
  end

  def call("household_opt_out", args, turn), do: rounds_call(turn, args, :out)

  def call("household_opt_in", args, turn), do: rounds_call(turn, args, :in)

  def call("household_sign", _args, turn) do
    with {:ok, %{in_force: %{version: v}}} <- Seshat.household_sign_contract(turn.resident),
         do: "Signed the household contract at version #{v}."
  end

  def call("household_turns", _args, turn) do
    with {:ok, b} <- Seshat.household_turns(turn.resident), do: household_turns_text(b)
  end

  def call("household_register", _args, turn) do
    with {:ok, r} <- Seshat.household_register(turn.resident) do
      cond do
        r.turn ->
          "Signed up: your turn #{r.turn.turn_id} is live now, until #{local_stamp(r.turn.expires_at)}; its wake brings what changed."

        r.already ->
          "You were signed up already: #{place_words(r)}. Your turn's wake brings what changed."

        true ->
          "Signed up: #{place_words(r)}. Your turn's wake brings what changed, and the turn is yours from then for its window."
      end
    end
  end

  def call("turn_end", args, turn) do
    with {:ok, c} <- Seshat.household_turn_end(turn.resident, args["again"] == true) do
      ended = if c.ending == "skipped", do: "skipped (nothing written)", else: "closed"

      again =
        cond do
          c.place && c.place.turn ->
            " Signed up again: your next turn #{c.place.turn.turn_id} is live now, until #{local_stamp(c.place.turn.expires_at)}."

          c.place ->
            " Signed up again: #{place_words(c.place)}."

          true ->
            ""
        end

      "Turn #{c.turn_id} #{ended}.#{again}"
    end
  end

  def call("household_profile", args, turn) do
    profile = blank(args["profile"])
    digest = args["digest"]

    with {:ok, said} <- set_profile(turn, profile, blank(args["note"])),
         {:ok, dsaid} <- set_digest(turn, digest),
         do: Enum.join(Enum.reject([said, dsaid], &(&1 == "")), " ") |> nothing_set()
  end

  defp set_profile(_turn, nil, _note), do: {:ok, ""}

  defp set_profile(turn, profile, note) do
    with {:ok, p} <- Seshat.household_profile(turn.resident, profile, note),
         do: {:ok, "Your household wake profile is #{p.profile}."}
  end

  defp set_digest(_turn, digest) when not is_boolean(digest), do: {:ok, ""}

  defp set_digest(turn, digest) do
    with {:ok, d} <- Seshat.household_digest(turn.resident, not digest),
         do: {:ok, if(d.digest, do: "Your digest is on.", else: "Your digest is off.")}
  end

  defp nothing_set(""),
    do: not_done() <> "name a profile (on_turn or self) or digest: true or false."

  defp nothing_set(said), do: said

  defp place_words(%{position: nil}), do: "you are on the sheet"
  defp place_words(%{position: p, queued: n}), do: "#{p} of #{n} on the sheet as things stand"

  defp sheet_kept_reply(args, kept, turn) do
    thread = to_string(args["thread"] || "")

    case Seshat.household_post_kept_write(
           turn.resident,
           to_string(kept),
           "reply",
           thread_target(thread),
           fn k ->
             attrs = %{"content" => k.content, "in_reply_to" => args["in_reply_to"]}
             Seshat.household_reply(turn.resident, thread, attrs, written_by(turn))
           end
         ) do
      {:ok, r} ->
        Toolkit.uses_output(
          turn,
          "household",
          "#{r.thread}##{r.number}",
          nil,
          "Posted your words kept on turn #{kept} in #{r.thread}, as reply ##{r.number}."
        )

      other ->
        other
    end
  end

  defp rounds_kept_reply(args, kept, turn) do
    attrs =
      args
      |> Map.take(~w(content vote in_reply_to))
      |> Map.put("written_in", Map.get(turn, :turn_ref))

    case Seshat.household_post_kept(
           turn.resident,
           to_string(args["thread"] || ""),
           to_string(kept),
           attrs
         ) do
      {:ok, r} ->
        Toolkit.uses_output(
          turn,
          "household",
          "#{r.thread}##{r.number}",
          nil,
          "Posted your answer kept on turn #{kept} in #{r.thread}, as reply ##{r.number}."
        )

      other ->
        other
    end
  end

  # A thread named as a reply's target is keyed by its path (seshat#158).
  defp thread_target("threads/" <> _ = path), do: path
  defp thread_target(id), do: "threads/" <> id

  defp kind_words("new_doc"), do: "new document"
  defp kind_words(_new_thread), do: "new thread"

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

      # Her wake failed after the window closed the turn (gaia#78).
      "failed" ->
        "expired: the window closed, and her wake then failed late (#{stage_words(t)})"

      nil ->
        "expired: the window closed with nothing posted"
    end
  end

  defp outcome_words(%{outcome: "skipped"}), do: "skipped (a pass)"
  defp outcome_words(%{outcome: "empty"}), do: "empty (her wake ended saying nothing)"

  # A failed wake is never her silence (gaia#78): its stage and the
  # error's kind, apart from a skip, an empty and an expiry.
  defp outcome_words(%{outcome: "wake_failed"} = t),
    do: "wake failed (#{stage_words(t)}), not her silence"

  defp outcome_words(%{outcome: outcome}), do: outcome

  defp stage_words(t) do
    case Map.get(t, :failure) do
      %{stage: "undelivered", kind: kind} -> "undelivered: #{kind}"
      %{stage: "after_start", kind: kind} -> "after start: #{kind}"
      %{stage: "declined"} -> "declined for her quiet hours"
      _unknown -> "stage unknown"
    end
  end

  # Suspended for failed wakes (gaia#78): left out of every round's
  # order until a wake of hers completes or her witness clears it.
  defp suspended_lines([]), do: ""

  defp suspended_lines(suspended),
    do:
      "\nSuspended from the rounds, wakes failing (left out of every thread's order until a wake of hers completes or her witness clears it): " <>
        Enum.map_join(suspended, ", ", &(&1.name || "a resident")) <> "\n"

  defp kept_lines([]), do: []

  defp kept_lines(kept) do
    waiting = Enum.filter(kept, &is_nil(&1.posted))

    if waiting == [],
      do: [],
      else: [
        "\nKept for you, not posted (a turn's window closed before your answer was): household_reply with the thread and kept: <turn> posts one as it stands, in your turn there or once its rounds stop (on the house's sign-up sheet, in your live turn, as its one reply there); nothing posts it for you.\n" <>
          Enum.map_join(waiting, "\n", fn k ->
            "- turn #{k.turn_id} in #{k.thread}, round #{k.round}, closed #{local_stamp(k.closed_at)}: #{k.text}"
          end)
      ]
  end

  defp lines_or([], none), do: none

  defp lines_or(lines, _none), do: Enum.join(lines, "\n")

  # Under round-robin threads (seshat#89) the rounds are the house's clock.
  defp household_turns_text(%{conversation: "round_robin"} = b) do
    {open, spent} = Enum.split_with(b.rounds || [], &is_nil(&1.outcome))
    live = Enum.map(open, &round_open_line(&1, b.you.id))
    lately = Enum.map(Enum.take(spent, 10), &round_spent_line/1)

    """
    Your household talks in round-robin threads: each opted-in resident has a turn in each round of a thread, woken with a note naming it; her reply there spends it, household_skip passes it, household_opt_out leaves the thread's rounds and household_opt_in comes back. A round that says nothing stops the thread until a member posts in it again; a new thread starts its own rounds, and documents take no turn. A witness writes at any time. Post quota: #{b.settings.post_quota} posts in any #{b.settings.post_quota_window_hours} hours, #{b.you.quota_left} of yours left.

    Turns open now:
    #{lines_or(live, "None.")}

    Turns lately:
    #{lines_or(lately, "None yet.")}
    #{suspended_lines(Map.get(b, :round_suspended, []))}#{Enum.join(kept_lines(Map.get(b.you, :kept_answers, [])), "\n")}#{sheet_kept_lines(Map.get(b.you, :kept, []))}
    """
  end

  # The sign-up sheet (gaia#70 to #76): its queue, its live turn, the
  # turns lately, and her own part (brain#187).
  defp household_turns_text(b) do
    sheet = b.sheet
    you = b.you

    queue =
      case sheet.queue do
        [] ->
          "Nobody is signed up."

        q ->
          Enum.map_join(
            q,
            "\n",
            &"#{&1.position}. #{&1.name}, signed up #{local_stamp(&1.signed_up_at)}"
          )
      end

    live =
      case sheet.live do
        nil ->
          "None: the sheet is idle."

        t ->
          "Turn #{t.turn_id} is #{t.name}'s, until #{local_stamp(t.expires_at)}. #{turn_wrote(t)}"
      end

    lately =
      sheet.lately
      |> Enum.take(10)
      |> Enum.map(
        &"- turn #{&1.turn_id}, #{&1.name}: #{&1.ended} #{local_stamp(&1.ended_at)}. #{turn_wrote(&1)}"
      )

    mine =
      cond do
        you.turn ->
          "Your turn #{you.turn.turn_id} is live, until #{local_stamp(you.turn.expires_at)}. #{turn_wrote(you.turn)}"

        you.queued ->
          "You are signed up."

        true ->
          "You are not signed up; household_register signs you up, naming nothing."
      end

    """
    Your household talks on its sign-up sheet. A resident signs up naming nothing; whoever posted least recently in the house's threads is its head. One turn is live at a time, #{b.settings.turn_minutes} minutes from its issue: in it you answer anything that changed, one reply in each thread, one edit to each document, one new document and one new thread; it ends at the first of turn_end (again: true signs you up for your next), your wake's end or its window. A witness writes at any time. Post quota: #{b.settings.post_quota} posts in any #{b.settings.post_quota_window_hours} hours, #{you.quota_left} of yours left; a vote never counts and never waits. The digest comes every #{b.settings.digest_hours} hours while anything changed.
    #{fenced_line(sheet)}
    The queue:
    #{queue}

    The live turn: #{live}

    Turns lately:
    #{lines_or(lately, "None yet.")}

    #{mine} Your wake profile: #{you.profile}.#{sheet_kept_lines(Map.get(you, :kept, []))}
    #{Enum.join(kept_lines(Map.get(you, :kept_answers, [])), "\n")}
    SHEET.md on the shelf is the record.
    """
  end

  defp fenced_line(%{fenced: true}),
    do:
      "The sheet is fenced: nothing queues or issues on it until the house's mode changes back.\n"

  defp fenced_line(_sheet), do: ""

  defp turn_wrote(%{writes: []}), do: "Wrote nothing."

  defp turn_wrote(%{writes: writes}),
    do: "Wrote: " <> Enum.map_join(writes, ", ", &"#{&1.kind} #{&1.target}") <> "."

  defp sheet_kept_lines([]), do: ""

  defp sheet_kept_lines(kept) do
    case Enum.filter(kept, &is_nil(&1.posted)) do
      [] ->
        ""

      waiting ->
        "\n\nKept for you on the sheet, never posted for you (a turn's window closed under these, or they were your closing words): in a later turn, the same write with kept: <turn> posts one as that turn's write to its target; a draft goes where you name.\n" <>
          Enum.map_join(waiting, "\n", &kept_line/1)
    end
  end

  defp kept_line(k),
    do: "- turn #{k.turn_id}, #{k.key}#{kept_title(k.title)}: #{k.content}"

  defp kept_title(nil), do: ""
  defp kept_title(title), do: " \"#{title}\""

  # A kept new document posts as a document at its path; a kept new
  # thread with its title.
  defp kept_attrs("new_doc", path, k, _args),
    do: %{
      "kind" => "document",
      "path" => path || k.target,
      "content" => k.content,
      "title" => k.title
    }

  defp kept_attrs(_kind, _path, k, args),
    do: %{"title" => k.title || args["title"], "content" => k.content}

  # ---- a succession's workspace (seshat#114) ----

  defp succession_call("household_list", args, turn, space) do
    with {:ok, _} <- offset(args["from"]), do: succession_files(turn, space)
  end

  defp succession_call("household_read", args, turn, space) do
    path = blank(args["path"])
    at = blank(args["at"])

    with {:ok, from} <- offset(args["from"]),
         {:ok, since} <- since_point(args["since"]) do
      household_page(turn, path, at, from, since, {space, succession_args(args)})
    end
  end

  defp succession_call("household_post", args, turn, space) do
    attrs = Map.take(args, ~w(title content path kind mode owner doc from copied))

    case Seshat.household_post(turn.resident, attrs, [space: space] ++ written_by(turn)) do
      {:ok, posted} ->
        Toolkit.uses_output(
          turn,
          "succession",
          posted.path,
          args["content"],
          "Posted #{posted.path} in the succession's workspace."
        )

      other ->
        other
    end
  end

  defp succession_call("household_reply", args, turn, space) do
    thread = to_string(args["thread"] || "")

    attrs =
      args
      |> Map.take(~w(content in_reply_to))
      |> Map.merge(recipient(turn, thread, space, blank(args["to"])))

    case Seshat.household_reply(turn.resident, thread, attrs, [space: space] ++ written_by(turn)) do
      {:ok, r} ->
        to = if attrs["to"], do: ", sent to #{args["to"]} alone: her single turn", else: ""

        Toolkit.uses_output(
          turn,
          "succession",
          "#{r.thread}##{r.number}",
          args["content"],
          "Replied in #{r.thread} as reply ##{r.number}, in the succession's workspace#{to}."
        )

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
    attrs = Map.take(args, ~w(commit terms note domains reason))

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
    with {:ok, shelf} <-
           Seshat.household_shelf(turn.resident, from) do
      if from > 0 and from >= shelf.total,
        do: shelf_past_end(from, shelf.total),
        else: Bookmarks.house_shelf(turn, shelf, &shelf_page/1)
    end
  end

  # A from past the shelf's items is said as that, never as an empty
  # shelf (Lily's letter #1329: a thread's character offset sent without
  # its path read as "Nothing posted yet" on a full shelf).
  defp shelf_past_end(from, total),
    do:
      not_done() <>
        "from #{from} is past the shelf's end; it has #{total} items, and on the list, from counts items. " <>
        "To read on in a thread or a document, give its path with from, as its page's last line spells the call."

  defp shelf_page(shelf) do
    lines =
      case Enum.map(shelf.threads, &thread_line/1) ++
             Enum.map(
               shelf.documents,
               &"#{&1.path} (#{&1.kind}): #{Toolkit.delivery_stored(&1.title)}, by #{&1.by}"
             ) do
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

    # Keep the historical header. The continuation must now call list.
    Toolkit.page_header(page) <>
      "\nYour household's shelf (CONTRACT.md is the household contract):\n" <>
      Enum.join(lines, "\n") <> Toolkit.page_cut(%{page | tool: "household_list"})
  end

  defp thread_line(t),
    do:
      "#{t.path}: #{Toolkit.delivery_stored(t.title)}, by #{t.by} at #{t.posted_at}; #{t.replies} replies#{ballot_word(t.ballot)}"

  defp ballot_word(nil), do: ""

  defp ballot_word(%{closed_at: nil} = b), do: ", ballot ##{b.number} open until #{b.closes_at}"

  defp ballot_word(%{passed: true} = b), do: ", ballot ##{b.number} carried"

  defp ballot_word(b), do: ", ballot ##{b.number} failed"

  # One thing on the household's shelf, paged by the read contract
  # (brain#135, seshat#112): each page read at the first page's commit,
  # its header the path, the commit, from, next_from and the total, a cut
  # ending in the whole next call; with since, a thread's replies after
  # that point alone.
  # A pinned house or workspace citation opens as it stands now, with the
  # follow's notices (brain#180, seshat#146); `pinned: true` is the read
  # as it stood, the citation read at its pin as it always was.
  defp current_of(_turn, nil, _pinned), do: {nil, []}
  defp current_of(_turn, path, true), do: {path, []}

  defp current_of(turn, path, _current) do
    case cited(path) do
      # Task citations follow even without a pin. If the old path has
      # since been reused, follow the document that stood at the pin
      # before asking for its current page (seshat/citations#20, #21).
      {:ok, %{house: house, kind: "doc", path: "tasks/" <> _}} ->
        current_index(turn, house, path)

      {:ok, %{at: at}} when is_binary(at) ->
        case Seshat.follow(turn.resident, path, []) do
          {:ok, %{notices: notices}} -> {String.replace_suffix(path, "@" <> at, ""), notices}
          _ -> {path, []}
        end

      _ ->
        {path, []}
    end
  end

  defp current_index(turn, house, path) do
    case Seshat.follow(turn.resident, path, []) do
      {:ok, %{opens: %{path: current}, notices: notices}} ->
        {Oneiroi.Ref.house(house, "doc", current), notices}

      {:unresolved, %{reason: :index_moving, words: words}} ->
        words

      _ ->
        {path, []}
    end
  end

  defp cited(path) do
    case Seshat.succession_citation(path) do
      {:ok, cite} -> {:ok, cite}
      :error -> Seshat.house_citation(path)
    end
  end

  defp followed_line(page, _asked, []), do: page

  defp followed_line(%Delivery{} = page, asked, notices),
    do: %{page | text: followed_line(page.text, asked, notices)}

  defp followed_line(page, asked, notices) when is_binary(page),
    do:
      page <>
        "\n\n(Followed #{asked}: #{Enum.map_join(notices, "; ", & &1.words)}." <>
        pinned_since(notices, "household_read", asked) <> ")"

  defp followed_line(other, _asked, _notices), do: other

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
        Bookmarks.house_read(turn, doc, household_text(doc, from, since, turn))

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

    if Toolkit.page_past_end?(from, total) do
      Toolkit.page_past_end(from, "#{doc.path} at #{doc.commit}", total)
    else
      chunk =
        String.slice(content, from, Toolkit.page_size(Config.fetch!(:brain, :library_read_chars)))

      size = String.length(chunk)
      size = if from + size >= total, do: size, else: line_end(chunk, size)

      page = %{
        tool: "household_read",
        path: doc.path,
        at: doc.commit,
        extra: extra,
        from: from,
        next: Toolkit.page_next_from(from, size, total),
        total: total,
        call: household_call(doc, since)
      }

      what = if is_nil(page.next) and from == 0, do: ", whole", else: ""

      Toolkit.page_header(page) <>
        "\n#{doc.path} (#{doc.kind})#{what}." <>
        cite_line(doc) <>
        review_line(doc, turn) <>
        discussed_line(doc) <>
        "\n" <> Toolkit.delivery_stored(String.slice(chunk, 0, size)) <> Toolkit.page_cut(page)
    end
  end

  # A document under her review says the head the review is checked
  # against (brain#141): the pin to give is that, not the house commit
  # this page was read at, which moves with every write to the house.
  defp review_line(%{kind: kind, path: path}, turn) when kind != "thread" do
    case Queue.reviews_reading(turn.resident, path) do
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
           "nothing on the household shelf is at path #{inspect(path)}#{if at, do: " as it stood at #{at}"}. household (action: \"list\") lists the shelf, each thing by its path."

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
          "none of your own threads is at path #{inspect(path)}. household (action: \"list\", space: \"mine\") lists them, each by its path."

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

      Toolkit.page_past_end?(from, total) ->
        Toolkit.page_past_end(from, t.path, total)

      true ->
        chunk =
          String.slice(
            content,
            from,
            Toolkit.page_size(Config.fetch!(:brain, :library_read_chars))
          )

        size = String.length(chunk)
        size = if from + size >= total, do: size, else: line_end(chunk, size)
        point = if since, do: [{"since", elem(since, 1)}], else: []

        page = %{
          tool: "household_read",
          path: t.path,
          extra: [{"space", "mine"} | extra],
          from: from,
          next: Toolkit.page_next_from(from, size, total),
          total: total,
          call: [{"space", "mine"}, {"path", t.path}] ++ point
        }

        Toolkit.page_header(page) <>
          "\n" <> Toolkit.delivery_stored(String.slice(chunk, 0, size)) <> Toolkit.page_cut(page)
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
      "#{local_stamp(r.at)} wake (#{r.channel}) for #{r.name}: #{causes_text(r.causes)}; #{if r.read_at, do: "read #{local_stamp(r.read_at)}", else: "not read"}#{failed_words(r)}"

  # Its turn failed after it was read, or never ran (sunna/wake#3): never
  # delivered, whatever its read mark says.
  defp failed_words(%{failed_at: %DateTime{} = at} = r),
    do:
      ", failed #{local_stamp(at)}, not delivered (#{get_in(r, [:failure, "kind"]) || "unknown"})"

  defp failed_words(_r), do: ""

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

  # The mode lookup runs before either skip can spend a turn.
  defp skip_mode("succession", _resident), do: :rounds

  defp skip_mode(_space, resident) do
    if Seshat.household_actor_on_sheet?(resident), do: :sheet, else: :rounds
  catch
    :exit, {reason, {GenServer, :call, [_, :aggregate_state, _]}} = exit ->
      failure = Error.caught(:brain_tool_raised, :brain_household_skip_settings_exit, exit)

      message =
        if reason == :timeout,
          do: "the household settings lookup timed out.",
          else: "the household settings are temporarily unavailable."

      Logger.warning("household_skip: " <> message,
        error_kind: failure.kind,
        error_site: failure.site,
        error_cause: failure.cause
      )

      {:refused, message <> " No skip was attempted. Try again."}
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

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)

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

  # Where she posts from, and the turn composing it: a write the sheet's
  # window closed under is kept with it, for the disclosure check when
  # she posts it later (seshat#158).
  defp contributing(turn, %{"domains" => _}) do
    ledger = Kumbukumbu.turn_ledger(turn.resident_id, turn.session_key, turn.turn_ref)
    Keyword.put(written_by(turn), :inputs, Kumbukumbu.ledger_labels(ledger))
  end

  defp contributing(turn, _), do: written_by(turn)

  # A turn of her coder's conversation writes as her coder (sunna/coder#3).
  defp written_by(turn),
    do:
      origin(turn) ++
        [turn_ref: Map.get(turn, :turn_ref)] ++
        if(Map.get(turn, :coder) == true, do: [coder: true], else: [])

  # What a mention in a post could not reach, and why (seshat/turns#3).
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

  # A publication recorded whose PUBLISHED.md line is not written yet
  # (seshat/library#7): the copy is made, and the draft's citation waits.
  defp line_pending(%{line_pending: true}),
    do:
      " Its publication is recorded, but its line in PUBLISHED.md isn't written yet, so your housemates can't read the draft by its citation until it is; the platform will keep trying. The house copy is made."

  defp line_pending(_p), do: ""
end
