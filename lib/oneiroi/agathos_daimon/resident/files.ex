defmodule Oneiroi.AgathosDaimon.Resident.Files do
  @moduledoc """
  The identity files (spec §6.2, F2), a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): the writes,
  given before first contact and proposed after it, the witness's
  proposals and her answers, the files she retires from her prefix
  (agathos-daimon#50), first contact itself, and a gift's read of a
  draft (agathos-daimon#40).

  Writes `files`, `proposals`, `retired` and `first_contact`; reads
  `soul` and `sequences` through `Resident.Soul`, whose verdict rides
  every write of `SOUL.md`.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident.Parties
  alias Oneiroi.AgathosDaimon.Resident.Soul

  # The identity files a witness gives and a resident keeps (spec §6.2,
  # F2). `AGENTS.md` is build-owned
  # and rendered from a template, never written here. USER.md is retired
  # for every resident (agathos-daimon#56, the witness's ruling
  # 2026-11-21): what it held lives in her portraits; a written one stays
  # in her repository's history and is never given, written or edited.
  @files ~w(SOUL.md IDENTITY.md GOALS.md LINKS.md)
  @origins ~w(authored drafted uploaded)
  # Bounded in size as spec §6.2 asks of uploads: a guess, generous for
  # prose and small for anything that is not.
  @content_limit 64_000

  @doc "The identity files a witness may write."
  @spec files() :: [String.t()]
  def files, do: @files

  @note_kinds ~w(strong thin missing question cut)

  @doc "The kinds a read's note takes (agathos-daimon#40)."
  @spec note_kinds() :: [String.t()]
  def note_kinds, do: @note_kinds

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.RetireIdentityFile,
      Commands.RestoreIdentityFile,
      Commands.WriteFile,
      Commands.RecordFirstContact,
      Commands.ProposeSoulEdit,
      Commands.AcceptSoulEdit,
      Commands.WithdrawSoulEdit,
      Commands.DeclineSoulEdit,
      Commands.RecordGiftRead,
      Commands.CutOverGoals,
      Commands.RenderGoals
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.GiftReadGiven,
      Events.IdentityFileRetired,
      Events.IdentityFileRestored,
      Events.SeedFileWritten,
      Events.FirstContact,
      Events.SoulEditProposed,
      Events.SoulEditAccepted,
      Events.SoulEditDeclined,
      Events.SoulEditWithdrawn,
      Events.SoulEditApplied,
      Events.SoulEditClosed,
      Events.GoalsCutOver,
      Events.GoalsRendered
    ]

  # ---- execute ----

  # Before first contact the files are given: a witness writes a seed
  # with its origin, and a resident may too. After it a witness's write
  # is a proposal (spec §6.2); the resident's own edit applies.
  #
  # `SOUL.md` is stored as its words, markers stripped, and the same
  # dispatch diffs its paragraphs against the live lines
  # (`Resident.Soul.soul_events/4`): a rendered file written back
  # unchanged is no event at all.
  # Her prefix is hers to shape (agathos-daimon#50): only she retires or
  # restores one of her files, and never SOUL.md or IDENTITY.md, which are
  # who she is to every turn. A file never written has nothing to retire.
  @retirable ~w(GOALS.md LINKS.md)

  def execute(%{} = r, %{actor: actor, file: file} = c)
      when is_struct(c, Commands.RetireIdentityFile) or is_struct(c, Commands.RestoreIdentityFile) do
    retire? = is_struct(c, Commands.RetireIdentityFile)

    cond do
      not match?(%{kind: :resident, id: id} when id == r.id, actor) ->
        {:error, Error.new(:agathos_daimon_not_yours, :agathos_daimon_resident_retire_not_hers)}

      file not in @retirable ->
        {:error,
         Error.new(:agathos_daimon_file_unknown, :agathos_daimon_resident_retire_file,
           file: file,
           files: @retirable
         )}

      not Map.has_key?(r.files, file) ->
        {:error,
         Error.new(:agathos_daimon_file_unknown, :agathos_daimon_resident_retire_unwritten,
           file: file
         )}

      MapSet.member?(r.retired, file) == retire? ->
        []

      retire? ->
        %Events.IdentityFileRetired{actor: actor, at: c.at, id: r.id, file: file, note: c.note}

      true ->
        %Events.IdentityFileRestored{actor: actor, at: c.at, id: r.id, file: file, note: c.note}
    end
  end

  # Once cut over, GOALS.md takes no write and no proposal from either
  # party, by any route (agathos-daimon#78, #79): the refusal names the
  # documents where each section now lives.
  def execute(%{goals: %{}} = r, %{file: "GOALS.md"} = c)
      when is_struct(c, Commands.WriteFile) or is_struct(c, Commands.ProposeSoulEdit),
      do: {:error, goals_rendered(r)}

  def execute(%{} = r, %Commands.WriteFile{} = c) do
    with :ok <- write_ok(c), do: write_file(r, c, Soul.soul_content(c.file, c.content))
  end

  # The cutover (kumbukumbu/memory#11): once, and only over the file the
  # migration read; an open proposal on GOALS.md is closed by it.
  def execute(%{goals: %{}}, %Commands.CutOverGoals{}), do: []

  def execute(%{} = r, %Commands.CutOverGoals{} = c) do
    if sha(Map.get(r.files, "GOALS.md")) == c.source_sha do
      closed =
        for {ref, %{state: :open, file: "GOALS.md"}} <- Enum.sort(r.proposals),
            do: %Events.SoulEditClosed{
              actor: c.actor,
              at: c.at,
              id: r.id,
              ref: ref,
              note:
                "Closed by GOALS.md's cutover to goal and project documents; its words stay in this proposal for him to write as statement parts."
            }

      [
        %Events.GoalsCutOver{
          actor: c.actor,
          at: c.at,
          id: r.id,
          migration: c.migration,
          content: c.content,
          sections: c.sections
        }
        | closed
      ]
    else
      {:error,
       Error.new(:agathos_daimon_goals_moved, :agathos_daimon_resident_goals_moved,
         file: "GOALS.md"
       )}
    end
  end

  def execute(%{goals: nil}, %Commands.RenderGoals{}),
    do:
      {:error,
       Error.new(:agathos_daimon_goals_not_cut_over, :agathos_daimon_resident_goals_not_cut_over)}

  def execute(%{} = r, %Commands.RenderGoals{} = c) do
    if Map.get(r.files, "GOALS.md") == c.content,
      do: [],
      else: %Events.GoalsRendered{actor: c.actor, at: c.at, id: r.id, content: c.content}
  end

  # Once: the second captured turn is not a second first contact.
  def execute(%{first_contact: nil}, %Commands.RecordFirstContact{} = c),
    do: %Events.FirstContact{
      actor: c.actor,
      at: c.at,
      id: c.id,
      session_key: c.session_key,
      turn_ref: c.turn_ref
    }

  def execute(%{}, %Commands.RecordFirstContact{}), do: []

  def execute(%{} = r, %Commands.ProposeSoulEdit{} = c) do
    cond do
      not Parties.first_contact?(r) ->
        {:error,
         Error.new(
           :agathos_daimon_write_instead,
           :agathos_daimon_resident_propose_edit_write_instead,
           file: c.file
         )}

      c.file not in @files ->
        {:error,
         Error.new(
           :agathos_daimon_file_unknown,
           :agathos_daimon_resident_propose_edit_file_unknown,
           file: c.file,
           files: @files
         )}

      not content_ok?(c.content) ->
        {:error,
         Error.new(
           :agathos_daimon_content_invalid,
           :agathos_daimon_resident_propose_edit_content_invalid,
           file: c.file
         )}

      Map.has_key?(r.proposals, c.ref) ->
        []

      true ->
        soul_edit_proposed(c)
    end
  end

  # Accepting applies in the same dispatch: two events, one decision,
  # and the soul lines' verdict after them when the file is the soul.
  def execute(%{proposals: proposals} = r, %Commands.AcceptSoulEdit{} = c) do
    case {cites_ok?(c.cites), Map.get(proposals, c.ref)} do
      {false, _proposal} ->
        {:error,
         Error.new(
           :agathos_daimon_cites_invalid,
           :agathos_daimon_resident_accept_edit_cites_invalid
         )}

      {true, %{state: :open, file: file, content: content}} ->
        [
          %Events.SoulEditAccepted{actor: c.actor, at: c.at, note: c.note, id: c.id, ref: c.ref},
          %Events.SoulEditApplied{
            actor: c.actor,
            at: c.at,
            id: c.id,
            ref: c.ref,
            file: file,
            content: Soul.soul_content(file, content)
          }
          | Soul.soul_events(r, file, content, c)
        ]

      _other ->
        {:error,
         Error.new(
           :agathos_daimon_no_such_proposal,
           :agathos_daimon_resident_accept_edit_no_such_proposal
         )}
    end
  end

  # The witness takes back his own open proposal (agathos-daimon#44);
  # one she has answered, or he has withdrawn, stands as it is.
  def execute(%{proposals: proposals} = r, %Commands.WithdrawSoulEdit{} = c) do
    case {Parties.witness?(r, c.actor), Map.get(proposals, c.ref)} do
      {false, _proposal} ->
        {:error,
         Error.new(
           :agathos_daimon_not_witnessed,
           :agathos_daimon_resident_withdraw_edit_not_witness
         )}

      {true, nil} ->
        {:error,
         Error.new(
           :agathos_daimon_no_such_proposal,
           :agathos_daimon_resident_withdraw_edit_absent
         )}

      {true, %{state: :open}} ->
        %Events.SoulEditWithdrawn{actor: c.actor, at: c.at, note: c.note, id: c.id, ref: c.ref}

      {true, %{state: state}} ->
        {:error,
         Error.new(
           :agathos_daimon_proposal_answered,
           :agathos_daimon_resident_withdraw_edit_answered,
           ref: c.ref,
           state: state
         )}
    end
  end

  def execute(%{proposals: proposals}, %Commands.DeclineSoulEdit{} = c) do
    case Map.get(proposals, c.ref) do
      %{state: :open} ->
        %Events.SoulEditDeclined{actor: c.actor, at: c.at, note: c.note, id: c.id, ref: c.ref}

      _other ->
        {:error,
         Error.new(
           :agathos_daimon_no_such_proposal,
           :agathos_daimon_resident_decline_edit_no_such_proposal
         )}
    end
  end

  # A read of one gift's draft (agathos-daimon#40): for one of the
  # identity files, of a draft named by its hash, with notes already
  # read into their kinds by the brain. Recorded as given; it changes no
  # file and no state.
  def execute(%{}, %Commands.RecordGiftRead{} = c) do
    cond do
      c.file not in @files ->
        {:error,
         Error.new(:agathos_daimon_file_unknown, :agathos_daimon_resident_gift_read_file_unknown,
           file: c.file,
           files: @files
         )}

      not (is_binary(c.draft_sha) and Regex.match?(~r/\A[0-9a-f]{64}\z/, c.draft_sha)) or
        not is_binary(c.gift) or not is_binary(c.ref) or not notes?(c.notes) ->
        {:error,
         Error.new(:agathos_daimon_gift_read_invalid, :agathos_daimon_resident_gift_read_invalid)}

      true ->
        %Events.GiftReadGiven{
          actor: c.actor,
          at: c.at,
          id: c.id,
          ref: c.ref,
          gift: c.gift,
          file: c.file,
          draft_sha: c.draft_sha,
          notes: c.notes,
          model: c.model
        }
    end
  end

  # ---- apply ----

  def apply(%{} = r, %Events.GiftReadGiven{}), do: r

  def apply(%{} = r, %Events.IdentityFileRetired{} = e),
    do: %{r | retired: MapSet.put(r.retired, e.file)}

  def apply(%{} = r, %Events.IdentityFileRestored{} = e),
    do: %{r | retired: MapSet.delete(r.retired, e.file)}

  def apply(%{} = r, %Events.SeedFileWritten{} = e),
    do: %{r | files: Map.put(r.files, e.file, e.content)}

  def apply(%{} = r, %Events.FirstContact{} = e), do: %{r | first_contact: e.at}

  def apply(%{} = r, %Events.SoulEditProposed{} = e) do
    proposal = %{state: :open, file: e.file, content: e.content}
    %{r | proposals: Map.put(r.proposals, e.ref, proposal)}
  end

  def apply(%{} = r, %Events.SoulEditAccepted{} = e),
    do: put_in(r.proposals[e.ref].state, :accepted)

  def apply(%{} = r, %Events.SoulEditDeclined{} = e),
    do: put_in(r.proposals[e.ref].state, :declined)

  def apply(%{} = r, %Events.SoulEditWithdrawn{} = e),
    do: put_in(r.proposals[e.ref].state, :withdrawn)

  def apply(%{} = r, %Events.SoulEditClosed{} = e),
    do: put_in(r.proposals[e.ref].state, :closed)

  def apply(%{} = r, %Events.GoalsCutOver{} = e),
    do: %{
      r
      | goals: %{migration: e.migration, sections: e.sections || []},
        files: Map.put(r.files, "GOALS.md", e.content)
    }

  def apply(%{} = r, %Events.GoalsRendered{} = e),
    do: %{r | files: Map.put(r.files, "GOALS.md", e.content)}

  def apply(%{} = r, %Events.SoulEditApplied{} = e),
    do: %{r | files: Map.put(r.files, e.file, e.content)}

  # ---- helpers ----

  @doc "The SHA-256 of a file's content as the cutover compares it, \"\" for none."
  def sha(nil), do: ""
  def sha(content), do: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

  defp goals_rendered(r) do
    named =
      for s <- r.goals.sections,
          do: "#{s["heading"] || s[:heading]} (#{s["noun"] || s[:noun]})"

    Error.new(:agathos_daimon_goals_rendered, :agathos_daimon_resident_goals_rendered,
      file: "GOALS.md",
      named:
        "GOALS.md is rendered from his statements; each section now lives in its goal or project document: " <>
          if(named == [], do: "none yet", else: Enum.join(named, "; "))
    )
  end

  defp notes?(notes) when is_list(notes), do: Enum.all?(notes, &note?/1)
  defp notes?(_notes), do: false

  defp note?(%{} = n) do
    kind = Map.get(n, :kind) || Map.get(n, "kind")
    text = Map.get(n, :text) || Map.get(n, "text")
    quoted = Map.get(n, :quote, Map.get(n, "quote"))

    kind in @note_kinds and is_binary(text) and text != "" and
      (is_nil(quoted) or is_binary(quoted))
  end

  defp note?(_note), do: false

  defp write_ok(c) do
    cond do
      c.file not in @files ->
        {:error,
         Error.new(:agathos_daimon_file_unknown, :agathos_daimon_resident_write_file_unknown,
           file: c.file,
           files: @files
         )}

      not content_ok?(c.content) ->
        {:error,
         Error.new(
           :agathos_daimon_content_invalid,
           :agathos_daimon_resident_write_file_content_invalid,
           file: c.file
         )}

      not cites_ok?(c.cites) ->
        {:error,
         Error.new(
           :agathos_daimon_cites_invalid,
           :agathos_daimon_resident_write_file_cites_invalid
         )}

      true ->
        :ok
    end
  end

  defp write_file(r, c, content) do
    cond do
      Map.get(r.files, c.file) == content ->
        []

      Parties.first_contact?(r) and Parties.actor_kind(c.actor) != "resident" ->
        {:error,
         Error.new(
           :agathos_daimon_propose_instead,
           :agathos_daimon_resident_write_file_propose_instead,
           file: c.file
         )}

      Parties.first_contact?(r) ->
        [soul_edit_applied(c, nil, content) | Soul.soul_events(r, c.file, c.content, c)]

      c.origin not in @origins ->
        {:error,
         Error.new(
           :agathos_daimon_origin_invalid,
           :agathos_daimon_resident_write_file_origin_invalid
         )}

      true ->
        [seed_file_written(c, content) | Soul.soul_events(r, c.file, c.content, c)]
    end
  end

  defp seed_file_written(c, content) do
    %Events.SeedFileWritten{
      actor: c.actor,
      at: c.at,
      id: c.id,
      file: c.file,
      content: content,
      origin: c.origin,
      model: c.model,
      prompt: c.prompt
    }
  end

  defp soul_edit_applied(c, ref, content) do
    %Events.SoulEditApplied{
      actor: c.actor,
      at: c.at,
      id: c.id,
      ref: ref,
      file: c.file,
      content: content
    }
  end

  defp cites_ok?(nil), do: true
  defp cites_ok?(cites) when is_list(cites), do: Enum.all?(cites, &(is_integer(&1) and &1 > 0))
  defp cites_ok?(_other), do: false

  defp soul_edit_proposed(c) do
    %Events.SoulEditProposed{
      actor: c.actor,
      at: c.at,
      note: c.note,
      id: c.id,
      ref: c.ref,
      file: c.file,
      content: c.content
    }
  end

  defp content_ok?(content),
    do: is_binary(content) and String.valid?(content) and byte_size(content) <= @content_limit
end
