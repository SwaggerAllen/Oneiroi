defmodule Oneiroi.Sunna.Wake.ClosingText do
  @moduledoc """
  The one closing-text rule (sunna#137; the witness, 2026-12-03: "in the
  house and in mail, responding to a wake takes whatever text is printed
  at the end as a response, that should function for succession threads
  as well, using the same code if possible ... We've lost a lot of turns
  to failed remark calls"): what a woken turn's answer becomes.

  - **Already said.** When she answered during the wake herself (posted
    or passed in the turn's thread, replied or rested in the letter's),
    nothing more: her own act is the answer.
  - **Blank is a pass.** A wake whose very last message is not hers, or
    is empty (kumbukumbu#77's `closing_message/1`), passes: the caller
    says what a pass is (a round's turn ends `empty`; a letter gets no
    reply).
  - **Her words are posted.** Anything else is posted as her reply where
    the wake was for, by the caller's post: the house's thread, a
    succession's step thread, a letter's thread.
  - **A refused post is never silence.** It comes back to her, with her
    words and why, by the caller's `refused` (the house's
    `answer_refused`, the letter's `reply_refused`).

  House rounds, single turns and a succession's rounds (one engine,
  seshat#122) and the letters' wake (sunna#24) all settle here; where it
  posts and who it posts as stay each caller's (the letters' target rule,
  `reply_target/3`, is mail's own).
  """

  alias Oneiroi.Kumbukumbu

  @typedoc "What a caller does at each end: every function is the caller's."
  @type handlers :: %{
          required(:already?) => (-> boolean()),
          required(:post) => (String.t() -> :ok | {:ok, term()} | {:error, term()}),
          required(:refused) => (String.t(), term() -> term()),
          optional(:pass) => (-> term())
        }

  @doc "The wake's closing text (kumbukumbu#77): her very last message when hers and not blank, else nil."
  @spec text(term()) :: String.t() | nil
  def text(answer), do: Kumbukumbu.closing_message(answer)

  @doc """
  Settles a woken turn's answer by the one rule: `:already` (she answered
  in the wake herself), `:passed` (blank), `:posted`, or `{:refused,
  error}` once `refused` has told her.
  """
  @spec settle(term(), handlers()) :: :already | :passed | :posted | {:refused, term()}
  def settle(answer, %{already?: already?, post: post, refused: refused} = handlers) do
    cond do
      already?.() ->
        :already

      is_nil(text(answer)) ->
        _ = Map.get(handlers, :pass, fn -> :ok end).()
        :passed

      true ->
        words = text(answer)

        case post.(words) do
          {:error, error} ->
            _ = refused.(words, error)
            {:refused, error}

          _posted ->
            :posted
        end
    end
  end
end
