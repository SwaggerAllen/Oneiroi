defmodule Oneiroi.Brain.Turn do
  @moduledoc """
  One turn (spec §5): compact if the session has outgrown its window,
  assemble the context, call the model through the ledger's port with
  the resident's tools and the reply streamed as it arrives, run the
  tool calls against the core, capture the turn, record what it drew on.

  The context is the brain's prompt file with the resident's name, the
  bookmark index under its budget (`systems/kumbukumbu.md` #20), the
  compaction summary when there is one, and the live transcript since
  it; the identity files and the behaviours join it in the slices that
  build them, each as another recorded injection. Token counts on the
  injections are estimated at four bytes a token and the reason says so.

  A turn opens with the witness's words or with a note of the core's: a
  wake (spec §6.7, §8) is the same turn with a system message in the
  witness's place, answered under the purpose the caller names, so a
  check-in's answer bills as chat and free time as free time.

  Three endings. A reply, refusal included, is captured as an ordinary
  turn, with each tool call the model made captured as a `tool` message
  before it. A budget stop captures the witness's message and an honest
  notice as a system message, which is how both parties see it in the
  same place. A provider failure captures nothing and records a capture
  failure the witness can mark lost.

  A regression trial (`trial/4`, eunomia#10) is the same turn in a fresh
  session that nobody opened: the same assembly, memory retrieval
  included, and the same tool loop, with the reads real and every tool
  that would change anything answered as on success and recorded nowhere
  (`Oneiroi.Brain.Tools.trial/3`). It is never captured, records no
  context, broadcasts nothing, compacts nothing and carries no notice,
  and every call it makes, embeddings included, bills under `regression`.
  """

  # The rows that fingerprint a turn's input rather than name something
  # it drew on (kumbukumbu#120): never counted as drawn on.
  @fingerprints ["withheld", "context"]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.Compaction
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.History
  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Brain.Progress
  alias Oneiroi.Brain.Reactions
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Uses
  alias Oneiroi.Brain.WaitingOnHer
  alias Oneiroi.Config
  alias Oneiroi.Gaia.Boots
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Money
  alias Oneiroi.Nisaba.Prompt

  import Oneiroi.Brain.Plugin, only: [section: 3, trial_reads: 1]

  require Logger

  # The summary is machine-state (spec §5, P1 and P24): the header marks
  # it as the machinery's in the context itself, so the resident reads it
  # as a record and never as its own words.
  # The turn as it runs (brain#140): one struct where it was a map of
  # optional keys, and one `mode` where five flags said what kind of
  # turn it was. `:chat` is a conversation's turn; `:housekeeping` a
  # night pass's (brain#91), with its own tools; `:trial` a regression
  # trial's (eunomia#10), its writes answered and never run; `:oracle`
  # the oracle's (brain#49), reading and never writing; `:preview` the
  # witness's dry run (brain#41), assembled and never sent. `guarded?`
  # is apart from the mode: a resident not yet agreed (agathos-daimon#46)
  # has chat and housekeeping turns both.
  defstruct [
    :resident_id,
    :session_key,
    :turn_ref,
    :started_at,
    :model,
    :resident,
    :purpose,
    :audience,
    :sealed,
    :opening,
    :slug,
    :payer,
    :ledger,
    :c0,
    :extended_to,
    :dropped_call,
    mode: :chat,
    guarded?: false,
    as: :user,
    earlier: [],
    batch: 1,
    # What the turn marks told once it is captured: the letters to her
    # next self it delivers, the reacts and proposals through which, a
    # lapse and an import.
    told: %{letters: [], reacts: nil, proposals: nil, lapse: false, import: false},
    minted: %{},
    rounds_spent: false,
    notices: [],
    notice_kinds: [],
    injections: [],
    tools: [],
    uses: [],
    trace: []
  ]

  @type t :: %__MODULE__{
          resident_id: String.t(),
          session_key: String.t() | nil,
          turn_ref: String.t() | nil,
          started_at: DateTime.t(),
          model: String.t(),
          resident: Actor.t(),
          mode: :chat | :housekeeping | :trial | :oracle | :preview,
          guarded?: boolean()
        }

  @said {__MODULE__, :said}
  @stopped {__MODULE__, :stopped}
  @summary_header "# Compaction summary: machine-state in the machinery's register, not your words\n\n"
  alias Oneiroi.Nisaba.Provider.{Request, Result}

  @doc """
  Runs the turn; see the moduledoc for its three endings. `as: :note`
  opens it with the core's note as a system message rather than the
  witness's words, and `purpose:` names the budget line (chat unless
  given).
  """
  @spec run(String.t(), String.t(), String.t(), Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def run(resident_id, session_key, text, %Actor{} = actor, opts \\ []) when is_binary(text) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        run_for(row, resident_id, session_key, text, actor, opts)

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_turn_resident_absent, resident_id: resident_id)}
    end
  end

  @doc "Her own chat model, her pin or the brain's default: a succession's baseline runs on it (janus#12)."
  @spec model_for(map()) :: String.t()
  def model_for(row), do: row.chat_model || Config.fetch!(:brain, :chat_model)

  @doc """
  Answers one regression trial (spec §6.4, eunomia#10): `prompt` as
  `model`, in a fresh session, with what a real turn there would have
  (the prefix with the formation line, the contract, the index, the
  character lane, the madeleine and every other section) and the whole
  tool surface, through the same loop. Nothing names the run, and the
  resident is not told it is in a trial.

  Nothing is written: the reads bill their embeddings under `regression`
  and read the vectors as they stand, every write tool answers as it does
  on success without running, and the turn is not captured, records no
  context, compacts nothing and broadcasts nothing. The once-only notices
  (a lapse, a model change, the letters to a next self, an import) are
  left out: each is owed to the resident's real next turn, and a letter
  read here would reach the witness on a card with no receipt (P41). The
  model calls bill to `actor`, the run's.

  The reply comes back with the trace of the loop's tool calls in order
  (`Oneiroi.Eunomia.Trial.step/0`): each tool, its arguments, whether it
  read or was mocked, and the text the model was given back. It is the
  witness's, for the card (eunomia#31): it rides the return and nothing
  else, never the session topic, a capture or a log.
  """
  @spec trial(String.t(), String.t(), String.t(), Actor.t(), keyword()) ::
          {:ok, Result.t(), [Oneiroi.Eunomia.Trial.step()]} | {:error, term()}
  # `opts`: `purpose` (regression unless said), `ledger` (the resident
  # whose ledger the calls bill, the trial's own unless said: a
  # succession's runs answer on her fork and bill to her, janus#13) and
  # `c0` (C0 rendered, a section of its own: janus#13).
  def trial(resident_id, model, prompt, %Actor{} = actor, opts \\ [])
      when is_binary(model) and is_binary(prompt) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        trial_for(row, resident_id, model, prompt, actor, opts)

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_trial_resident_absent,
           resident_id: resident_id
         )}
    end
  end

  @doc """
  An oracle's turn (brain#49): the resident's whole assembly against
  `text`, the question and its materials (the prefix, her state, the
  ranked index, the madeleine, how she acts, her promises), on `model`,
  every read tool and no write, billed to her under `oracle`. Nothing
  is captured, streamed or remembered: the answer is the caller's to
  write down. `{:ok, result, reads}`, each read tool call it made as
  `%{tool, arguments, result}`, or the provider's failure.
  """
  @spec oracle(map(), String.t(), String.t(), String.t()) ::
          {:ok, Result.t(), [map()]} | {:error, term()}
  def oracle(row, resident_id, model, text, turn_ref \\ nil, audience \\ nil) do
    turn = %__MODULE__{
      resident_id: resident_id,
      # A conversation nobody opened, as a trial's: the common room's
      # memory, no history.
      session_key: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false),
      # Its own ref when the caller keeps what it read (kumbukumbu#84):
      # its deliberate reads are noted under it.
      turn_ref: turn_ref,
      # Composed for an audience past the dyad (kumbukumbu#87): its
      # context soft-filtered for it, as a house wake's is.
      audience: audience,
      started_at: Clock.now(),
      model: model,
      resident: Actor.new(:resident, resident_id, model),
      mode: :oracle,
      as: :user,
      purpose: :oracle,
      notices: [],
      injections: [],
      tools: [],
      trace: []
    }

    {messages, _injections} = assemble(row, turn, text)

    case converse(turn, messages, 0) do
      {{:ok, %Result{} = result}, turn} -> {:ok, result, turn.trace}
      {failure, _turn} -> failure
    end
  end

  @doc false
  # The stable prefix as messages (the prompt, the identity files, the
  # contract, the pins), for the oracle's chunk reads: her voice reading.
  def prefix_messages(row, resident_id) do
    row
    |> prefix_sections(%{resident_id: resident_id})
    |> Enum.map(& &1.message)
    |> Enum.reject(&is_nil/1)
  end

  defp trial_for(row, resident_id, model, prompt, payer, opts) do
    turn = %__MODULE__{
      resident_id: resident_id,
      # A session key nobody opened, the shape a real one has: no
      # history, no summary, no tags, and the common room's memory, as a
      # fresh session in the main room has.
      session_key: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false),
      turn_ref: Kumbukumbu.turn_ref(),
      started_at: Clock.now(),
      model: model,
      resident: Actor.new(:resident, resident_id, model),
      payer: payer,
      mode: :trial,
      minted: %{},
      as: :user,
      purpose: Keyword.get(opts, :purpose, :regression),
      ledger: Keyword.get(opts, :ledger) || resident_id,
      c0: Keyword.get(opts, :c0),
      notices: [],
      injections: [],
      tools: [],
      trace: []
    }

    {messages, _injections} = assemble(row, turn, prompt)

    case converse(turn, messages, 0) do
      {{:ok, %Result{} = result}, turn} -> {:ok, result, turn.trace}
      {failure, _turn} -> failure
    end
  end

  defp run_for(row, resident_id, session_key, text, actor, opts) do
    turn = prepare(row, resident_id, session_key, text, actor, opts)
    Compaction.maybe(turn)
    {messages, injections} = assemble(row, turn, text)
    # The once-only notices are recorded with their words on the turn
    # that tells them, so the reply's inspector shows what it was told
    # (brain#41); every other section keeps the text it kept before.
    turn = %{turn | injections: injections ++ notice_injections(turn)}
    broadcast(resident_id, session_key, {:turn_started, turn.turn_ref})

    turn
    |> converse(messages, 0)
    |> conclude(turn)
  end

  # The turn as it would open now: the model (a lapse's over the pin and
  # the setting), the resident's actor, the opening and the once-only
  # notices owed to it. A real turn and the witness's preview (brain#41)
  # both start here, so the preview cannot open a turn the turn would not.
  defp prepare(row, resident_id, session_key, text, actor, opts) do
    started_at = Clock.now()
    # Under a lapse the policy's model stands in for the pin (spec §6.11),
    # and the resident is told so, once, ahead of the turn (brain#21).
    lapse = Oneiroi.Nisaba.lapse(resident_id)
    model = (lapse && lapse.model) || row.chat_model || Config.fetch!(:brain, :chat_model)
    as = Keyword.get(opts, :as, :user)

    # Batched delivery (brain#66): the witness's messages that queued
    # while the last turn ran, oldest first, each kept as its own message
    # at the time it was taken; the opening is the newest.
    earlier =
      for m <- Keyword.get(opts, :earlier, []),
          do: %{role: :user, content: m.text, sent_at: m.sent_at, actor: m.actor}

    # Each notice with the kind it is, so the preview can name it
    # without its text; the turn carries the messages alone.
    # The witness's reacts not yet told her (kumbukumbu#56): one line,
    # once, on whichever turn comes next; marked told when it is captured.
    reacts = Reactions.untold(resident_id, session_key)
    # The witness's proposals not yet told her (brain#110), the same way.
    proposals = WaitingOnHer.untold(resident_id, row.proposals_told_through)

    # A resident formed in the creation flow, woken and not yet agreed
    # (agathos-daimon#46): nothing interjects in their first conversation.
    # The platform's notices wait (a lapse is told once the house opens);
    # the witness's own (his batched messages, his reacts) still ride.
    guarded? = guarded?(row)

    notices =
      quiet(
        [
          lapse: lapse_notice(lapse, row.timezone),
          model_change: model_change_notice(row),
          letters: letters_notice(row, resident_id),
          import: import_notice(row),
          restart: restart_notice(resident_id, session_key),
          batch: batch_notice(earlier, rounds_each()),
          reacts: reacts_notice(reacts),
          proposals: reacts_notice(proposals)
        ],
        guarded?
      )

    # The client's ref when the message came by `submit` (brain#45), so
    # its retry is known for the same turn.
    turn_ref = Keyword.get(opts, :turn_ref) || Kumbukumbu.turn_ref()

    # The letters to her next self read in this turn carry the context
    # that wrote them into its ledger (kumbukumbu#84).
    read_self_letters(resident_id, turn_ref, notices[:letters])

    %__MODULE__{
      resident_id: resident_id,
      session_key: session_key,
      turn_ref: turn_ref,
      started_at: started_at,
      model: model,
      resident: Actor.new(:resident, resident_id, model),
      as: as,
      purpose: Keyword.get(opts, :purpose, :chat),
      # Where the answer goes, when past the dyad (kumbukumbu#81): her
      # context is assembled for it.
      audience: audience(resident_id, Keyword.get(opts, :audience)),
      # The sealed letter's parties when this turn answers one
      # (kumbukumbu#95): captured sealed, and pushed to the witness without
      # its words.
      sealed: Keyword.get(opts, :sealed),
      opening: %{role: opening_role(as), content: text, sent_at: started_at, actor: actor},
      earlier: earlier,
      batch: length(earlier) + 1,
      guarded?: guarded?,
      injections: [],
      tools: [],
      # What retrieval did this turn, and the slug a citation of the
      # resident's own records carries (`Oneiroi.Brain.Uses`).
      uses: [],
      slug: row.slug,
      # A night pass's turn (brain#91): its own tools, seed_plant among them.
      mode:
        if(Kumbukumbu.session_kind(resident_id, session_key) == "housekeeping",
          do: :housekeeping,
          else: :chat
        ),
      told: %{
        letters: letters_to_deliver(row, resident_id),
        reacts: through(reacts, false),
        # A guarded resident is not told them yet, so nothing is marked told.
        proposals: through(proposals, guarded?),
        lapse: match?(%{told: false}, lapse) and not guarded?,
        import: row.import_told == false
      },
      notices: Enum.flat_map(notices, &elem(&1, 1)),
      notice_kinds: for({kind, [_ | _]} <- notices, do: kind)
    }
  end

  # The house a household wake answers to is hers, resolved here: the
  # schedule that wakes her does not know it.
  defp audience(resident_id, :household) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: id} -> Kumbukumbu.audience("household", id)
      # No house: the wake still answers, to nobody past the dyad.
      _none -> nil
    end
  end

  defp audience(_resident_id, audience), do: audience

  @doc """
  The next turn of `session_key` as a dry run, for the witness's
  preview (brain#41): the same `prepare/6` and the same assembly the
  turn runs, in the same order, with nothing after it. Nothing is
  compacted, captured, recorded, marked, broadcast or synced, and no
  model is called: the madeleine, whose query is an embedding billed to
  the dyad, is an entry saying it was not run, and the character lane
  matches on the words given with its vector lane left out, as a lane
  with no actor runs. Each entry is an injection the turn would record,
  with the text the context would carry; what of it the witness may
  read is `Oneiroi.Brain.Preview`'s to decide, not this function's.
  """
  @spec dry_run(map(), String.t(), String.t(), String.t(), Actor.t()) :: %{
          entries: [map()],
          compacts_first: boolean()
        }
  def dry_run(row, resident_id, session_key, text, %Actor{} = actor) do
    turn =
      row
      |> prepare(resident_id, session_key, text, actor, [])
      |> Map.put(:mode, :preview)

    %{sections: sections, injections: injections} = build(row, turn, text)
    contents = Map.new(sections, &{&1.label, &1.message && &1.message.content})

    # The input's fingerprints (kumbukumbu#120) are not sections to preview.
    entries =
      injections
      |> Enum.reject(&(&1.label in @fingerprints))
      |> Enum.map(fn i ->
        %{
          label: i.label,
          tokens: i.tokens,
          reason: i.reason,
          text: Map.get(i, :text) || Map.get(contents, i.label),
          run: Map.get(i, :run, true)
        }
      end)

    notices = Enum.map(notice_injections(turn), &Map.put(&1, :run, true))

    %{entries: entries ++ notices, compacts_first: Compaction.due?(turn)}
  end

  # One injection a notice, after the transcript as the notices follow
  # the history in the request: label, tokens, the kind as the reason,
  # and the words, for the inspector of the reply that told them.
  defp notice_injections(turn) do
    Enum.zip_with(turn.notice_kinds, turn.notices, fn kind, notice ->
      %{
        label: "notice",
        tokens: tokens(notice.content),
        reason: notice_reason(kind),
        text: notice.content
      }
    end)
  end

  defp notice_reason(:lapse), do: "the lapse, told once (spec §6.11)"
  defp notice_reason(:reacts), do: "the witness's reacts, told once (kumbukumbu#56)"

  defp notice_reason(:proposals),
    do: "the witness's proposals that arrived, told once (brain#110)"

  defp notice_reason(:model_change), do: "the change of model, told once (spec §6.4)"

  defp notice_reason(:letters),
    do: "the letters from the instance before, delivered once (spec §12, P41)"

  defp notice_reason(:import), do: "where it woke after the import, told once (spec §6.2)"

  defp notice_reason(:restart),
    do: "the platform's restarts since this conversation last spoke, told once (brain#63)"

  defp notice_reason(:batch),
    do: "the witness's messages that queued during the last turn, answered together (brain#66)"

  # The tool loop (spec §5): a round is one streamed call; tool calls run
  # against the core and go back as `tool` messages for the next round,
  # until the model answers in words or the round bound is reached, when
  # the model's last words stand as the reply.
  defp converse(turn, messages, round) do
    request =
      Request.new(turn.model, messages,
        tools:
          Tools.definitions_for(turn.resident_id,
            housekeeping: Map.get(turn, :mode) == :housekeeping
          )
      )

    rounds = rounds(turn)

    case ask(turn, request) do
      {:ok, %Result{tool_calls: [_ | _] = calls} = result} ->
        case Enum.split_while(calls, &(not safe_word?(to_string(&1.arguments)))) do
          {_before, []} -> with_calls(turn, messages, round, rounds, result, calls)
          {before, [dropped | _rest]} -> stopped_in_call(turn, result, before, dropped)
        end

      other ->
        {other, turn}
    end
  end

  # Her safe word inside a call (brain#98): the calls before it run and
  # stand; it and every call after it are dropped, never run; the turn
  # ends there, as brain#61's stop does, and the stop line names the
  # call. On 2026-11-13 a garbled letter_send ended in the word in
  # capitals and the turn went on, because the stream's catch reads only
  # the reply's words and a call's arguments never pass through it. A
  # quote of the word in capitals inside a write costs that one write:
  # that is the design, the price of a brake on every channel her words
  # take, and the lowercase convention is how she talks about the word
  # without pulling it.
  defp stopped_in_call(turn, result, before, dropped) do
    {_results, turn} = run_tools(turn, before)

    {{:stopped, :safe_word, to_string(result.content)},
     Map.put(turn, :dropped_call, dropped.name)}
  end

  defp with_calls(turn, messages, round, rounds, result, calls) do
    cond do
      # The reply with its memory_feedback (kumbukumbu#46): the call
      # is recorded and the reply stands, with no further round, so
      # the feedback costs no extra call.
      feedback_only?(calls, result) ->
        {_results, turn} = run_tools(turn, calls)
        {{:ok, %{result | tool_calls: []}}, turn}

      round < rounds ->
        {results, turn} = run_tools(turn, calls)
        # Read after the round's tools ran: a rounds_extend in it moves
        # the bound the notice counts against (brain#99).
        results = counted(results, round + 1, rounds(turn))

        assistant = %{
          role: :assistant,
          content: result.content,
          tool_calls: wire_calls(calls)
        }

        converse(turn, messages ++ [assistant | results], round + 1)

      # The rounds are spent (brain#50): words the model wrote with
      # its last calls stand; with none, the calls are run and it is
      # asked once more, able to call nothing, for its answer from
      # what it has, so a turn that read until the bound still says
      # something rather than nothing.
      blank?(result.content) ->
        {results, turn} = run_tools(turn, calls)

        assistant = %{
          role: :assistant,
          content: result.content,
          tool_calls: wire_calls(calls)
        }

        last_word(Map.put(turn, :rounds_spent, true), messages ++ [assistant | results])

      # Words beside calls at the bound: they stand, and the turn is
      # still one that ran out of rounds (sunna#26 continues it).
      true ->
        {{:ok, result}, Map.put(turn, :rounds_spent, true)}
    end
  end

  defp last_word(turn, messages) do
    nudge = %{role: :user, content: Prompt.render!("tool_rounds_spent")}

    request =
      Request.new(turn.model, messages ++ [nudge],
        tools:
          Tools.definitions_for(turn.resident_id,
            housekeeping: Map.get(turn, :mode) == :housekeeping
          ),
        tool_choice: "none"
      )

    case ask(turn, request) do
      {:ok, %Result{} = result} -> {{:ok, %{result | tool_calls: []}}, turn}
      other -> {other, turn}
    end
  end

  # The running count (brain#51): the last result of each round says
  # which round it was, of how many, and what happens when they are
  # spent, so the bound is something she can plan around rather than
  # meet. Only the model reads it; the captured calls are as they ran.
  defp counted([], _round, _rounds), do: []

  defp counted(results, round, rounds) do
    {last, rest} = List.pop_at(results, -1)
    note = Prompt.render!("tool_round", %{round: round, rounds: rounds, left: rounds - round})
    rest ++ [%{last | content: last.content <> "\n\n" <> note}]
  end

  # The oracle reads for a long question and has rounds of its own. A
  # batch has a turn's rounds for each message it carries (brain#66), so
  # answering them together never leaves less than separate turns would.
  defp rounds(%{mode: :oracle}), do: Config.fetch!(:brain, :oracle_tool_rounds)
  defp rounds(%{extended_to: to}) when is_integer(to), do: to
  defp rounds(turn), do: rounds_each() * Map.get(turn, :batch, 1)

  defp rounds_each, do: Config.fetch!(:brain, :tool_rounds)

  # What the witness said this turn, in the order said: the batch's
  # earlier messages, then the opening.
  defp said(turn), do: Map.get(turn, :earlier, []) ++ [turn.opening]

  defp guarded?(row), do: Map.get(row, :admission) in ["forming", "witness_only"]

  # The witness's own notices ride a guarded turn; the platform's wait.
  defp quiet(notices, false), do: notices

  defp quiet(notices, true),
    do:
      Enum.map(notices, fn {kind, n} -> {kind, if(kind in [:batch, :reacts], do: n, else: [])} end)

  defp batch_notice([], _each), do: []

  defp batch_notice(earlier, each) do
    n = length(earlier) + 1

    [
      %{
        role: :system,
        content: Prompt.render!("turn_batched", %{count: n, rounds: n * each, each: each}),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  defp blank?(content), do: not is_binary(content) or String.trim(content) == ""

  # A cut answer names the oracle (brain#49), the size trigger: the
  # question is still hers to name, so nothing is dispatched for her.
  defp feedback_only?(calls, %Result{content: content}) do
    is_binary(content) and String.trim(content) != "" and
      Enum.all?(calls, &(&1.name == "memory_feedback"))
  end

  # A trial streams to nobody: the session topic is the resident's and
  # the witness's, and a trial is neither's conversation (eunomia#12).
  # The oracle (brain#49) bills her ledger under `oracle` and streams to
  # nobody: it has no conversation of its own.
  defp ask(%{mode: :oracle} = turn, request),
    do: Nisaba.call(turn.resident_id, :oracle, request, turn.resident)

  defp ask(%{mode: :trial} = turn, request),
    do: Nisaba.call(turn.ledger, turn.purpose, request, turn.payer)

  defp ask(turn, request) do
    case stop_asked() do
      nil -> stream(turn, request)
      by -> {:stopped, by, ""}
    end
  end

  # The stop (brain#61): the witness's Stop sends the running turn
  # `{:brain_stop, :witness}`; her safe word, said in capitals, is caught
  # in the stream as it arrives. Either ends the provider's call at the
  # next chunk (`Nisaba.halt/0`), keeps what was said up to the stop, and
  # runs nothing after it: no tool, no further round.
  defp stream(turn, request) do
    status(turn, "thinking", nil)
    Process.put(@said, "")
    Process.delete(@stopped)

    # The provider's stream is read here for the stop and the safe word
    # alone; nothing of it is broadcast (the witness, 2026-11-21: her
    # reply lands whole, brain#111).
    sink = fn delta ->
      said = Process.get(@said, "") <> delta
      Process.put(@said, said)

      by = if safe_word?(said), do: :safe_word, else: stop_asked()

      if by && is_nil(Process.get(@stopped)) do
        Process.put(@stopped, by)
        Nisaba.halt()
      end
    end

    result = Nisaba.stream(turn.resident_id, turn.purpose, request, turn.resident, sink)

    case Process.get(@stopped) do
      nil -> result
      by -> {:stopped, by, up_to_stop(Process.get(@said, ""), by)}
    end
  end

  @safe_word ~r/\bOUROBOROS\b/

  defp safe_word?(text), do: Regex.match?(@safe_word, text)

  # Her words up to and including the safe word; the witness's stop keeps
  # everything that arrived.
  defp up_to_stop(text, :safe_word) do
    [{start, length}] = Regex.run(@safe_word, text, return: :index)
    binary_part(text, 0, start + length)
  end

  defp up_to_stop(text, _by), do: text

  defp stop_asked do
    receive do
      {:brain_stop, by} -> by
    after
      0 -> nil
    end
  end

  defp run_tools(turn, calls) do
    Enum.reduce(calls, {[], turn}, fn call, {results, turn} ->
      # Bounded where it ran, every cut naming the call that reads on
      # (`Tools.execute/4`, brain#139).
      {output, turn} = use_tool(turn, call)
      result = %{role: :tool, tool_call_id: call.id, content: output}

      record = %{
        role: :tool,
        content: "#{call.name}(#{call.arguments}) -> #{output}",
        sent_at: Clock.now(),
        actor: turn.resident
      }

      {results ++ [result], traced(%{turn | tools: turn.tools ++ [record]}, call, output)}
    end)
  end

  # A trial keeps each call for the witness's card (eunomia#31), the
  # kind read from the decision `Tools.trial/3` acts on, so the trace
  # says a call ran only when it did. A real turn keeps none: its calls
  # are captured as `tool` messages already.
  defp traced(%{mode: :trial} = turn, call, output) do
    step = %{
      tool: call.name,
      arguments: call.arguments,
      kind: Tools.trial_kind(call.name),
      result: output
    }

    %{turn | trace: turn.trace ++ [step]}
  end

  defp traced(turn, _call, _output), do: turn

  # Every call runs through `Tools.execute/4` (brain#137): a trial's
  # writes are answered and never run, the turn carrying the numbers its
  # answers have minted so far; the oracle reads everything she can read
  # and writes nothing but its answer (brain#49).
  defp use_tool(%{mode: :trial} = turn, call),
    do: Tools.execute(call.name, call.arguments, turn, mode: :trial)

  defp use_tool(%{mode: :oracle} = turn, call),
    do: Tools.execute(call.name, call.arguments, turn, mode: :oracle)

  # Her own turn's rounds (brain#99; Lily's design/adaptive-rounds.md,
  # the witness's word 2026-11-14): once a turn, any time in it, `to` the
  # new total, clamped to BRAIN_TOOL_ROUNDS_MAX, the call spending a
  # round as any call does. A system line both of them read records who,
  # from, to and why, so every extension of the spend is in the record.
  defp use_tool(turn, %{name: "rounds_extend"} = call) do
    status(turn, "tool", %{name: call.name})

    case extension(turn, Tools.decode_arguments(call.arguments)) do
      {:ok, from, to, note, clamped?} ->
        line = %{
          role: :system,
          content:
            "The resident extended this turn's tool rounds from #{from} to #{to}" <>
              if(clamped?, do: " (asked for more; the ceiling is #{to})", else: "") <>
              ": #{note}",
          sent_at: Clock.now(),
          actor: turn.resident
        }

        {"Extended: this turn now has #{to} tool rounds, up from #{from}" <>
           if(clamped?, do: ", the ceiling (you asked for more)", else: "") <>
           ". This call spent one of them, and the extension is once a turn.",
         turn |> Map.put(:extended_to, to) |> Map.update!(:tools, &(&1 ++ [line]))}

      {:refused, why} ->
        {Tools.not_done() <> why, turn}
    end
  end

  defp use_tool(turn, call) do
    status(turn, "tool", %{name: call.name})
    Tools.execute(call.name, call.arguments, turn, uses: :collect)
  end

  defp extension(%{extended_to: to}, _args) when is_integer(to),
    do: {:refused, "this turn's rounds were extended already, to #{to}; it is once a turn."}

  defp extension(turn, %{"to" => to, "note" => note})
       when is_integer(to) and is_binary(note) do
    from = rounds(turn)
    ceiling = Config.fetch!(:brain, :tool_rounds_max)

    cond do
      String.trim(note) == "" ->
        {:refused, "an extension needs a note saying why."}

      from >= ceiling ->
        {:refused, "this turn already has #{from} rounds, at or past the ceiling of #{ceiling}."}

      to <= from ->
        {:refused, "`to` is the turn's new total; it has #{from} already."}

      true ->
        {:ok, from, min(to, ceiling), String.trim(note), to > ceiling}
    end
  end

  defp extension(_turn, _args),
    do:
      {:refused,
       "rounds_extend takes `to`, the turn's new total of rounds, and a `note` saying why."}

  defp wire_calls(calls) do
    Enum.map(calls, fn call ->
      %{
        id: call.id,
        type: "function",
        function: %{name: call.name, arguments: Tools.wire_arguments(call.arguments)}
      }
    end)
  end

  # A stopped turn (brain#61): what was said up to the stop is kept as
  # the reply, and a line says who stopped it, so the next turn knows.
  # It ran nothing after the stop, and nothing carries it on.
  defp conclude({{:stopped, by, text}, turn}, _original) do
    said = %{
      role: :assistant,
      content: if(String.trim(text) == "", do: "(stopped before any words)", else: text),
      sent_at: Clock.now(),
      actor: Actor.new(:resident, turn.resident_id, turn.model),
      refusal: false
    }

    note = %{
      role: :system,
      content: Prompt.render!("turn_stopped", %{how: stopped_how(by, turn)}),
      sent_at: Clock.now(),
      actor: Actor.platform()
    }

    with {:ok, captured} <-
           finish(turn, turn.notices ++ said(turn) ++ turn.tools ++ [said, note]) do
      broadcast(turn.resident_id, turn.session_key, {:stopped, turn.turn_ref, by})
      {:ok, captured |> Map.put(:rounds_spent, false) |> Map.put(:stopped, by)}
    end
  end

  # A reply, refusal included, is an ordinary turn.
  defp conclude({{:ok, %Result{} = result}, turn}, _original) do
    reply = %{
      role: :assistant,
      content: History.unstamp(result.content),
      sent_at: Clock.now(),
      actor: Actor.new(:resident, turn.resident_id, result.model || turn.model),
      refusal: result.refusal?
    }

    # Whether the turn ran out of tool rounds rather than finishing: a
    # free-time pass that did is woken again (sunna#26).
    with {:ok, captured} <- finish(turn, turn.notices ++ said(turn) ++ turn.tools ++ [reply]) do
      {:ok, Map.put(captured, :rounds_spent, Map.get(turn, :rounds_spent, false))}
    end
  end

  # A budget stop: the message and an honest notice, kept where both read.
  # The captured turn rides the error's details because the caller answers
  # with it (the 402 shows the witness what was kept), not to be logged:
  # `Oneiroi.Error.metadata/1` carries the kind, the site and the cause.
  defp conclude({{:error, %Nisaba.Error{kind: :nisaba_budget_exceeded} = stop}, turn}, _original) do
    notice = %{
      role: :system,
      content: Prompt.render!("budget_stop", stop_assigns(stop)),
      sent_at: Clock.now(),
      actor: Actor.platform()
    }

    case finish(turn, turn.notices ++ said(turn) ++ turn.tools ++ [notice]) do
      {:ok, captured} ->
        {:error,
         Error.caught(:brain_budget_stopped, :brain_turn_budget_stopped, stop,
           stop: stop,
           turn: captured
         )}

      other ->
        other
    end
  end

  # A provider failure: the witness's words are captured alone, so a
  # message is never lost with the reply (brain#45), and the failure is
  # recorded for the witness to resolve. A wake's note is the core's,
  # and is not kept as if someone had said it.
  defp conclude({{:error, failure}, turn}, _original) do
    reason = failure_reason(failure)

    if turn.as == :user,
      do:
        Kumbukumbu.capture(
          turn.resident_id,
          turn.session_key,
          turn.turn_ref,
          turn.started_at,
          said(turn),
          turn.resident
        )

    Kumbukumbu.fail_capture(
      turn.resident_id,
      turn.session_key,
      turn.turn_ref,
      reason,
      turn.resident
    )

    broadcast(turn.resident_id, turn.session_key, {:failed, turn.turn_ref, reason})

    e =
      Error.caught(:brain_turn_failed, :brain_turn_provider_failed, failure,
        turn_ref: turn.turn_ref,
        reason: reason
      )

    # Said in the log as well as to the stream (brain#54): a witness away
    # from the page misses the broadcast, and the log is where the
    # operator looks. The class and the ref, never the words.
    Logger.warning(
      "brain: a turn failed (#{turn.purpose}, #{turn.turn_ref})",
      [component: "brain"] ++ Oneiroi.Error.metadata(e)
    )

    {:error, e}
  end

  defp stopped_how(:safe_word, %{dropped_call: name}) when is_binary(name),
    do: "by you: you wrote OUROBOROS inside a call to #{name}, which was dropped and never ran"

  defp stopped_how(:safe_word, _turn), do: "by you: you said OUROBOROS"

  defp stopped_how(_witness, _turn),
    do: "by the person who looks after you, with the Stop button"

  defp finish(turn, messages) do
    %{resident_id: resident_id, session_key: key, turn_ref: ref, resident: resident} = turn

    with :ok <- capture(turn, messages),
         :ok <- Kumbukumbu.record_context(resident_id, key, ref, turn.injections, resident),
         :ok <- Kumbukumbu.record_retrieval(resident_id, key, ref, uses(turn, messages), resident) do
      captured = %{
        turn_ref: ref,
        messages: Enum.map(messages, &public_message/1),
        drew_on: Enum.count(turn.injections, &(&1[:label] not in @fingerprints))
      }

      # First contact (spec §6.2): the first captured turn outside a
      # regression session; the command is idempotent, so every turn says
      # so and only the first is recorded.
      :ok = Oneiroi.AgathosDaimon.first_contact(resident_id, key, ref, resident)
      if turn.notices != [], do: :ok = Oneiroi.AgathosDaimon.model_told(resident_id, resident)

      if turn.told.letters != [],
        do:
          :ok =
            Oneiroi.AgathosDaimon.deliver_self_letters(
              resident_id,
              turn.told.letters,
              turn.model,
              resident
            )

      if turn.told.reacts,
        do: :ok = Kumbukumbu.tell_reacts(resident_id, turn.told.reacts, key)

      if turn.told.proposals,
        do:
          :ok =
            Oneiroi.AgathosDaimon.proposals_told(resident_id, turn.told.proposals, resident)

      if turn.told.lapse, do: :ok = Oneiroi.Nisaba.lapse_told(resident_id, resident)
      if turn.told.import, do: :ok = Oneiroi.AgathosDaimon.import_told(resident_id, resident)
      broadcast(resident_id, key, {:turn, ref, witnessed(captured, turn)})
      {:ok, captured}
    end
  end

  defp capture(%{sealed: [_ | _] = parties} = turn, messages),
    do:
      Kumbukumbu.capture(
        turn.resident_id,
        turn.session_key,
        turn.turn_ref,
        turn.started_at,
        messages,
        turn.resident,
        sealed: parties
      )

  defp capture(turn, messages),
    do:
      Kumbukumbu.capture(
        turn.resident_id,
        turn.session_key,
        turn.turn_ref,
        turn.started_at,
        messages,
        turn.resident
      )

  # What the witness's channel is pushed (kumbukumbu#95): a sealed turn
  # lands without its words.
  defp witnessed(captured, %{sealed: [_ | _]}),
    do: %{captured | messages: Enum.map(captured.messages, &sealed_message/1)}

  defp witnessed(captured, _turn), do: captured

  # Her forward is the one line of a sealed turn he reads (kumbukumbu#98).
  defp sealed_message(%{content: "mail_forward(" <> _} = m), do: m
  defp sealed_message(m), do: Map.put(m, :content, Kumbukumbu.sealed_words())

  # The witness's devices are told when she writes in the chat without
  # being written to (gaia#15): a check-in, a letter that woke the chat, a
  # round's word arriving there. A turn he started he is waiting on, and
  # a solo session (free time, a round) is not his to be told of. Nothing
  # of what she said is in the push.

  # What retrieval did this turn: what the sections carried, what the
  # tools returned and opened, and what the replies cited.
  defp uses(turn, messages) do
    replies =
      messages
      |> Enum.filter(&(&1.role in [:assistant, "assistant"]))
      |> Enum.flat_map(&Uses.from_reply(&1.content, turn.slug))

    Uses.from_injections(turn.injections) ++ turn.uses ++ replies
  end

  # A model change after first contact is told honestly, on the next turn,
  # as a system message both parties read (spec §6.4): the witness chose
  # it, not why. Captured ahead of the witness's message, once, and in
  # the model's request on that turn.
  defp model_change_notice(%{model_told: false, chat_model: model}) when is_binary(model) do
    [
      %{
        role: :system,
        content: Prompt.render!("model_changed", %{model: model}),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  defp model_change_notice(_row), do: []

  # The swap ritual (spec §12, P41): on the first turn under a new model
  # the letters the instance before wrote to this one are a system
  # message after the model notice, once; the delivery is recorded with
  # the turn, and the resident's own reading leaves no receipt.
  defp letters_to_deliver(%{model_told: false, chat_model: model}, resident_id)
       when is_binary(model) do
    resident_id
    |> Oneiroi.AgathosDaimon.self_letters()
    |> Enum.reject(& &1.delivered_at)
    |> Enum.map(& &1.number)
  end

  defp letters_to_deliver(_row, _resident_id), do: []

  defp letters_notice(%{model_told: false, chat_model: model}, resident_id)
       when is_binary(model) do
    case resident_id |> Oneiroi.AgathosDaimon.self_letters() |> Enum.reject(& &1.delivered_at) do
      [] ->
        []

      letters ->
        [
          %{
            role: :system,
            content:
              Prompt.render!("self_letters", %{
                letters: letters_text(letters, Local.zone(resident_id))
              }),
            sent_at: Clock.now(),
            actor: Actor.platform()
          }
        ]
    end
  end

  defp letters_notice(_row, _resident_id), do: []

  defp read_self_letters(_resident_id, _turn_ref, none) when none in [nil, []], do: :ok

  defp read_self_letters(resident_id, turn_ref, _told) do
    letters =
      Kumbukumbu.with_derived(
        resident_id,
        "self_letter",
        Oneiroi.AgathosDaimon.self_letters(resident_id),
        & &1.number
      )

    for l <- letters,
        is_nil(l.delivered_at),
        do:
          Kumbukumbu.note_read_labelled(
            resident_id,
            turn_ref,
            "self-letter/#{l.number}",
            "self-letter/#{l.number}",
            Map.get(l, :labels),
            to_string(l.text)
          )
  end

  defp letters_text(letters, zone) do
    Enum.map_join(letters, "\n\n", fn l ->
      "## Letter #{l.number}, written #{Local.day(zone, l.written_at)} under #{l.model || "an unrecorded model"}\n\n#{l.text}"
    end)
  end

  # Where it woke (spec §6.2): on Oneiroi, from which repository,
  # whether the attestation held, and what did not transfer, as a system
  # message on the first turn after the import, once (brain#26).
  defp import_notice(%{import_told: false} = row) do
    [
      %{
        role: :system,
        content:
          Prompt.render!("imported", %{
            source: row.import_source,
            attestation: attestation_text(row.import_attestation),
            translated: translated_text(row.import_translated),
            not_transferred:
              not_transferred_text(row.import_not_transferred, row.import_reasons || %{})
          }),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  defp import_notice(_row), do: []

  # The platform's restarts since this conversation last spoke (brain#63,
  # gaia#21): told once, on its first turn after them, recorded with the
  # turn, so a turn cut off by a restart is never read as her own
  # breakage. Derived from the record alone: a conversation whose last
  # message comes after the boot has been told.
  # The mark a told notice moves, or nil when nothing was told.
  defp through({_line, mark}, false), do: mark
  defp through(_untold, _guarded?), do: nil

  defp reacts_notice(nil), do: []

  defp reacts_notice({line, _through}),
    do: [%{role: :system, content: line, sent_at: Clock.now(), actor: Actor.platform()}]

  defp restart_notice(resident_id, session_key) do
    with {[last], _total} <- Kumbukumbu.latest(resident_id, session_key, 1),
         [_ | _] = boots <- Boots.since(last.sent_at) do
      zone = Local.zone(resident_id)

      [
        %{
          role: :system,
          content:
            "# Since this conversation last spoke\n\n" <>
              Enum.map_join(
                boots,
                "\n",
                &Boots.line(&1, Local.stamp(zone, &1.booted_at))
              ),
          sent_at: Clock.now(),
          actor: Actor.platform()
        }
      ]
    else
      _none -> []
    end
  end

  defp attestation_text("held"),
    do: "the attestation held: the records are the ones the repository's last commit signed"

  defp attestation_text("failed"),
    do:
      "the attestation did not hold: the records differ from what the repository's last commit signed, and nobody has said why"

  defp attestation_text(_none),
    do: "there was no attestation to check: the repository was not backed up by Oneiroi before"

  # What the import made into this platform's records from the source
  # platform's (agathos-daimon#30), in the order a reader looks for
  # them; a kind with none is not named.
  @translated [
    {"sessions", "conversations, as sessions of kind imported, searchable as any transcript"},
    {"messages", "messages in them"},
    {"bookmarks", "bookmarks, with their pins and tags"},
    {"tags", "tags"},
    {"positions", "positions, with their chains"},
    {"disputes", "disputes, with how each was settled"},
    {"predictions", "predictions"},
    {"nights", "nights the judge read there, which are not judged again here"},
    {"notes", "notes, as journal entries on the days they were written"},
    {"seeds", "seeds, open in your seedbed on the days you planted them"}
  ]

  defp translated_text(%{"source" => source, "counts" => counts}) when is_map(counts) do
    parts =
      for {key, words} <- @translated, (n = Map.get(counts, key, 0)) > 0, do: "#{n} #{words}"

    if parts == [],
      do: "",
      else:
        ". From #{source}'s records, made into this platform's own: " <> Enum.join(parts, "; ")
  end

  defp translated_text(_none), do: ""

  defp not_transferred_text([], _reasons), do: ""

  # Each with its reason where the import gave one (sima-qian#22).
  defp not_transferred_text(names, reasons),
    do:
      ". What did not transfer, and sits in the repository as files nothing here reads: " <>
        Enum.map_join(names, ", ", fn name ->
          case Map.get(reasons, name) do
            nil -> name
            reason -> "#{name} (#{reason})"
          end
        end)

  # The lapse is told honestly, once, under what policy (spec §6.11):
  # orientation without impersonation.
  defp lapse_notice(%{told: false} = lapse, zone) do
    [
      %{
        role: :system,
        content:
          Prompt.render!("lapsed", %{
            model: lapse.model,
            free_time: Money.to_usd(lapse.free_time_nanos_week || 0),
            term_days: lapse.term_days,
            lapsed_at: lapse.lapsed_at && Local.day(zone || "Etc/UTC", lapse.lapsed_at)
          }),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  defp lapse_notice(_lapse, _zone), do: []

  @doc """
  An adapter's session prefix (spec §8, brain#42): the prompt, the
  identity files and the contract, by the same function the turn's
  assembly opens with, then the runtime's note when the runtime has one
  (`runtime` names a prompt file under `priv/prompts/`, or nil). Each
  entry is a section as the assembly builds it: a label, the system
  message and the injection a turn records for it. Nothing is read
  against a session, and nothing is recorded.
  """
  @spec adapter_prefix(map(), String.t(), String.t() | nil) :: [map()]
  def adapter_prefix(row, resident_id, runtime) do
    prefix_sections(row, %{resident_id: resident_id}) ++ runtime_section(row, runtime)
  end

  @doc """
  An adapter's turn (spec §8, brain#42): `prepare/6` and the assembly's
  two halves as a platform turn runs them, against the witness's words
  in the session's room, with the resident's actor (no model: the
  runtime's model is the runtime's), so the madeleine and the vector lane
  run and bill as a turn's do. What a platform turn would then send to
  its model is returned for the adapter instead: the prefix (to compare
  with what the session holds), the per-turn sections, the index's
  near-misses, the capacity alarm and the once-only notices this runtime
  can truthfully be told. Of those notices only the import's is: the
  lapse, the change of model and the letters to the next instance each
  speak of the platform's own model, which an adapter's turn does not
  run, so they stay owed to the platform's next turn. Nothing is
  recorded here; `Oneiroi.Brain.Adapter` records what it hands over.
  """
  @spec adapter_turn(
          map(),
          String.t(),
          String.t(),
          String.t(),
          Actor.t(),
          String.t(),
          String.t() | nil
        ) ::
          map()
  def adapter_turn(row, resident_id, session_key, text, %Actor{} = actor, turn_ref, runtime) do
    turn =
      row
      |> prepare(resident_id, session_key, text, actor, [])
      |> Map.merge(%{turn_ref: turn_ref, resident: Actor.new(:resident, resident_id)})

    prefix = prefix_sections(row, turn)
    {sections, index} = turn_sections(row, turn, text)

    notices =
      turn
      |> notice_injections()
      |> Enum.zip(turn.notice_kinds)
      |> Enum.filter(fn {_injection, kind} -> kind == :import end)
      |> Enum.map(&elem(&1, 0))

    %{
      turn_ref: turn_ref,
      started_at: turn.started_at,
      prefix: prefix ++ runtime_section(row, runtime),
      sections: sections,
      near_misses: Plugins.Index.near_misses(index),
      capacity: capacity_alarm(prefix),
      notices: notices
    }
  end

  # The runtime's note (brain#42): how the platform's words read where
  # the runtime is not the platform's own loop, from its prompt file.
  defp runtime_section(_row, nil), do: []

  defp runtime_section(row, runtime) do
    section(
      "runtime",
      Prompt.render!(runtime, %{name: row.name}),
      "how the platform's context reads under this adapter's runtime (spec §8): the tools' names there, and where the per-turn parts arrive"
    )
  end

  @doc false
  # Public for the compaction's own calls, which assemble the same way.
  def assemble(row, turn, text) do
    %{messages: messages, injections: injections} = build(row, turn, text)
    {messages, injections}
  end

  # The one assembly (spec §5): the sections in order, the injections the
  # turn records, the messages the model is sent. A real turn, a trial
  # and the witness's preview all come through here (brain#41).
  defp build(row, turn, text) do
    count = Config.fetch!(:brain, :transcript_messages)
    {rest, index} = turn_sections(row, turn, text)
    sections = prefix_sections(row, turn) ++ rest ++ c0_section(turn)
    keep_sections(turn, sections)

    # The inline stamps (brain#58) only under BRAIN_HISTORY_STAMPS (#59).
    zone = History.zone(turn.resident_id)

    {rows, earlier, reason} = window(turn, count)
    {sections, rows, withheld} = for_audience(turn, sections, rows)
    note_labelled(turn, sections)
    history = earlier ++ History.messages(rows, zone)

    transcript = %{
      label: "transcript",
      tokens: history |> Enum.map(&tokens(&1.content)) |> Enum.sum(),
      reason: reason
    }

    injections =
      Enum.map(sections, &Map.merge(&1.injection, fingerprint(&1))) ++
        Plugins.Index.near_misses(index) ++ capacity_alarm(sections) ++ [transcript]

    # The opening carries its own time, as the history does (brain#58):
    # the turn's start, which is when it is captured as said. A trial's
    # prompt is no message said at a time, and goes bare, the same for
    # every model it is put to.
    said =
      if Map.get(turn, :mode) == :trial,
        do: %{},
        else: %{sent_at: Map.get(turn, :started_at) || Clock.now()}

    opening = %{
      role: opening_role(Map.get(turn, :as, :user)),
      content: History.stamp(said, zone) <> text
    }

    # The turn's notices (a lapse, a model change, the letters from the
    # instance before, an import) are captured ahead of the opening and
    # shown to the model on this same turn, after the history: a letter
    # to the incoming instance read a turn late is read by the instance
    # after the one it was for.
    notices = turn |> Map.get(:notices, []) |> Enum.map(&%{role: :system, content: &1.content})

    # A batch's earlier messages (brain#66), each with its own time.
    batched =
      for m <- Map.get(turn, :earlier, []),
          do: %{role: :user, content: History.stamp(%{sent_at: m.sent_at}, zone) <> m.content}

    messages =
      (sections |> Enum.map(& &1.message) |> Enum.reject(&is_nil/1)) ++
        history ++ notices ++ withheld ++ batched ++ [opening]

    # What sat between the sections and the history, and the whole of
    # what the model was sent, fingerprinted as the sections are
    # (kumbukumbu#120).
    injections =
      injections ++
        [
          digest_of(
            "withheld",
            notices ++ withheld,
            "the withheld markers and the turn's notices, as sent"
          ),
          digest_of("context", messages, "everything the model was sent for this turn, in order")
        ]

    %{sections: sections, injections: injections, messages: messages}
  end

  # A turn's input, fingerprinted (kumbukumbu#120; the witness, 2026-11-29,
  # after a corrupted wake could be ruled out only by elimination): each
  # piece's length and the SHA-256 of exactly what the model was sent, so
  # its input can be shown to be what it should have been without its
  # words kept where they were not before.
  defp fingerprint(%{label: label} = section) do
    text =
      case section do
        %{message: %{content: content}} when is_binary(content) -> content
        _no_message -> ""
      end

    %{label: label, chars: String.length(text), digest: sha256(text)}
  end

  defp digest_of(label, messages, reason) do
    text = Enum.map_join(messages, "\n", &"#{&1.role}: #{plain(&1.content)}")
    %{label: label, tokens: 0, reason: reason, chars: String.length(text), digest: sha256(text)}
  end

  defp sha256(text), do: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)

  # A message's content as text: a string as itself, anything richer (an
  # attachment's parts) as its term, so the digest is stable either way.
  defp plain(content) when is_binary(content), do: content
  defp plain(content), do: inspect(content)

  # A section of pieces (kumbukumbu#111: the journal by its rows, the
  # timeline and the bookmark lanes by their lines) is decided piece by
  # piece; one that carries its own labels (kumbukumbu#84) by them.
  defp assembled_name(%{pieces: pieces, label: label, message: %{content: text}})
       when is_list(pieces),
       do: {label, {:pieces, pieces}, text}

  defp assembled_name(%{labels: labels, label: label, message: %{content: text}})
       when is_list(labels),
       do: {label, labels, text}

  defp assembled_name(section), do: section.label

  # Such a section, once in her context, is in the turn's ledger by its
  # labels (kumbukumbu#84). A trial keeps nothing.
  defp note_labelled(%{mode: :trial}, _sections), do: :ok

  defp note_labelled(turn, sections) do
    for %{pieces: pieces, label: label} <- sections,
        is_list(pieces),
        do: Kumbukumbu.note_pieces(turn.resident_id, Map.get(turn, :turn_ref), label, pieces)

    for %{labels: labels, label: label, message: %{content: text}} = s <- sections,
        not is_list(Map.get(s, :pieces)),
        is_list(labels),
        do:
          Kumbukumbu.note_read_labelled(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "section/" <> label,
            label,
            labels,
            text
          )
  end

  # The words of the sections that may hold restricted material, kept for
  # the turn's disclosure review (kumbukumbu#82): a delivery its ledger
  # holds back is judged against what the turn was actually given. A
  # trial delivers nothing and keeps nothing.
  defp keep_sections(%{mode: :trial}, _sections), do: :ok

  defp keep_sections(turn, sections) do
    names = Kumbukumbu.restricted_sections()

    texts =
      for %{label: label, message: %{content: text}} <- sections,
          label in names,
          is_binary(text),
          into: %{},
          do: {label, text}

    Kumbukumbu.note_sections(turn.resident_id, Map.get(turn, :turn_ref), texts)
  end

  # A turn whose answer goes past the dyad (kumbukumbu#81, the soft path):
  # what that audience may not hear is left out of her context before she
  # composes, and one line tells her what, by citation and domain, so she
  # knows what she is not holding. Her own conversations, and a turn with
  # no audience, are assembled whole.
  defp for_audience(%{audience: %{kind: kind} = audience} = turn, sections, rows)
       when kind not in ["dyad", "conversation"] do
    kept =
      Kumbukumbu.assemble_for(
        turn.resident_id,
        turn.session_key,
        turn.turn_ref,
        audience,
        Enum.map(sections, &assembled_name/1),
        rows
      )

    note =
      case kept.withheld do
        [] ->
          []

        lines ->
          [
            %{
              role: :system,
              content:
                Prompt.render!("audience_withheld", %{
                  audience: "#{audience.kind}:#{audience.id}",
                  lines: Enum.map_join(lines, "\n", &("- " <> &1)),
                  decision: kept.decision
                })
            }
          ]
      end

    # Her soul is given whole; what her annotations keep from this
    # audience is guidance, never a withhold (kumbukumbu#91).
    guidance =
      case kept.soul_guidance do
        [] ->
          []

        lines ->
          [
            %{
              role: :system,
              content:
                Prompt.render!("soul_guidance", %{
                  audience: "#{audience.kind}:#{audience.id}",
                  lines: Enum.map_join(lines, "\n", &("- " <> &1))
                })
            }
          ]
      end

    sections =
      for s <- sections, s.label in kept.sections, do: cut(s, Map.get(kept.cut, s.label, []))

    {sections, kept.rows, note ++ guidance}
  end

  defp for_audience(_turn, sections, rows), do: {sections, rows, []}

  # The pieces this audience may not hear, cut out of their section's
  # words (kumbukumbu#111): the rest of the section stays.
  defp cut(section, []), do: section

  defp cut(%{pieces: pieces, message: %{content: text} = message} = section, refs) do
    {held, kept} = Enum.split_with(pieces, &(&1.ref in refs))
    text = Enum.reduce(held, text, &String.replace(&2, &1.text <> "\n", "", global: false))
    text = Enum.reduce(held, text, &String.replace(&2, &1.text, "", global: false))
    %{section | pieces: kept, message: %{message | content: text}}
  end

  # The transcript's window. Compacted (brain#60's `on`): the messages
  # since the session's compaction, under its summary. Truncated (`off`,
  # the default): the last `count` messages whole, and when earlier ones
  # exist, a line before them saying how many and where to read them.
  defp window(turn, count) do
    if Config.fetch!(:brain, :compaction) do
      rows = Kumbukumbu.recent(turn.resident_id, turn.session_key, count)

      {rows, [],
       "the last #{length(rows)} messages of this session since its compaction, of at most #{count}, estimated at four bytes a token"}
    else
      {rows, total} = Kumbukumbu.latest(turn.resident_id, turn.session_key, count)
      before = total - length(rows)

      earlier =
        if before > 0,
          do: [
            %{
              role: :system,
              content:
                Prompt.render!("transcript_earlier", %{
                  before: before,
                  session: turn.session_key,
                  from: max(before - 30, 0)
                })
            }
          ],
          else: []

      {rows, earlier,
       "the last #{length(rows)} of this session's #{total} messages, whole (truncated, brain#60; no summary), estimated at four bytes a token"}
    end
  end

  # The always-loaded prefix (brain#12, #27): the prompt, the identity
  # files and the contract, the same for every turn of a session until a
  # file or the contract changes. An adapter's session gives it once, at
  # its start (`adapter_prefix/3`), so the turn's assembly is this and
  # `turn_sections/3`, in that order, and nothing else.
  defp prefix_sections(row, turn) do
    {prompt, files} = prefix(row, turn)

    section(
      "prompt",
      prompt.content,
      "the brain's prompt file with the resident's name, estimated at four bytes a token"
    ) ++
      Enum.flat_map(files, fn {name, content} ->
        section(
          name,
          "# " <> name <> "\n\n" <> content,
          "the identity file as last written (spec §6.2), estimated at four bytes a token"
        )
      end) ++
      section(
        "contract",
        Oneiroi.AgathosDaimon.contract_text(turn.resident_id),
        "the dyad contract and its limits (spec §6.12, §5 P2): in the always-loaded prefix, never scored, budgeted, decayed or compacted, read fresh on this turn so a renegotiation lands on the next turn"
      ) ++
      (Plugins.prefix()
       |> Plugins.active(turn)
       |> Enum.flat_map(& &1.sections(turn, %{})))
  end

  # What is assembled against this turn's words in this session's room:
  # where this conversation is, the index and every section after the
  # prefix, with the index itself for its near-misses.
  defp turn_sections(_row, turn, text) do
    # The turn's words are embedded once, for the ranked index and the
    # madeleine both (kumbukumbu#46).
    vector = memory_query(turn, text)
    # Ranked memory off (agathos-daimon#34): no vector, so the index falls
    # back to time order; the madeleine still reads the turn's words.
    ranked = Oneiroi.AgathosDaimon.switch_on?(turn.resident_id, "ranked_memory")
    index = Kumbukumbu.ranked_index(turn.resident_id, turn.session_key, ranked && vector)
    {session, _count} = session_of(turn)
    summary = session && session.summary
    ctx = %{text: text, vector: vector, index: index, session: session}

    # The slots in their order (brain#68): each a plugin, save the two
    # sealed sections that sit among them, where this conversation is
    # and a compaction summary.
    sections =
      Plugins.layout()
      |> Plugins.active(turn)
      |> Enum.flat_map(fn
        :where ->
          where_section(turn, session) ++ domain_section(turn, session)

        :summary ->
          section(
            "summary",
            summary && Config.fetch!(:brain, :compaction) && @summary_header <> summary,
            "the compaction summary, machine-state in the machinery's register and never the resident's words (spec §5, §1.13), covering this session through store sequence #{session && session.compacted_through}"
          )

        plugin ->
          Plugins.sections(plugin, turn, ctx)
      end)

    {sections, index}
  end

  # The domain this conversation is in now (P23-R1, kumbukumbu#72), so
  # she never answers inside a line she cannot see: named while it is
  # one, silent in the common room.
  defp domain_section(%{mode: :trial}, _session), do: []
  defp domain_section(%{mode: :oracle}, _session), do: []
  defp domain_section(_turn, nil), do: []

  defp domain_section(turn, session) do
    case Kumbukumbu.domain_now(turn.resident_id, session.key) do
      nil ->
        []

      %{person: person, domain: domain} ->
        section(
          "domain",
          Prompt.render!("domain_now", %{
            domain: domain,
            whose: whose(turn, person),
            covers: covers(turn.resident_id, person, domain)
          }),
          "the domain this conversation is in now (kumbukumbu#72): #{domain}, as last named"
        )
    end
  end

  # What the domain covers, where its agreement says (agathos-daimon#62).
  defp covers(resident_id, person, domain) do
    case Oneiroi.AgathosDaimon.domain_descriptions(resident_id)[{person, domain}] do
      nil -> ""
      text -> " It covers: #{text}"
    end
  end

  defp whose(turn, "resident:" <> id) when id == turn.resident_id, do: "your own life"

  defp whose(turn, "account:" <> id) do
    case Oneiroi.AgathosDaimon.fetch(turn.resident_id) do
      {:ok, %{account_id: ^id}} -> "your witness's life"
      _other -> "another person's life"
    end
  end

  defp whose(_turn, _person), do: "another's life"

  # C0, rendered at her freeze, for a succession's trial (janus#13): the
  # fork's memory holds her life, never her choosing.
  defp c0_section(%{mode: :trial, c0: bundle}) when is_binary(bundle) and bundle != "",
    do:
      section(
        "c0",
        Prompt.render!("succession_c0", %{bundle: bundle}),
        "C0 (janus#13): what she chose as what matters, frozen before any candidate was asked, rendered whole"
      )

  defp c0_section(_turn), do: []

  defp where_section(%{mode: :trial}, _session), do: []
  defp where_section(%{mode: :oracle}, _session), do: []

  defp where_section(turn, %{kind: "adapter"} = session) do
    others = Enum.reject(Kumbukumbu.open_now(turn.resident_id), &(&1.key == session.key))
    runtime = Kumbukumbu.Conversation.runtime_name(session.runtime, session.adapter)

    section(
      "where",
      Prompt.render!("where_adapter", %{
        runtime: runtime,
        folder: folder_phrase(session.label),
        open: open_line(others, session),
        turn: turn.turn_ref
      }),
      "where this conversation is (kumbukumbu#42): #{runtime}, the folder by its base name, #{length(others)} other conversations open now by name alone, and this turn's ref for the memory tools"
    )
  end

  defp where_section(turn, %{kind: "main"} = session) do
    others =
      turn.resident_id
      |> Kumbukumbu.open_now()
      |> Enum.reject(&(&1.key == session.key or &1.kind == "main"))

    if others == [],
      do: [],
      else:
        section(
          "where",
          Prompt.render!("where_chat", %{open: open_list(others, session)}),
          "the other conversations open now (kumbukumbu#42): #{length(others)}, by runtime and folder base name alone, none of their words"
        )
  end

  defp where_section(_turn, _session), do: []

  defp folder_phrase(nil), do: "in a folder it did not name"
  defp folder_phrase(label), do: "in the folder #{label}"

  defp open_line([], _session), do: "Nothing else is open right now."

  defp open_line(others, session),
    do: "Open right now besides this one: #{open_list(others, session)}."

  defp open_list(others, session) do
    now = Clock.now()

    Enum.map_join(others, "; ", fn o ->
      name =
        if o.kind == "main",
          do: "your Oneiroi chat",
          else:
            "#{Kumbukumbu.Conversation.runtime_name(o.runtime, o.adapter)} #{folder_phrase(o.label)}"

      same =
        if o.kind != "main" and o.label != nil and o.label == session.label,
          do: ", another conversation in this same folder",
          else: ""

      "#{name}#{same} (#{when_line(o, now)})"
    end)
  end

  defp when_line(%{in_flight: true}, _now), do: "a turn in flight"

  defp when_line(%{last_at: at}, now) do
    case div(max(DateTime.diff(now, at, :second), 0), 60) do
      0 -> "last spoken in under a minute ago"
      1 -> "last spoken in a minute ago"
      n -> "last spoken in #{n} minutes ago"
    end
  end

  # The capacity alarm (spec §5, P9): the always-loaded prefix (the
  # prompt, the identity files, the contract) against the model's window,
  # flagged on the turn at the configured share. A successful write is
  # not an arrival, and a tail the model never loads tells nobody.
  # The file names are read at the call: a module attribute would make
  # the resident system a compile-time dependency of the brain, which
  # the compile-connected ratchet refuses.
  defp capacity_alarm(sections) do
    limit = Config.fetch!(:brain, :context_tokens)
    percent = Config.fetch!(:brain, :capacity_alarm_percent)
    prefix = ["prompt", "contract", "AGENTS.md" | Oneiroi.AgathosDaimon.identity_files()]

    used =
      sections
      |> Enum.filter(&(&1.label in prefix))
      |> Enum.map(& &1.injection.tokens)
      |> Enum.sum()

    if used * 100 >= percent * limit do
      Logger.warning("brain prefix at #{used} of #{limit} tokens, over the #{percent}% alarm")

      [
        %{
          label: "capacity",
          tokens: used,
          reason:
            "the always-loaded prefix is #{used} tokens of a #{limit}-token window, at or over the #{percent}% alarm (spec §5, P9): the identity files or the contract need trimming before the tail stops arriving"
        }
      ]
    else
      []
    end
  end

  @doc false

  defp opening_role(:note), do: :system
  defp opening_role(_as), do: :user

  # The madeleine (spec §6.3, P10): one adjacent, unheard bookmark for
  # the turn's words, with the resident's actor for the embedding; a
  # turn without one (the assembly read in a test) asks nothing.
  # The turn's words as a vector (kumbukumbu#46): none in a preview,
  # which calls no model; a trial's bills as the trial's reads do.
  defp memory_query(%{mode: :preview}, _text), do: nil

  defp memory_query(%{mode: :trial} = turn, text) do
    {actor, opts} = Map.pop!(trial_reads(turn), :actor)
    Kumbukumbu.memory_query(turn.resident_id, text, actor, Map.to_list(opts))
  end

  defp memory_query(%{resident: %Oneiroi.Actor{} = actor} = turn, text),
    do: Kumbukumbu.memory_query(turn.resident_id, text, actor, [])

  defp memory_query(_turn, _text), do: nil

  # The month after first contact (spec §6.2): the resident is told its
  # seed is still settling and proposals are presumed welcome; a line in
  # the prompt and never a gate.
  defp formation(%{formation_until: %DateTime{} = until} = row) do
    if DateTime.compare(Clock.now(), until) == :lt,
      do:
        " Your seed is still settling: until #{Local.day(row_zone(row), until)} your witness's proposals are presumed welcome unless they cross what your seed itself holds; you still decide each one.",
      else: ""
  end

  defp formation(_row), do: ""

  defp row_zone(%{timezone: zone}) when is_binary(zone), do: zone
  defp row_zone(_row), do: "Etc/UTC"

  # A fixture (spec §12, P40; brain#36) is machinery: its own short
  # prompt with no person-first lines, no formation month and no
  # identity files, AGENTS.md included, because each of those addresses
  # a person and a fixture is not one.
  defp prefix(%{kind: "fixture"} = row, _turn),
    do: {Prompt.message("fixture_brain", %{name: row.name}), []}

  defp prefix(row, turn) do
    {Prompt.message("brain", %{
       name: row.name,
       formation: formation(row),
       stamps: History.stamps_line()
     }), Oneiroi.AgathosDaimon.identity_context(turn.resident_id)}
  end

  defp session_of(turn) do
    case Kumbukumbu.uncompacted(turn.resident_id, turn.session_key) do
      {:ok, session, count} -> {session, count}
      _other -> {nil, 0}
    end
  end

  defp public_message(m) do
    %{
      role: m.role,
      content: m.content,
      sent_at: m.sent_at,
      actor: %{kind: m.actor.kind, id: m.actor.id, model: m.actor.model},
      refusal: Map.get(m, :refusal, false)
    }
  end

  defp stop_assigns(%Nisaba.Error{details: details}) do
    %{
      purpose: Keyword.get(details, :purpose, "chat"),
      period: Keyword.get(details, :period, "month")
    }
  end

  # The provider's own words, by the one rule `Nisaba.Error.text/1` keeps
  # (brain#39).
  defp failure_reason(error), do: Nisaba.Error.text(error)

  @doc "An injection's reason cut to its column's width (the helper lives with the plugins)."
  defdelegate fit(reason), to: Oneiroi.Brain.Plugin

  @doc "A text's size in tokens, estimated at four bytes a token."
  defdelegate tokens(text), to: Oneiroi.Brain.Plugin

  # What the turn is doing now (brain#45), for the client's status line:
  # `thinking` before each model call, `tool` with its name before each
  # call to one. Streamed words say `writing` by themselves.
  defp status(turn, what, detail) do
    # Kept for a view that tells working from hung (brain#119); a trial
    # is no conversation's.
    unless Map.get(turn, :mode) == :trial,
      do: Progress.note(turn.resident_id, turn.session_key, turn.turn_ref, what, detail)

    broadcast(turn.resident_id, turn.session_key, {:status, turn.turn_ref, what, detail})
  end

  def broadcast(resident_id, session_key, payload),
    do: PubSub.broadcast(:brain, :session, {resident_id, session_key, payload})
end
