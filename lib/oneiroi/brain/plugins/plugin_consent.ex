defmodule Oneiroi.Brain.Plugins.PluginConsent do
  @moduledoc """
  Plugins as contract material, at the brain's edge (brain#68,
  agathos-daimon#37): the catalog says which plugins exist and their
  tier, the contract's record (`AgathosDaimon.PluginLedger`) says what
  was agreed, and this tells the other party. A change one party
  proposes is the other's to answer: the resident hears of the
  witness's by a letter to her chat, the witness of hers on his waiting
  list (brain#65). An installable plugin's off, either party's alone,
  is told the same way. Nothing here decides.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Plugins.Layout
  alias Oneiroi.Brain.Plugins.PluginCatalog
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  @doc """
  The catalog with the resident's state and the open proposals, for
  both parties' reads. A resident never read before has her memory
  slots carried over first; with `read_only: true` (a trial's read,
  janus#70) nothing is recorded, and they read as carried over.
  """
  @spec list(String.t(), keyword()) :: %{plugins: [map()], proposals: [map()]}
  def list(resident_id, opts \\ []) do
    states = Map.new(states(resident_id, Keyword.get(opts, :read_only, false)), &{&1.key, &1})

    plugins =
      for entry <- Layout.catalog(),
          do: audit(resident_id, with_state(entry, Map.get(states, entry.key)))

    # Plain maps, not the rows: the Plugins page encodes this, and a row
    # is no JSON (found in production 2026-11-21, the page down since the
    # first proposal of 11-19).
    proposals =
      for p <- AgathosDaimon.plugin_proposals(resident_id),
          do: p |> Map.from_struct() |> Map.delete(:__meta__)

    %{plugins: plugins, proposals: proposals}
  end

  @doc "Proposes a change to a plugin in the catalog; the other party is told. The proposal's number."
  def propose(resident_id, key, change, note, %Actor{} = actor) do
    with {:ok, entry} <- entry(key),
         {:ok, n} <-
           AgathosDaimon.propose_plugin(resident_id, key, entry.tier, change, note, actor) do
      tell(
        resident_id,
        actor,
        proposed_words(change, entry.name, key, n, note)
      )

      {:ok, n}
    end
  end

  @doc false
  def proposed_words(change, name, key, n, note),
    do:
      "proposes to #{change} the plugin #{name} (#{key}), as proposal ##{n}: #{note}. plugin (action: \"answer\") agrees or declines it, with your note."

  @doc "The other party answers a proposal; the proposer is told. An agreed install or removal of an installable plugin writes or removes its files."
  def answer(resident_id, number, agree, note, %Actor{} = actor) do
    with :ok <- AgathosDaimon.answer_plugin(resident_id, number, agree, note, actor),
         :ok <- if(agree, do: carry_out(resident_id, number), else: :ok) do
      word = if agree, do: "agreed to", else: "declined"
      tell(resident_id, actor, "#{word} plugin proposal ##{number}: #{note}")
      :ok
    end
  end

  @doc "Switches an installable plugin off at once (position #68); the other party is told."
  def switch_off(resident_id, key, note, %Actor{} = actor) do
    with {:ok, entry} <- entry(key),
         :ok <- AgathosDaimon.switch_plugin_off(resident_id, key, entry.tier, note, actor) do
      tell(resident_id, actor, "switched the plugin #{entry.name} (#{key}) off: #{note}")
      :ok
    end
  end

  @none %{installed: false, on: false, carried_over: false, changed_by: nil, changed_at: nil}

  defp with_state(entry, nil), do: Map.merge(entry, @none)

  defp with_state(entry, state),
    do:
      Map.merge(
        entry,
        Map.take(state, [:installed, :on, :carried_over, :changed_by, :changed_at])
      )

  defp states(resident_id, false) do
    _ = AgathosDaimon.plugins_on(resident_id, Layout.carried())
    AgathosDaimon.plugin_states(resident_id)
  end

  # As the carry-over would record them, recording nothing.
  defp states(resident_id, true) do
    case AgathosDaimon.plugin_states(resident_id) do
      [] ->
        for key <- Layout.carried(),
            do: %{
              key: key,
              installed: true,
              on: true,
              carried_over: true,
              changed_by: "platform",
              changed_at: nil
            }

      rows ->
        rows
    end
  end

  # What an agreed change does past the record (seshat#47): an
  # installable plugin's files written into her library on install, its
  # lockfile with them; removed on removal. A memory slot's change is the
  # record alone.
  defp carry_out(resident_id, number) do
    with %{tier: "installable", change: change, key: key} when change in ["install", "remove"] <-
           Enum.find(AgathosDaimon.plugin_proposals(resident_id), &(&1.number == number)),
         %{} = entry <- PluginCatalog.get(key) do
      job = Actor.new(:job, "plugins")

      write_or_remove(change, resident_id, key, entry, job)
    else
      _nothing_to_do -> :ok
    end
  end

  defp write_or_remove("install", resident_id, key, entry, job) do
    case Seshat.install_plugin_files(resident_id, key, entry.files, entry, job) do
      {:ok, _digest} -> :ok
      {:error, _} = failed -> failed
    end
  end

  defp write_or_remove("remove", resident_id, key, _entry, job),
    do: Seshat.remove_plugin_files(resident_id, key, job)

  # An installable plugin's audit (the spec's §4): its lockfile checked
  # against the copies by content, whether the catalog moved since it was
  # installed, and how often and when it was last in her context.
  defp audit(resident_id, %{tier: "installable", installed: true} = row) do
    %{pinned: pinned, found: found, files: files} = Seshat.plugin_files(resident_id, row.key)
    {shown, last} = Kumbukumbu.shown(resident_id, "plugin:" <> row.key)

    Map.put(row, :audit, %{
      files: map_size(files),
      pinned: pinned,
      verified: not is_nil(pinned) and pinned == found,
      found: found,
      update: is_binary(row[:digest]) and is_binary(pinned) and row.digest != pinned,
      shown: shown,
      last_shown: last
    })
  end

  defp audit(_resident_id, row), do: row

  defp entry(key) do
    case Layout.entry(to_string(key || "")) do
      nil -> {:error, Error.new(:brain_no_such_plugin, :brain_plugin_consent_unknown, key: key)}
      entry -> {:ok, entry}
    end
  end

  # The witness's act reaches her as a letter to her chat; hers reaches
  # him on his waiting list, which reads the proposals themselves.
  # The letter is his, as the act is: sent in his name.
  defp tell(resident_id, %Actor{kind: :witness} = witness, what) do
    _ =
      Kumbukumbu.send_letter(
        resident_id,
        nil,
        %{to: "Oneiroi chat", text: "Your witness " <> what},
        witness
      )

    :ok
  end

  defp tell(_resident_id, _actor, _what), do: :ok
end
