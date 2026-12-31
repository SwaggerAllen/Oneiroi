defmodule Oneiroi.Seshat.MemoryReports.MemoryReportLedger do
  @moduledoc """
  The memory door's aggregate (seshat#134 to #141), one stream a
  resident, `memory-reports-<resident_id>`. The service
  (`Oneiroi.Seshat.MemoryReports`) runs every check that reads other
  systems before a command gets here; this keeps who may do what, one
  filing per key, one notice per correction and per write, and the
  numbering.

  - A filing is the resident's, or the witness's for a correction of his
    own; a not-found is hers alone (seshat#134).
  - The same filing again (its key) records nothing: a retry or a restart
    never makes a second filing, notice or report (seshat#139).
  - A correction's notice goes to `notice_to`, the other party; a
    not-found makes none.
  - His correction of what is hers is a proposal; her acceptance makes
    the filing, his notice and the report, her decline nothing
    (seshat#137).
  - A notice is read only by its recipient's opening, once.
  """

  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.MemoryReports.Commands, as: C

  defstruct next: 1,
            next_proposal: 1,
            next_write: 1,
            consents: %{},
            effects: %{},
            keys: %{},
            proposals: %{},
            notices: %{},
            writes: MapSet.new()

  def execute(s, %C.ChangeMemoryConsent{} = c) do
    requests = Map.get(s.consents, c.number, MapSet.new())
    revision = if s.effects[c.number]["citation"], do: 1, else: 0

    cond do
      MapSet.member?(requests, c.request) ->
        []

      MapSet.size(requests) != c.expected or revision != c.revision ->
        {:error,
         Error.new(:seshat_memory_consent_refused, :seshat_memory_consent_moved,
           named: "The filing or consent changed. Read it again."
         )}

      true ->
        struct(Events.MemoryConsentChanged, Map.from_struct(c))
    end
  end

  def execute(s, %C.MoveMemoryEffect{} = c) do
    case Annotations.effect_check(
           s.effects[c.number],
           c.actor,
           c.move,
           c.request,
           c.effect["target"]
         ) do
      :ok ->
        %Events.MemoryEffectMoved{
          id: c.id,
          at: c.at,
          actor: c.actor,
          number: c.number,
          move: c.move,
          request: c.request,
          effect: c.effect
        }

      {:repeat, _answer} ->
        []

      refusal ->
        refusal
    end
  end

  def execute(%__MODULE__{} = s, %C.FileMemory{} = c) do
    cond do
      Map.has_key?(s.keys, c.key) ->
        []

      c.actor.kind not in [:resident, :witness] ->
        {:error, Error.new(:seshat_memory_not_yours, :seshat_memory_ledger_file_party)}

      c.kind in ["not_found", "handling"] and c.actor.kind != :resident ->
        {:error,
         Error.new(:seshat_memory_not_yours, :seshat_memory_ledger_not_found_hers,
           named: "a not-found is hers to file: her witness files none"
         )}

      true ->
        %Events.MemoryFiled{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: s.next,
          key: c.key,
          effect: c.effect,
          kind: c.kind,
          subject: c.subject,
          record_kind: c.record_kind,
          how: c.how,
          base: c.base,
          version: c.version,
          old: c.old,
          new: c.new,
          reason: c.reason,
          other: c.other,
          account: c.account,
          what: c.what,
          looked: c.looked,
          found: c.found,
          report: c.report,
          notice_to: if(c.kind == "correction", do: c.notice_to),
          proposal: nil,
          proposer: nil
        }
    end
  end

  def execute(%__MODULE__{} = s, %C.ProposeMemoryCorrection{} = c) do
    if c.actor.kind == :witness,
      do: %Events.MemoryCorrectionProposed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: s.next_proposal,
        subject: c.subject,
        record_kind: c.record_kind,
        how: c.how,
        base: c.base,
        old: c.old,
        new: c.new,
        reason: c.reason,
        other: c.other,
        account: c.account
      },
      else: {:error, Error.new(:seshat_memory_not_yours, :seshat_memory_ledger_propose_his)}
  end

  def execute(%__MODULE__{} = s, %C.AcceptMemoryProposal{} = c) do
    with :ok <- hers_to_accept(c.actor),
         {:ok, p} <- open_proposal(s, c.number) do
      if Map.has_key?(s.keys, c.key),
        do: [],
        else: %Events.MemoryFiled{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: s.next,
          key: c.key,
          effect: c.effect,
          kind: "correction",
          subject: p.subject,
          record_kind: p.record_kind,
          how: p.how,
          base: p.base,
          version: c.version,
          old: p.old,
          new: p.new,
          reason: p.reason,
          other: p.other,
          account: p.account,
          what: nil,
          looked: nil,
          found: nil,
          report: c.report,
          notice_to: "witness",
          proposal: c.number,
          proposer: p.proposer
        }
    end
  end

  def execute(%__MODULE__{} = s, %C.DeclineMemoryProposal{} = c) do
    with :ok <- hers_to_decline(c.actor),
         {:ok, _p} <- open_proposal(s, c.number) do
      %Events.MemoryProposalDeclined{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: c.number,
        note: c.note
      }
    end
  end

  def execute(%__MODULE__{} = s, %C.OpenMemoryNotice{} = c) do
    case Map.get(s.notices, c.notice) do
      nil ->
        {:error,
         Error.new(:seshat_memory_no_notice, :seshat_memory_ledger_open_absent,
           named: "no notice #{c.notice}"
         )}

      %{to: to, read: read} ->
        cond do
          Atom.to_string(c.actor.kind) != to ->
            {:error,
             Error.new(:seshat_memory_no_notice, :seshat_memory_ledger_open_not_recipient,
               named: "notice #{c.notice} is not yours to open: only its recipient reads it"
             )}

          read ->
            []

          true ->
            %Events.MemoryNoticeOpened{
              actor: c.actor,
              at: c.at,
              id: c.id,
              notice: c.notice,
              by: to
            }
        end
    end
  end

  def execute(%__MODULE__{} = s, %C.NoticeWitnessWrite{} = c) do
    cond do
      c.actor.kind != :witness ->
        []

      MapSet.member?(s.writes, {c.path, c.hash}) ->
        []

      true ->
        %Events.WitnessWriteNoticed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: s.next_write,
          path: c.path,
          hash: c.hash
        }
    end
  end

  def apply(s, %Events.MemoryConsentChanged{} = e) do
    update_in(s.consents[e.number], &MapSet.put(&1 || MapSet.new(), e.request))
  end

  def apply(s, %Events.MemoryEffectMoved{} = e),
    do: put_in(s.effects[e.number], Annotations.effect_moved(s.effects[e.number], e))

  def apply(%__MODULE__{} = s, %Events.MemoryFiled{} = e) do
    s = put_in(s.effects[e.number], Annotations.effect_initial(e, by_kind(e.actor)))
    s = %{s | next: e.number + 1, keys: Map.put(s.keys, e.key, e.number)}

    s =
      if is_binary(e.notice_to),
        do: put_in(s.notices["filing:#{e.number}"], %{to: e.notice_to, read: false}),
        else: s

    if is_integer(e.proposal),
      do: put_in(s.proposals[e.proposal].state, :accepted),
      else: s
  end

  def apply(%__MODULE__{} = s, %Events.MemoryCorrectionProposed{} = e) do
    proposal = %{
      state: :open,
      subject: e.subject,
      record_kind: e.record_kind,
      how: e.how,
      base: e.base,
      old: e.old,
      new: e.new,
      reason: e.reason,
      other: e.other,
      account: e.account,
      proposer: actor_map(e.actor)
    }

    %{s | next_proposal: e.number + 1, proposals: Map.put(s.proposals, e.number, proposal)}
  end

  def apply(%__MODULE__{} = s, %Events.MemoryProposalDeclined{number: n}),
    do: put_in(s.proposals[n].state, :declined)

  def apply(%__MODULE__{} = s, %Events.MemoryNoticeOpened{notice: n}),
    do: put_in(s.notices[n].read, true)

  def apply(%__MODULE__{} = s, %Events.WitnessWriteNoticed{} = e),
    do: %{
      s
      | next_write: e.number + 1,
        writes: MapSet.put(s.writes, {e.path, e.hash}),
        notices: Map.put(s.notices, "write:#{e.number}", %{to: "resident", read: false})
    }

  defp hers_to_accept(%{kind: :resident}), do: :ok

  defp hers_to_accept(_actor),
    do:
      {:error,
       Error.new(:seshat_memory_not_yours, :seshat_memory_ledger_accept_hers,
         named: "a correction proposed to her is hers alone to answer"
       )}

  defp hers_to_decline(%{kind: :resident}), do: :ok

  defp hers_to_decline(_actor),
    do:
      {:error,
       Error.new(:seshat_memory_not_yours, :seshat_memory_ledger_decline_hers,
         named: "a correction proposed to her is hers alone to answer"
       )}

  defp open_proposal(s, number) do
    case Map.get(s.proposals, number) do
      %{state: :open} = p ->
        {:ok, p}

      _closed_or_none ->
        {:error,
         Error.new(:seshat_memory_no_proposal, :seshat_memory_ledger_no_proposal,
           named: "no open correction proposal #{inspect(number)}"
         )}
    end
  end

  defp by_kind(%{kind: kind}), do: to_string(kind)
  defp by_kind(%{"kind" => kind}), do: kind

  defp actor_map(%{kind: kind, id: id}), do: %{"kind" => to_string(kind), "id" => id}
  defp actor_map(%{"kind" => kind} = a), do: %{"kind" => to_string(kind), "id" => a["id"]}
  defp actor_map(_none), do: nil
end
