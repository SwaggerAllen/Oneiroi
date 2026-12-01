defmodule Oneiroi.Brain.NeedsYou.Succession do
  @moduledoc """
  A succession's parts that wait on the witness (janus#29; the witness,
  2026-11-26: succession alerts go to the top of the bell): his envelope
  and the backup repository before anything can rest on them; runs to
  judge; his results to mark ready; the room; her question to the panel;
  his goodbye; and his mark, when his seat holds shut her question set's
  close or her freeze (janus#48), once a version. Each opens the
  succession on its page. Every entry is a declared step's (janus#84),
  read through `Oneiroi.Janus.bell/3`; this only makes them entries.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Janus

  @kinds ~w(succession_envelope succession_backup succession_ready succession_judge succession_results succession_room succession_question succession_goodbye succession_screening_failed)

  @impl true
  def stages, do: Enum.map(@kinds, &%{kind: &1, screen: "succession"})

  @impl true
  def entries(resident_id) do
    with %{} = row <- Janus.succession(resident_id),
         {:ok, %{account_id: account}} when is_binary(account) <-
           AgathosDaimon.fetch(resident_id) do
      Janus.bell(row, "witness:#{account}", &entry/2)
    else
      _none -> []
    end
  end

  defp entry(bell, row),
    do: %Entry{
      kind: bell.kind,
      ref: bell.ref || row.episode,
      since: bell.since || row.proposed_at,
      screen: "succession",
      about: %{page: bell.page, words: bell.words, dry_run: row.dry_run == true}
    }
end
