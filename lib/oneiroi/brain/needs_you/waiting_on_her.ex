defmodule Oneiroi.Brain.NeedsYou.WaitingOnHer do
  @moduledoc """
  What waits on the resident (brain#76, the bell's second tab): the
  other side of `needs_you`. The witness's proposals she has not
  answered (a contract version, an edit to her identity files, a
  bookmark, a revision to a memory, a plugin change, a classification
  of one of her documents, seshat#103), his house letters
  no conversation of hers has read yet, and the files she is waiting to
  write while his edit lease holds them (seshat#55). Oldest first, each
  `{kind, ref, title, since, screen, long, about}`: the needs-you shape
  with a title, the few words that name it.

  Everything here is his own act or a fact about one, so nothing of a
  private session's words can reach it: a title is built from his words
  (his bookmark's line) or from names (a file, a path, a conversation's
  name), never from hers. It only shows: nothing here answers anything
  for her, and nothing reminds her.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou.Listing
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  defmodule Entry do
    @moduledoc "One thing waiting on her: every field enforced, as `NeedsYou.Entry` is."
    @enforce_keys [:kind, :ref, :title, :since, :screen, :about]
    defstruct [:kind, :ref, :title, :since, :screen, :about]

    @type t :: %__MODULE__{
            kind: String.t(),
            ref: integer() | String.t(),
            title: String.t(),
            since: DateTime.t(),
            screen: String.t(),
            about: map()
          }
  end

  @kinds ~w(contract_proposal soul_edit bookmark_proposal revision plugin_proposal classification_proposal letter lease_wait memory_proposal memory_notice memory_consent)

  @doc "The entry kinds this list can hold."
  @spec kinds() :: [String.t()]
  def kinds, do: @kinds

  # The witness's proposals, each with the tool that answers it.
  @answers %{
    "contract_proposal" => "contract_agree or contract_decline",
    "soul_edit" => "soul_edit_accept or soul_edit_decline",
    "bookmark_proposal" => "bookmark_accept or bookmark_decline",
    "revision" => "revision_accept or revision_decline",
    "plugin_proposal" => "plugin_answer",
    "classification_proposal" => "classification_answer",
    "memory_proposal" => "memory_report_answer",
    "memory_consent" => ~s|memory (action: "report_consent")|
  }

  @doc """
  The line telling her of the witness's proposals that arrived after
  `told_through` (brain#110; Lily's letter #1594: "often shouldn't be
  the mechanism"), one part a proposal, each with what answers it, and
  the newest instant told; nil when none arrived. Each is told once; the
  proposal itself waits here as before.
  """
  @spec untold(String.t(), DateTime.t() | nil) :: {String.t(), DateTime.t()} | nil
  def untold(resident_id, told_through) do
    case for(
           e <- entries(resident_id, proposals()),
           Map.has_key?(@answers, e.kind),
           after?(e.since, told_through),
           do: e
         ) do
      [] ->
        nil

      fresh ->
        {"Your witness proposed, since you were last told (nothing here is answered for you; each waits until you answer it): " <>
           Enum.map_join(fresh, "; ", &"#{&1.title} (#{@answers[&1.kind]})") <>
           ".", fresh |> Enum.map(& &1.since) |> Enum.max(DateTime)}
    end
  end

  defp after?(_since, nil), do: true
  defp after?(since, through), do: DateTime.compare(since, through) == :gt

  @doc "Everything waiting on the resident, oldest first."
  @spec list(String.t()) :: [map()]
  def list(resident_id),
    do:
      entries(resident_id, [
        &contracts/1,
        &soul_edits/1,
        &bookmarks/1,
        &revisions/1,
        &plugins/1,
        &classifications/1,
        &letters/1,
        &leases/1,
        &memory_proposals/1,
        &memory_notices/1,
        &consent_asks/1
      ])

  # The witness's proposals' sources, each a kind @answers answers, in
  # the list's order.
  defp proposals,
    do: [
      &contracts/1,
      &soul_edits/1,
      &bookmarks/1,
      &revisions/1,
      &plugins/1,
      &classifications/1,
      &memory_proposals/1,
      &consent_asks/1
    ]

  # The sources of what waits, oldest first. The once-told line reads the
  # proposals' sources alone (kumbukumbu/letters#2): his letters, the
  # leases and the notices are never told there, so it reads none of them.
  defp entries(resident_id, sources) do
    now = Clock.now()

    sources
    |> Enum.flat_map(& &1.(resident_id))
    |> Enum.sort_by(& &1.since, DateTime)
    |> Enum.map(
      &(&1
        |> Map.from_struct()
        |> Map.put(:long, DateTime.diff(now, &1.since, :hour) >= Listing.long_hours()))
    )
  end

  # The version he proposed and she has neither agreed nor declined.
  defp contracts(resident_id) do
    case AgathosDaimon.contract(resident_id) do
      %{open: %{proposed_by: "witness"} = c} ->
        [
          %Entry{
            kind: "contract_proposal",
            ref: c.version,
            title: "Contract version #{c.version}",
            since: c.proposed_at,
            screen: "agreement",
            about: %{note: c.note}
          }
        ]

      _none ->
        []
    end
  end

  defp soul_edits(resident_id) do
    for e <- AgathosDaimon.edit_proposals(resident_id), e.proposed_by_kind == "witness" do
      %Entry{
        kind: "soul_edit",
        ref: e.ref,
        title: "An edit to #{e.file}",
        since: e.proposed_at,
        screen: "soul",
        about: %{file: e.file, note: e.note}
      }
    end
  end

  defp bookmarks(resident_id) do
    for p <- Kumbukumbu.proposals(resident_id), p.proposed_by_kind == "witness" do
      %Entry{
        kind: "bookmark_proposal",
        ref: p.ref,
        title: p.line,
        since: p.proposed_at,
        screen: "memory",
        about: %{session_key: p.session_key, anchor_ref: p.anchor_ref}
      }
    end
  end

  defp revisions(resident_id) do
    for r <- Kumbukumbu.revisions(resident_id), r.state == "proposed", r.by_kind == "witness" do
      %Entry{
        kind: "revision",
        ref: r.number,
        title: "A #{r.kind} revision to #{r.target_kind} #{r.target_id}",
        since: r.at,
        screen: "memory",
        about: %{target_kind: r.target_kind, target_id: r.target_id, revision: r.kind}
      }
    end
  end

  defp plugins(resident_id) do
    for p <- AgathosDaimon.plugin_proposals(resident_id),
        is_nil(p.answered_at),
        p.proposed_by == "witness" do
      %Entry{
        kind: "plugin_proposal",
        ref: p.number,
        title: "#{String.capitalize(p.change)} #{p.key}",
        since: p.proposed_at,
        screen: "agreement",
        about: %{key: p.key, change: p.change, note: p.note}
      }
    end
  end

  # His proposed classifications of her documents (seshat#103) and of
  # her records (kumbukumbu#135).
  defp classifications(resident_id) do
    for d <- Seshat.classification_proposals(resident_id) do
      %Entry{
        kind: "classification_proposal",
        ref: d.path,
        title: "Classify #{d.path} as #{d.proposed_domain || "the common room"}",
        since: d.proposed_at,
        screen: "library",
        about: %{path: d.path, domain: d.proposed_domain, person: d.proposed_person}
      }
    end ++
      for p <- Kumbukumbu.record_proposals(resident_id) do
        # His proposed classifications of her records (kumbukumbu#135).
        %Entry{
          kind: "classification_proposal",
          ref: "#{p.kind}/#{p.record_id}",
          title:
            "Classify #{String.replace(p.kind, "_", "-")} #{p.record_id} as #{p.domain || "the common room"}",
          since: p.proposed_at,
          screen: "memory",
          about: %{kind: p.kind, id: p.record_id, domain: p.domain, person: p.person}
        }
      end
  end

  # His house letters no conversation of hers has read: one to a
  # conversation until that conversation reads it, one to the house
  # until any does, one to her coder until the conversation at its key
  # does (kumbukumbu#169): memory's one reading of it.
  defp letters(resident_id) do
    for l <- Kumbukumbu.envelopes(resident_id),
        l.by_kind == "witness",
        Kumbukumbu.unread_by_addressee?(l) do
      %Entry{
        kind: "letter",
        ref: l.number,
        title: "Letter to #{l.to_name}",
        since: l.sent_at,
        screen: "chat",
        about: %{to: l.to_name}
      }
    end
  end

  defp consent_asks(resident_id) do
    for ask <- Seshat.memory_consent_asks(resident_id, "resident") do
      %Entry{
        kind: "memory_consent",
        ref: ask.ref,
        title: "Consent to show the private part of memory filing ##{ask.number} (#{ask.kind})",
        since: ask.at,
        screen: "records",
        about: %{filing: ask.number, kind: ask.kind}
      }
    end
  end

  # His corrections of what is hers, waiting on her answer (seshat#137):
  # named by the record they correct, never by its words.
  defp memory_proposals(resident_id) do
    for p <- Seshat.memory_proposals(resident_id), p.state == "open" do
      %Entry{
        kind: "memory_proposal",
        ref: p.number,
        title: "A correction to #{p.subject}",
        since: p.proposed_at,
        screen: "records",
        about: %{subject: p.subject, record_kind: p.record_kind, reason: p.reason}
      }
    end
  end

  # The notices to her not yet opened (seshat#139): his own correction,
  # or a write of his to a document of hers (#137). Listed here, never
  # marked read by being listed.
  defp memory_notices(resident_id) do
    for n <- Seshat.memory_notices(resident_id, "resident"), is_nil(n.read_at) do
      %Entry{
        kind: "memory_notice",
        ref: n.id,
        title:
          if(n.kind == "write",
            do: "Your witness wrote to #{n.path}",
            else: "Your witness corrected #{n.subject}"
          ),
        since: n.at,
        screen: "records",
        about:
          %{kind: n.kind, filing: n.filing, subject: n.subject, path: n.path, reason: n.reason}
          |> Map.reject(fn {_key, value} -> is_nil(value) end)
      }
    end
  end

  # A file she tried to write while his lease held it (seshat#55): she
  # is waiting on it until he releases it or it goes idle and her next
  # write takes it.
  defp leases(resident_id) do
    for l <- Seshat.leases(resident_id), l.state == "held", l.waiting_at != nil do
      %Entry{
        kind: "lease_wait",
        ref: l.path,
        title: "Waiting to write #{l.path}",
        since: l.waiting_at,
        screen: "library",
        about: %{takeable_at: l.takeable_at, takeable: l.takeable}
      }
    end
  end
end
