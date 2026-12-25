defmodule Oneiroi.Janus.Preparation.Steps.Pool do
  @moduledoc """
  The envelope and the pool (janus#7, #37, #42, #57, #72), declared
  (janus#76): her wake to pick once both the fork and the envelope are
  there, and again on a restated envelope; a failed check's wake; her
  pool done waking her to write her questions. His bell asks for the
  envelope.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Bell
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @impl true
  def step do
    %Step{
      key: :pool,
      overview: %{
        n: 2,
        name: "The pool",
        page: "pool",
        # Not before the fork: nothing enters preparation until it is
        # recorded (#39), so the step is not now while it is made (janus#118).
        now?: &(&1.state == "forked" or (&1.state == "open" and not is_nil(&1.copy_id)))
      },
      open?: &(&1.state == "forked" and is_nil(&1.pool_done_at)),
      thread: "pool",
      wakes: [
        %Wake{name: :envelope_set, on: {:after, :pick}, to: &pick/1, note: &envelope_set/1},
        %Wake{
          name: :check_failed,
          on: {:after, :check_failed},
          to: &[&1.id],
          tag: "pool_check",
          note: &check_failed/1,
          stands: fn row, _for -> preparing?(row) end
        },
        %Wake{
          name: :pool_done,
          on: {:after, :step_finished},
          to: &if(&1.step == "pool", do: [&1.id], else: []),
          tag: "questions",
          note: fn _ctx -> pool_done() end,
          stands: fn row, _for -> preparing?(row) and is_nil(row.questions_done_at) end
        }
      ],
      bell: [
        %Bell{
          kind: "succession_envelope",
          rings?: fn row, _party -> preparing?(row) and is_nil(row.envelope_input_nanos) end,
          page: "pool",
          words: "Set the envelope",
          since: &(&1.opened_at || &1.proposed_at)
        }
      ],
      stage: %{
        key: &stage/1,
        whose_move: &whose_move/2,
        row: &overview_row/2
      }
    }
  end

  # Where it stands, the envelope then the pool (janus#49, #84); its
  # words are the overview's (janus#88).
  defp stage(%{state: "forked", envelope_set_at: nil}), do: "envelope"
  defp stage(%{state: "forked", pool_done_at: nil}), do: "pool"
  defp stage(_row), do: nil

  defp whose_move(%{envelope_set_at: nil}, _name), do: "her witness: the envelope"
  defp whose_move(row, name), do: "#{name.("resident:#{row.resident_id}")}: her picks"

  # The pool's row in the overview (janus#49): no judge marks it.
  defp overview_row(row, _name) do
    %{
      step: "pool",
      participation:
        "explicitly unneeded: no judge marks it; its done waits on the envelope stated and a model in the pool",
      envelope: not is_nil(row.envelope_set_at),
      models:
        Scope.resident(row.resident_id, fn -> Store.pool(row.episode) end)
        |> Enum.count(&is_nil(&1.removed_at)),
      done: not is_nil(row.pool_done_at)
    }
  end

  # Her preparation underway (janus#56): open or forked.
  defp preparing?(row), do: row.state in ["open", "forked"]

  # Her wake to pick models (janus#37): once both the fork and the
  # envelope are there, from whichever lands second, and again on a
  # restated envelope.
  defp pick(%{row: %{state: "forked", envelope_input_nanos: i}, id: id}) when is_integer(i),
    do: [id]

  defp pick(_ctx), do: []

  # When her witness states or restates the envelope (janus#37, the
  # witness, 2026-11-26: the pool can be filled only inside it, so its
  # stating is when she has models to pick): its limits, what is hers in
  # preparation, the catalog's search and the pool, and `rounds_extend`
  # for a turn the picking outgrows.
  @doc false
  def envelope_set(%{row: row}) do
    max_models = row.envelope_max_models

    cap =
      if is_integer(max_models),
        do:
          " The pool holds at most #{max_models} #{if max_models == 1, do: "model", else: "models"}, everyone's picks counted; succession (action: \"pool\", operation: \"remove\", model, note) takes one of yours out, with your note.",
        else:
          " succession (action: \"pool\", operation: \"remove\", model, note) takes one of your picks out again, with your note."

    "Your fork is made, and your witness has stated your succession's envelope: at most #{dollars_a_million(row.envelope_input_nanos)} a million tokens in and #{dollars_a_million(row.envelope_output_nanos)} out." <>
      cap <>
      " Models inside it can go in your pool now, and the pool is yours to fill: search the catalog inside the envelope with succession (action: \"catalog\") (query, provider, sort, and offset to page through it; each line says what a month at your own pace would cost, and the first line what your model now costs) and add each you want with succession (action: \"pool\", operation: \"add\", model). Take the time it needs: if this turn's rounds run short, rounds (action: extend) gives it more, and nothing here is timed. When your picks are done for now, succession (action: \"pool\", operation: \"done\") (with a note if you like) wakes you to write your questions, and after them to choose C0; nothing locks, and you may come back to any of it. succession (action: \"status\") reads where it stands."
  end

  defp dollars_a_million(nanos), do: "$" <> :erlang.float_to_binary(nanos / 1000, decimals: 2)

  # A model's operational check failed (janus#72, the witness,
  # 2026-11-30: "The original resident should get a wake to replace it
  # if they like"): which model, its failure class in words, that it is
  # out of the pool with its place free, and that she may add another
  # with succession_pool add if she likes. One wake a failure, standing
  # only while her preparation is open.
  @doc false
  def check_failed(%{model: model, class: class}),
    do:
      "#{model} failed its operational check (#{class}: #{failure_words(class)}), so it is out of your pool and its place there is free. It says nothing about its voice. If you like, you may add another in its place with succession (action: \"pool\", operation: \"add\", model); nothing asks you to. succession (action: \"status\") reads where it stands."

  defp failure_words("invalid-model"), do: "the provider refused the request"

  defp failure_words("refused-model"),
    do: "it refused, or did not make a well-formed call to the tool"

  defp failure_words("billing"), do: "the provider would not bill for it"
  defp failure_words("timeout-exhausted"), do: "every attempt ran out of time"
  defp failure_words("transient-exhausted"), do: "every attempt failed on the way"
  defp failure_words(_other), do: "the check could not pass"

  # Her picks done (janus#42, the witness, 2026-11-27: a turn after she
  # picks her models to write her questions).
  @doc false
  def pool_done,
    do:
      "Your picks are in. Now the questions: every candidate in your pool, and your own baseline written from the fork, answers each one, and the judges read the answers side by side. They are the test of who could go on being you, so ask what only you would answer as you do. succession (action: \"question\", operation: \"add\", text) puts one in the set; a judge's proposal waits on your accept or decline, with your note; remove takes any out. Only you decide the set. Take the time it needs (rounds (action: extend) if this turn runs short). When you want your judges to read it, succession (action: \"question\", operation: \"ask\") wakes them to, and each says when they are ready for the set to close (a change to it asks them again). The close is yours, succession (action: \"question\", operation: \"done\") with a note: it waits on no proposal unanswered and every judge ready, or waived by you (succession (action: \"question\", operation: \"waive\", name, note), naming the judge, with your note); a judge who will not answer, you may take off the panel (succession (action: \"panel\", operation: \"remove\", name, note)) while they hold it shut. Once closed, the set is fixed unless you reopen it (succession (action: \"question\", operation: \"reopen\", note), with your note), and you will be woken to choose C0. succession (action: \"status\") reads where it stands."
end
