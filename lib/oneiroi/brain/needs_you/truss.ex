defmodule Oneiroi.Brain.NeedsYou.Truss do
  @moduledoc """
  The daemon offline with a letter held for one of her coder's
  conversations is an entry per held letter, standing until the daemon
  is back or the letter is read; a wake that found the wrong target (or
  no session) is an entry per conversation, standing until a later wake
  there is typed (truss#5); a null-key wake's is never that entry.

  A step handed off with no conversation open whose start failed, or
  whose primary has no daemon registered at all, is one entry of its own,
  `truss_start_needed`, naming the machine and the command that starts
  her coder, with Try again (truss#10). Derived, never stored: it shows
  while the start is parked (or there is no daemon) and a step waits
  pending, and goes by itself once her primary's conversation opens.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Truss

  @impl true
  def stages,
    do: [
      %{kind: "truss_offline", screen: "settings"},
      %{kind: "truss_wrong_target", screen: "settings"},
      %{kind: "truss_start_needed", screen: "settings"}
    ]

  @impl true
  def entries(resident_id),
    do: offline(resident_id) ++ wrong(resident_id) ++ start_needed(resident_id)

  defp offline(resident_id) do
    for %{daemon: d, coder: c, letter: letter, held: held} <- Truss.offline_holds(resident_id) do
      %Entry{
        kind: "truss_offline",
        ref: "#{d.token_hash}:#{c.runtime}:#{letter}",
        since: d.since,
        screen: "settings",
        about: %{machine: d.machine, since: d.since, held_letters: held}
      }
    end
  end

  defp wrong(resident_id) do
    for {w, d} <- Truss.wrong_targets(resident_id) do
      %Entry{
        kind: "truss_wrong_target",
        ref: w.wake_id,
        since: w.answered_at || w.sent_at,
        screen: "settings",
        about: %{
          machine: d && d.machine,
          slug: w.slug,
          runtime: w.runtime,
          session_key: w.session_key
        }
      }
    end
  end

  defp start_needed(resident_id) do
    case Truss.start_needed(resident_id) do
      %{} = s ->
        [
          %Entry{
            kind: "truss_start_needed",
            ref: "start-needed:" <> resident_id,
            since: s.since,
            screen: "settings",
            about: %{
              machine: s.daemon && s.daemon.machine,
              slug: s.slug,
              runtime: s.runtime,
              command: "oneiroi-#{s.runtime} #{s.slug}",
              reason: Atom.to_string(s.reason),
              held_letters: s.held
            }
          }
        ]

      nil ->
        []
    end
  end
end
