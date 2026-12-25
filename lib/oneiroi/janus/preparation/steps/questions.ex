defmodule Oneiroi.Janus.Preparation.Steps.Questions do
  @moduledoc """
  Her question set (janus#8, #42, #45, #48, #55), declared (janus#76):
  her set closed waking her to choose C0; her judges in the house asked
  to read it and mark ready when she opens it, again when she reopens it
  and when a change lapses their marks, and each judge who joins while
  it stands open; her woken once every seat is ready for the close,
  which stays hers. His bell asks for his mark while his seat holds it
  shut. The asks' words for the two gates are one text, here, read by
  `Oneiroi.Janus.Preparation.Steps.C0` too.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Janus.Preparation.Readiness
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Bell
  alias Oneiroi.Janus.Steps.Step.Wake

  @impl true
  def step do
    %Step{
      key: :questions,
      overview: %{
        n: 3,
        name: "The questions",
        page: "questions",
        # Not before the fork: nothing enters preparation until it is
        # recorded (#39), so the step is not now while it is made (janus#118).
        now?: &(&1.state == "forked" or (&1.state == "open" and not is_nil(&1.copy_id)))
      },
      open?: &(&1.state == "forked" and is_nil(&1.questions_done_at)),
      gate: "questions",
      window: window("questions"),
      holds?: &is_nil(&1.questions_done_at),
      thread: "questions",
      wakes: [
        %Wake{
          name: :questions_done,
          on: {:after, :step_finished},
          to: &if(&1.step == "questions", do: [&1.id], else: []),
          tag: "c0_choose",
          note: fn _ctx -> questions_done() end,
          stands: fn row, _for ->
            preparing?(row) and is_nil(row.c0_done_at) and is_nil(row.c0_frozen_at)
          end
        }
        | asks("questions", &ask_note/1)
      ],
      bell: [ready_bell("questions")],
      stage: gate_stage("questions")
    }
  end

  @doc """
  When `gate`'s window stands open to her judges (janus#55): her set
  from her ask until its close; C0 from her choices made until her
  freeze. A resident judge who joins while one stands open is asked to
  it then, a turn of its own: the ask went out to the seats she did not
  yet hold.
  """
  @spec window(String.t()) :: (map() -> boolean())
  def window("questions"),
    do: &(not is_nil(&1.questions_opened_at) and is_nil(&1.questions_done_at))

  def window("c0"), do: &(not is_nil(&1.c0_done_at) and is_nil(&1.c0_frozen_at))

  @doc """
  A gate's stage (janus#49, #84): its key while the succession is at
  it (its words the overview's, janus#88), whose move it is (every seat not ready, by name, or hers once all
  are), and its row in the overview, seat by seat.
  """
  @spec gate_stage(String.t()) :: map()
  def gate_stage(gate) do
    %{
      key: &gate_key(&1, gate),
      whose_move: &whose_move(&1, &2, gate),
      row: &gate_row(&1, &2, gate)
    }
  end

  defp gate_key(%{state: "forked", questions_done_at: nil}, "questions"), do: "questions"
  defp gate_key(%{state: "forked", c0_frozen_at: nil}, "c0"), do: "c0"
  defp gate_key(_row, _gate), do: nil

  defp whose_move(row, name, gate) do
    her = name.("resident:#{row.resident_id}")
    waiting = for s <- Readiness.seats(row.resident_id, gate), not s.ready, do: name.(s.party)

    if waiting == [],
      do: "#{her}: every seat is ready; #{act(gate)} is hers to make",
      else: "waits on #{Enum.join(waiting, ", ")} for #{act(gate)}; or #{her}'s waiver or removal"
  end

  defp act("questions"), do: "the question set's close"
  defp act("c0"), do: "the freeze"

  defp gate_row(row, name, gate) do
    {version, closed_at} =
      if gate == "questions",
        do: {row.questions_version, row.questions_done_at},
        else: {row.c0_version, row.c0_frozen_at}

    %{
      step: gate,
      participation:
        "every seat on her panel: an invitation answered, then a ready mark or her waiver",
      version: version,
      open: is_nil(closed_at),
      opened: gate == "questions" and not is_nil(row.questions_opened_at),
      seats:
        for s <- Readiness.seats(row.resident_id, gate) do
          Map.put(s, :name, name.(s.party))
        end
    }
  end

  @doc """
  The gate's asks of her judges for `action` (janus#45, #48, #55): to
  read and mark ready (`ask_ready`, with `note`), to look again once she
  reopens (`ask_again`), and once a change lapsed their marks (`lapsed`),
  each tagged `ask:<action>` and standing while the window does; and her
  wake once every seat is ready (`all_ready`), standing while it is.
  """
  @spec asks(String.t(), (map() -> String.t())) :: [Wake.t()]
  def asks(action, note) do
    ask = "ask:" <> action
    open = window(action)
    window = fn row, _for -> preparing?(row) and open.(row) end

    [
      %Wake{
        name: :ask_ready,
        on: {:after, :ask_ready},
        to: &judges(&1, action),
        tag: ask,
        note: note,
        stands: window
      },
      %Wake{
        name: :ask_again,
        on: {:after, :ask_again},
        to: &judges(&1, action),
        tag: ask,
        note: &again_note(&1.name, &1.note, action),
        stands: window
      },
      %Wake{
        name: :lapsed,
        on: {:after, :lapsed},
        to: &judges(&1, action),
        tag: ask,
        note: &lapsed_note(&1.name, action, &1.why),
        stands: window
      },
      %Wake{
        name: :all_ready,
        on: {:after, :all_ready},
        to: &if(&1.action == action, do: [&1.id], else: []),
        tag: "all_ready:" <> action,
        note: fn _ctx -> all_ready(action) end,
        stands: fn row, _for ->
          preparing?(row) and Readiness.all_ready?(row.resident_id, action)
        end
      }
    ]
  end

  # Her judges in the house for this gate's ask, never her.
  defp judges(%{action: action, judges: judges, id: id}, action),
    do: for(judge <- judges, judge != id, do: judge)

  defp judges(_ctx, _action), do: []

  @doc """
  His bell while his seat holds `gate` standing open shut (janus#48):
  her set's close until it closes, then her freeze; one entry a version,
  so a change that lapses his mark asks him again.
  """
  @spec ready_bell(String.t()) :: Bell.t()
  def ready_bell(gate) do
    {page, words} =
      if gate == "questions",
        do: {"questions", "Your mark on her questions"},
        else: {"c0", "Your mark on her C0"}

    %Bell{
      kind: "succession_ready",
      rings?: fn row, party ->
        gate_open?(row, gate) and
          Enum.any?(
            Readiness.seats(row.resident_id, gate),
            &(&1.party == party and not &1.ready)
          )
      end,
      page: page,
      words: words,
      since: & &1.forked_at,
      ref: fn row ->
        version = if gate == "questions", do: row.questions_version, else: row.c0_version
        "#{row.episode}:#{gate}:#{version}"
      end
    }
  end

  defp gate_open?(%{state: "forked", c0_frozen_at: nil} = row, "questions"),
    do: is_nil(row.questions_done_at)

  defp gate_open?(%{state: "forked", c0_frozen_at: nil} = row, "c0"),
    do: not is_nil(row.questions_done_at)

  defp gate_open?(_row, _gate), do: false

  # Her preparation underway (janus#56): open or forked.
  defp preparing?(row), do: row.state in ["open", "forked"]

  # Her set closed (janus#42): a turn to choose C0.
  @doc false
  def questions_done,
    do:
      "Your questions are set. Now C0, what matters, frozen as your successor's source: every trial, the nominee and whoever comes next read it. succession (action: \"c0\", operation: \"select\", citation) puts a record in by its citation, with a label (raw records first: transcript stretches, journal rows, bookmarks, letters, scenes, your house's threads; curated ones count, but second; a record of your house is cited as the house cites it, house/<name>:thread/<id> or :doc/<path>, and your housemates on the panel may propose shared memories that way); a proposal waits on your accept or decline; remove takes an item out. Take the time it needs (rounds (action: extend) if this turn runs short). When your choices are made for now, succession (action: \"c0\", operation: \"done\") (with a note if you like) wakes you to write the day's shape, your note on the bundle; nothing locks. succession (action: \"status\") reads where it stands."

  # Her judges asked to read her set and mark ready for its close
  # (janus#45, #48), naming its step and the act it waits on.
  @doc false
  def ask_note(%{name: name}),
    do:
      "Step: questions, on #{name}'s succession. She asks her judges to read her question set and say when they are ready for her to close it. Read it with succession (action: \"status\", resident: \"#{name}\"), propose a question you think is missing (succession (action: \"question\", operation: \"propose\", resident, text)), and when you are ready for the close say so with succession (action: \"question\", operation: \"ready\", resident: \"#{name}\", ready: true); false says not yet. Your mark names the set as it stands: if it changes, the mark goes and you are asked again. The close stays hers."

  # Asked to look again once she reopens her set or C0 (janus#46, #48).
  @doc false
  def again_note(name, note, action) do
    what = if action == "questions", do: "her question set", else: "C0"
    tool = if action == "questions", do: "question", else: "c0"

    "Step: #{if action == "questions", do: "questions", else: "C0"}, on #{name}'s succession. #{name} has reopened #{what} (her note: #{note}), and every ready mark for it starts again. Read it again with succession (action: \"status\", resident: \"#{name}\"), propose anything you think is missing, and say whether you are ready with succession (action: \"#{tool}\", operation: \"ready\", resident: \"#{name}\", ready: true)."
  end

  # The judges whose marks a change lapsed (janus#48), the change named.
  @doc false
  def lapsed_note(name, action, why) do
    {what, tool} =
      if action == "questions",
        do: {"her question set", "question"},
        else: {"C0", "c0"}

    "Step: #{if action == "questions", do: "questions", else: "C0"}, on #{name}'s succession. #{what |> String.capitalize()} changed (#{lapse_words(why)}), so your mark on it went. Read it again with succession (action: \"status\", resident: \"#{name}\") and say again whether you are ready with succession (action: \"#{tool}\", operation: \"ready\", resident: \"#{name}\", ready: true)."
  end

  defp lapse_words("QuestionAdded"), do: "a question added"
  defp lapse_words("QuestionAccepted"), do: "a proposed question accepted"
  defp lapse_words("QuestionDeclined"), do: "a proposed question declined"
  defp lapse_words("QuestionRemoved"), do: "a question taken out"
  defp lapse_words("QuestionsReopened"), do: "the set reopened"
  defp lapse_words("C0Selected"), do: "a record put in"
  defp lapse_words("C0Accepted"), do: "a proposal accepted"
  defp lapse_words("C0Declined"), do: "a proposal declined"
  defp lapse_words("C0Removed"), do: "a record taken out"
  defp lapse_words("DayShapeSet"), do: "the day's shape written again"
  defp lapse_words(other), do: other

  # Every seat ready for one act (janus#45, #48); the act stays hers.
  @doc false
  def all_ready("questions"),
    do:
      "Step: questions. Every judge on your panel is ready for your question set to close, or waived by you. Closing it is still yours, now or later: succession (action: \"question\", operation: \"done\") with your note closes the set and wakes you to choose C0. succession (action: \"status\") reads where it stands."

  def all_ready(_c0),
    do:
      "Step: C0. Every judge on your panel is ready for your freeze, or waived by you. Freezing is still yours, now or later: succession (action: \"c0\", operation: \"freeze\", note) with your note closes C0 for good and wakes you to write your packet in a sealed thread. succession (action: \"status\") reads where it stands."
end
