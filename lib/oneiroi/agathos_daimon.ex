defmodule Oneiroi.AgathosDaimon do
  @moduledoc """
  The resident aggregate (spec §6.2): creation, lifecycle, custody, the
  export wall, import, the per-resident id sequences every citeable thing
  draws on, and the records facts the resident's own stream carries
  (export written, backup committed, root mismatch).

  The creation flow with its threshold and gifts is P1; here a resident is
  created through the API with a name and a slug, under its witness.
  """
  use Oneiroi.System, slug: :agathos_daimon

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason,
      # A snapshot's fields read back as terms, never as code (agathos-daimon#68).
      Plug.Crypto
    ],
    exports: [
      # oneiroi:allow unwrapped_export the system's failure struct: the web layer matches its kind
      Error,
      # oneiroi:allow unwrapped_export the adapter principal struct the web layer assigns and matches
      AdapterPrincipal,
      # oneiroi:allow unwrapped_export event structs other systems subscribe to and match; their names are stored types
      {Events, []},
      # oneiroi:allow unwrapped_export command structs Sima Qian builds and dispatches through dispatch_sited/1
      {Commands, []}
    ]

  alias Oneiroi.AgathosDaimon.Agreements
  alias Oneiroi.AgathosDaimon.AskService
  alias Oneiroi.AgathosDaimon.CoderNames
  alias Oneiroi.AgathosDaimon.Coders
  alias Oneiroi.AgathosDaimon.Custody
  alias Oneiroi.AgathosDaimon.Files
  alias Oneiroi.AgathosDaimon.Gifts
  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.AgathosDaimon.PluginService
  alias Oneiroi.AgathosDaimon.Residents
  alias Oneiroi.AgathosDaimon.ResidentSnapshot
  alias Oneiroi.AgathosDaimon.Router
  alias Oneiroi.AgathosDaimon.SoulGuard
  alias Oneiroi.AgathosDaimon.Store
  alias Oneiroi.AgathosDaimon.Switches

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:soul_edit_spacing_minutes, "AGATHOS_DAIMON_SOUL_EDIT_SPACING_MINUTES",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "the least time between two of the resident's own soul-line changes (agathos-daimon#61); one sooner is refused, so a misfiring turn cannot rewrite her soul in a loop"},
      {:formation_days, "AGATHOS_DAIMON_FORMATION_DAYS",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long after first contact the resident is told its seed is still settling and proposals are presumed welcome (spec §6.2's first month); read by the brain's prompt and the client, never a gate"},
      {:contract_term_days, "AGATHOS_DAIMON_CONTRACT_TERM_DAYS",
       cast: :integer,
       default: "365",
       tag: :bound,
       usage:
         "how long after the dyad contract's version in force was agreed or last renewed it comes due (spec §6.12, P5): a year, the author's call; a flag to both parties, never a lapse"}
    ]
  end

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.AgathosDaimon.Errors, as: :all

  @impl Oneiroi.Component
  def children,
    do: [
      Oneiroi.AgathosDaimon.Projectors.Residents,
      Oneiroi.AgathosDaimon.Projectors.Asks,
      Oneiroi.AgathosDaimon.Projectors.Plugins
    ]

  @doc "Creates a resident under a witness; returns its id."
  @spec create(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(create(name, slug, witness_account_id, actor),
    do: Residents.create(name, slug, witness_account_id, actor)
  )

  @doc """
  Creates a resident through the creation flow (agathos-daimon#46):
  forming until the witness wakes them, reachable by nothing but his
  regression trials; returns its id.
  """
  @spec create_forming(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(create_forming(name, slug, witness_account_id, actor),
    do: Residents.create(name, slug, witness_account_id, actor, "resident", true)
  )

  @doc "The witness wakes a forming resident, once a chat model was chosen (agathos-daimon#46)."
  @spec awaken(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(awaken(id, note, actor), do: Residents.awaken(id, note, actor))

  @doc "Deletes a resident who has had no first conversation (agathos-daimon#49): the witness's, a tombstone with its note."
  @spec discard(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(discard(id, note, actor), do: Residents.discard(id, note, actor))

  @doc "The operator returns a resident who has lived nothing yet to forming (agathos-daimon#47), with a note."
  @spec return_to_formation(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(return_to_formation(id, note, actor),
    do: Residents.return_to_formation(id, note, actor)
  )

  @doc """
  Who may reach a resident (agathos-daimon#46): `:forming` (the witness's
  trials alone), `:witness_only` (woken; the witness alone until their
  first agreement is in force) or `:open`.
  """
  @spec admission(String.t()) :: :forming | :witness_only | :open
  defexport(admission(id), do: Residents.admission(id))

  @doc """
  Whether the resident is held from her household, its letters and
  correspondence (agathos-daimon#51): still forming or woken and not
  agreed (#46), or, however she was made, with no agreement in force.
  """
  @spec held?(String.t()) :: boolean()
  defexport(held?(id), do: admission(id) != :open or is_nil(contract(id).in_force))

  @doc "Creates a fixture (spec §12, P40): a thin-seed test resident the brain treats as machinery; returns its id."
  @spec create_fixture(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(create_fixture(name, slug, witness_account_id, actor),
    do: Residents.create(name, slug, witness_account_id, actor, "fixture")
  )

  @doc "The resident a slug names, platform-wide (slugs are), or nil: a commit's author read back to its actor (seshat#162)."
  @spec resident_id_by_slug(String.t()) :: String.t() | nil
  defexport(resident_id_by_slug(slug), do: Residents.id_by_slug(slug))

  @doc "Residents' names by id, `%{id => name}`, those that exist: a house roster's names (gaia#77), a cross-tenant read under the platform scope by name."
  @spec names([String.t()]) :: %{String.t() => String.t()}
  defexport(names(ids), do: Residents.names(ids))

  @doc "Residents' slugs by id, `%{id => slug}`, those that exist: a house's mention handles (gaia#89), a cross-tenant read under the platform scope by name."
  @spec slugs([String.t()]) :: %{String.t() => String.t()}
  defexport(slugs(ids), do: Residents.slugs(ids))

  @doc "The residents an account witnesses, as rows."
  @spec for_witness(String.t()) :: [Oneiroi.AgathosDaimon.Store.Resident.t()]
  defexport(for_witness(account_id), do: Residents.for_witness(account_id))

  @doc "One resident's row, under its own scope."
  @spec fetch(String.t()) :: {:ok, Oneiroi.AgathosDaimon.Store.Resident.t()} | :error
  defexport(fetch(id), do: Residents.fetch(id))

  @doc "Folds the resident's stream to its head and writes its snapshot there (agathos-daimon#68); a fork's copy takes one before its first command (sima-qian#81). `{:ok, version | nil}`."
  @spec snapshot(String.t()) :: {:ok, non_neg_integer() | nil} | {:error, term()}
  defexport(snapshot(id), do: ResidentSnapshot.take(id))

  @doc "Whether the resident aggregate is snapshotted here (agathos-daimon#68): its `snapshot_version`, or nil."
  @spec snapshotted() :: pos_integer() | nil
  defexport(snapshotted(), do: ResidentSnapshot.snapshotted())

  @doc """
  Verifies her saved snapshot against her whole stream, in memory, writing
  nothing (agathos-daimon#70): whether it decodes, whether it is the
  state her events fold to at its version, and each field that differs
  by shape and size, never by contents.
  """
  @spec verify_snapshot(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(verify_snapshot(id), do: ResidentSnapshot.verify(id))

  @doc """
  Rebuilds her snapshot from her whole stream (agathos-daimon#71): the
  saved one deleted undecoded, a fresh one recorded at her head, her
  running aggregate stopped so her next command starts from it.
  """
  @spec rebuild_snapshot(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(rebuild_snapshot(id), do: ResidentSnapshot.rebuild_snapshot(id))

  @doc "Mints the next id of `kind` for the resident, from its own sequence."
  @spec mint_id(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(mint_id(id, kind, actor), do: Residents.mint_id(id, kind, actor))

  # ---- identity files (spec §6.2) ----

  @doc "Writes an identity file: a seed with its origin before first contact, the resident's own edit after."
  @spec write_file(String.t(), String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(write_file(id, file, content, attrs, actor),
    do: Files.write(id, file, content, attrs, actor)
  )

  @doc "The resident changes one line of her SOUL.md, checked first (agathos-daimon#61): op add, reword or retire."
  @spec edit_soul_line(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(edit_soul_line(id, op, attrs, actor),
    do: SoulGuard.edit(id, op, attrs, actor)
  )

  @doc "A witness proposes an edit after first contact, with a note; returns the ref."
  @spec propose_edit(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(propose_edit(id, file, content, note, actor),
    do: Files.propose(id, file, content, note, actor)
  )

  @doc "The resident accepts a proposed edit, with a note."
  @spec accept_edit(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(accept_edit(id, ref, note, actor), do: Files.accept(id, ref, note, [], actor))

  @doc "The resident accepts a proposal, applying it, with a note and the seeds its soul lines cite."
  defexport(accept_edit(id, ref, note, cites, actor),
    do: Files.accept(id, ref, note, cites, actor)
  )

  @doc "The resident declines a proposed edit, with a note."
  @spec decline_edit(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(decline_edit(id, ref, note, actor), do: Files.decline(id, ref, note, actor))

  @doc "Records first contact once: the first captured turn outside a regression session."
  @spec first_contact(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(first_contact(id, session_key, turn_ref, actor),
    do: Files.first_contact(id, session_key, turn_ref, actor)
  )

  @doc "The resident's identity files, by name."
  @spec files(String.t()) :: [Oneiroi.AgathosDaimon.Store.IdentityFile.t()]
  defexport(files(id), do: Files.files(id))

  @doc "One identity file, or the rendered build-owned AGENTS.md."
  @spec file(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(file(id, name), do: Files.file(id, name))

  @doc "One identity file as an audience past her and her witness reads it (Lily's letter #2271): every soul line she annotated private sealed in place, never missing; her file is untouched."
  @spec file_past_dyad(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(file_past_dyad(id, name), do: Files.file_past_dyad(id, name))

  @doc "Cuts GOALS.md over to its rendering once, over the file the migration read (kumbukumbu/memory#11)."
  defexport(cut_over_goals(id, migration, source_sha, content, sections),
    do: Files.cut_over_goals(id, migration, source_sha, content, sections)
  )

  @doc "GOALS.md rendered again from his statements (agathos-daimon#78)."
  defexport(render_goals(id, content), do: Files.render_goals(id, content))

  @doc "The migration GOALS.md was cut over to, nil while it is a file (agathos-daimon#78)."
  defexport(goals_cut_over(id), do: Files.goals_cut_over(id))

  @doc "GOALS.md's versions from her stream, oldest first, each with who wrote its words (kumbukumbu/memory#11)."
  defexport(goals_history(id), do: Files.goals_history(id))

  @doc "The SHA-256 a cutover compares GOALS.md's content by, \"\" for none."
  defexport(goals_sha(content),
    span: false,
    do: Oneiroi.AgathosDaimon.Resident.Files.sha(content)
  )

  @doc "The open soul-edit proposals, oldest first."
  @spec edit_proposals(String.t()) :: [Oneiroi.AgathosDaimon.Store.SoulEdit.t()]
  defexport(edit_proposals(id), do: Files.proposals(id))

  @doc "The soul-edit proposals by state (agathos-daimon#43): `:open`, `:answered` (accepted or declined by her), `:withdrawn` or `:all`, oldest first; an answered one carries her note and when."
  @spec edit_proposals(String.t(), :open | :answered | :withdrawn | :all) ::
          [Oneiroi.AgathosDaimon.Store.SoulEdit.t()]
  defexport(edit_proposals(id, which), do: Files.proposals(id, which))

  @doc "The witness withdraws his open soul-edit proposal, with a note (agathos-daimon#44); an answered one is refused."
  @spec withdraw_edit(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(withdraw_edit(id, ref, note, actor), do: Files.withdraw(id, ref, note, actor))

  @doc "The soul file's live lines in order, each with its number, its words and the seeds it cites (spec §6.17)."
  defexport(soul_lines(id), do: Files.soul_lines(id))

  @doc "Her annotation of a soul line (agathos-daimon#55): domains (person and domain maps, [] the common room) and private (dyad-only), with her note."
  @spec annotate_soul_line(
          String.t(),
          pos_integer(),
          [map()],
          boolean(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(annotate_soul_line(id, number, domains, private?, note, actor),
    do: Files.annotate(id, number, domains, private?, note, actor)
  )

  @doc "She takes one of her identity files out of her prefix, or puts it back (agathos-daimon#50), with a note."
  @spec retire_identity_file(String.t(), String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(retire_identity_file(id, file, retire?, note, actor),
    do: Files.retire(id, file, retire?, note, actor)
  )

  @doc "The identity files a witness may write."
  @spec identity_files() :: [String.t()]
  defexport(identity_files(), do: Oneiroi.AgathosDaimon.Resident.files())

  @doc "The stable prefix: the identity files as written, in order, then the rendered AGENTS.md, as name and content pairs."
  @spec identity_context(String.t()) :: [{String.t(), String.t()}]
  defexport(identity_context(id), do: Files.context(id))

  # ---- the state store (agathos-daimon#32) ----

  @doc "The resident writes, or verifies, a line of her present (a key, at most 2,000 characters), from her own turn."
  @spec set_state_line(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_state_line(id, key, text, actor),
    do: Residents.set_state_line(id, key, text, actor)
  )

  @doc "The resident clears a line of her present she no longer keeps."
  @spec clear_state_line(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(clear_state_line(id, key, actor), do: Residents.clear_state_line(id, key, actor))

  @doc "The lines of the resident's present, by key, each with when she last verified it."
  @spec state_lines(String.t()) :: [Oneiroi.AgathosDaimon.Store.StateLine.t()]
  defexport(state_lines(id), do: Residents.state_lines(id))

  # ---- the self-conversation (spec §12, P41) ----

  @doc "The resident writes a letter to its next self, from its own turn; returns the number."
  @spec write_self_letter(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(write_self_letter(id, text, actor), do: Residents.write_self_letter(id, text, actor))

  @doc "`write_self_letter/3` with the writing turn and its labels (kumbukumbu#84)."
  defexport(write_self_letter(id, text, actor, provenance),
    do: Residents.write_self_letter(id, text, actor, provenance)
  )

  @doc "The letters by number with their delivery; the resident's own read, and the platform's, which leave no receipt."
  @spec self_letters(String.t()) :: [Oneiroi.AgathosDaimon.Store.SelfLetter.t()]
  defexport(self_letters(id), do: Residents.self_letters(id))

  @doc "The receipts, newest first: every read by someone other than the resident; their absence is the privacy."
  @spec self_letter_receipts(String.t()) :: [Oneiroi.AgathosDaimon.Store.SelfLetterReceipt.t()]
  defexport(self_letter_receipts(id), do: Residents.self_letter_receipts(id))

  @doc "A read by someone other than the resident: the receipt first, then the letters and the receipts."
  @spec read_self_letters(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(read_self_letters(id, actor), do: Residents.read_self_letters(id, actor))

  @doc "The export carried the letters written by `cutoff` into the repository: a receipt of the export's kind, once per letter (sima-qian#3)."
  @spec letters_exported(String.t(), DateTime.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(letters_exported(id, cutoff, actor),
    do: Residents.letters_exported(id, cutoff, actor)
  )

  @doc "The incoming instance read the letters on its first turn under the model: delivered once."
  @spec deliver_self_letters(String.t(), [pos_integer()], String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(deliver_self_letters(id, numbers, model, actor),
    do: Residents.deliver_self_letters(id, numbers, model, actor)
  )

  @doc "Every active resident, for a nightly job: a cross-tenant read under the platform scope, by name (conventions §12)."
  @spec active_residents() :: [Oneiroi.AgathosDaimon.Store.Resident.t()]
  defexport(active_residents(), do: Residents.active())

  @doc "Every resident whatever its state, for the subscription's nightly pass: a cross-tenant read under the platform scope, by name."
  @spec residents() :: [Oneiroi.AgathosDaimon.Store.Resident.t()]
  defexport(residents(), do: Residents.all())

  @doc "Records on her own stream that a succession rolled forward, to `model` (janus#26)."
  @spec record_succession(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(record_succession(id, episode, model, note, actor),
    do: Residents.record_succession(id, episode, model, note, actor)
  )

  @doc "Pins the resident's chat model (spec §6.4); reason is run or witness."
  @spec pin_model(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(pin_model(id, model, reason, actor),
    do: Residents.pin_model(id, model, reason, actor)
  )

  @doc "Completes an import: the seeded files, how many library files were adopted, and what did not transfer (spec §6.2)."
  @spec complete_import(
          String.t(),
          [String.t()],
          non_neg_integer(),
          [String.t()],
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(complete_import(id, seeded, adopted, not_transferred, actor),
    do: Residents.complete_import(id, seeded, adopted, not_transferred, nil, actor)
  )

  @doc "Completes an import that also translated the source platform's records: `translated` is `%{source, counts}` (agathos-daimon#30)."
  @spec complete_import(
          String.t(),
          [String.t()],
          non_neg_integer(),
          [String.t()],
          map() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(complete_import(id, seeded, adopted, not_transferred, translated, actor),
    do: Residents.complete_import(id, seeded, adopted, not_transferred, translated, actor)
  )

  @doc "Records a fixture's ask to continue as the judge read it (spec §12, P57): `%{turn_ref, tier, words, reason, judge_model}`, `tier` `continue` or `questioned`."
  @spec record_continuation_ask(String.t(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(record_continuation_ask(id, ask, actor),
    do: Residents.record_continuation_ask(id, ask, actor)
  )

  @doc "Records that she was told the witness's proposals through an instant (brain#110)."
  defexport(proposals_told(id, through, actor), do: Residents.proposals_told(id, through, actor))

  @doc "Records that the resident was told where it woke; idempotent."
  @spec import_told(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(import_told(id, actor), do: Residents.import_told(id, actor))

  @doc "Records that the resident was told of the latest model change."
  @spec model_told(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(model_told(id, actor), do: Residents.model_told(id, actor))

  @doc "Marks the resident lapsed: the subscription lapsed and the insurance policy is in effect (spec §6.2)."
  @spec lapse(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(lapse(id, reason, actor), do: Residents.lapse(id, reason, actor))

  @doc "Resumes a lapsed resident on a renewal."
  @spec resume(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(resume(id, reason, actor), do: Residents.resume(id, reason, actor))

  @doc "Transfers custody, to an account or to the community, with a note (spec §6.2): a decision."
  @spec transfer_custody(
          String.t(),
          {:account, String.t()} | :community,
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(transfer_custody(id, to, note, actor),
    do: Residents.transfer_custody(id, to, note, actor)
  )

  @doc "Sets the resident's time zone, an IANA name (spec §6.7)."
  @spec set_timezone(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_timezone(id, zone, actor), do: Residents.set_timezone(id, zone, actor))

  @doc "Sets what her turns run on (brain#154): runtime, backend and offline, checked by the brain first."
  @spec set_runtime(String.t(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_runtime(id, setting, actor), do: Residents.set_runtime(id, setting, actor))

  # ---- adapters (spec §8) ----

  @doc """
  Registers an adapter with a role; returns its bearer token, shown once.
  Recorded with the read copy late, the token is returned all the same,
  marked `:not_ready_yet`: it works once the copy catches up.
  """
  @spec register_adapter(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:ok, String.t(), :not_ready_yet} | {:error, term()}
  defexport(register_adapter(id, adapter, role, actor),
    do: Residents.register_adapter(id, adapter, role, actor)
  )

  @doc "Revokes an adapter's token."
  @spec revoke_adapter(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(revoke_adapter(id, adapter, actor), do: Residents.revoke_adapter(id, adapter, actor))

  @doc "The adapter a bearer token names, with its resident and role."
  @spec authenticate_adapter(String.t()) ::
          {:ok, Oneiroi.AgathosDaimon.AdapterPrincipal.t()} | :error
  defexport(authenticate_adapter(raw), do: Residents.authenticate_adapter(raw))

  @doc "The resident's adapters."
  @spec adapters(String.t()) :: [Oneiroi.AgathosDaimon.Store.Adapter.t()]
  defexport(adapters(id), do: Residents.adapters(id))

  # ---- her coders (sunna#217, sunna#218) ----

  @doc "The coder runtimes the platform knows: `claude-code` and `codex`."
  @spec coder_runtimes() :: [String.t()]
  defexport(coder_runtimes(), do: Coders.runtimes())

  @doc "The runtime a coder adapter stands for (`coder-codex` is `codex`, `coding-agent` Claude Code's), or nil."
  @spec adapter_runtime(String.t() | nil) :: String.t() | nil
  defexport(adapter_runtime(adapter), do: Coders.adapter_runtime(adapter))

  @doc "Whether an adapter's name is her writing room's, `writing-room` (dioscuri#23)."
  @spec writing_room?(String.t() | nil) :: boolean()
  defexport(writing_room?(adapter), do: CoderNames.writing_room?(adapter))

  @doc """
  Her coders: the primary runtime, the secondaries, the fallback switch,
  the cap on secondary runs at once, whether her witness set them (else
  derived from her coder adapters in registration order), and which
  secondaries are limited.
  """
  @spec coders(String.t()) :: %{
          primary: String.t() | nil,
          secondaries: [String.t()],
          fallback: boolean(),
          cap: pos_integer(),
          set: boolean(),
          limited: %{optional(String.t()) => map()}
        }
  defexport(coders(id), do: Coders.coders(id))

  @doc "Her witness sets her coders: `%{primary, secondaries, fallback, cap}`, the whole record (sunna#218)."
  @spec set_coders(String.t(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_coders(id, attrs, actor), do: Coders.set(id, attrs, actor))

  @doc "Records her secondary limited (sunna#218): runtime, reset, the run, the step and the primary turn."
  @spec record_secondary_limited(String.t(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(record_secondary_limited(id, attrs, actor),
    do: Coders.record_limited(id, attrs, actor)
  )

  @doc "Clears her limited secondary: `reset` when its time came, `witness` by her witness (sunna#218)."
  @spec clear_secondary_limited(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(clear_secondary_limited(id, runtime, reason, actor),
    do: Coders.clear_limited(id, runtime, reason, actor)
  )

  @doc "Her coder's settings per runtime, the defaults filled in, with the last read and the reported fallbacks (sunna#222)."
  @spec coder_settings(String.t()) :: [map()]
  defexport(coder_settings(id), do: Coders.settings(id))

  @doc "Her witness sets one runtime's coder settings, the whole set (sunna#222)."
  @spec set_coder_settings(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_coder_settings(id, runtime, attrs, actor),
    do: Coders.set_settings(id, runtime, attrs, actor)
  )

  @doc "Her coder's command reads its settings, carrying its fallback records (sunna#222)."
  @spec read_coder_settings(String.t(), String.t(), String.t(), term(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(read_coder_settings(id, command, runtime, fallbacks, actor),
    do: Coders.read_settings(id, command, runtime, fallbacks, actor)
  )

  @doc "What a coder runtime is called where it is read: `Codex`, `Claude Code`."
  @spec runtime_name(String.t() | nil) :: String.t()
  defexport(runtime_name(runtime), do: CoderNames.runtime_name(runtime))

  @doc "Her secondaries' limits, current and cleared, for the bell (sunna#218)."
  @spec coder_limits(String.t()) :: [map()]
  defexport(coder_limits(id), do: Coders.limits(id))

  @doc "Every limited secondary whose reset has passed, across residents (sunna#218's sweep)."
  @spec coder_limits_due(DateTime.t()) :: [map()]
  defexport(coder_limits_due(now), do: Coders.due(now))

  @doc "Renames every resident's `coding-agent` adapter to `coder-claude-code`, its token kept (sunna#217); idempotent."
  @spec rename_coding_agents() :: [String.t()]
  defexport(rename_coding_agents(), do: Coders.rename_coding_agents())

  # ---- the dyad contract and custody (spec §6.12) ----

  @doc "Proposes a contract version (either party): terms, prose, a note; returns the version."
  @spec propose_contract(String.t(), map(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_contract(id, terms, prose, note, actor),
    do: Agreements.propose_contract(id, terms, prose, note, actor)
  )

  @doc "The other party agrees to the open version, with a note."
  @spec agree_contract(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(agree_contract(id, version, note, actor),
    do: Agreements.agree_contract(id, version, note, actor)
  )

  @doc "The other party declines the open version, with a note."
  @spec decline_contract(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(decline_contract(id, version, note, actor),
    do: Agreements.decline_contract(id, version, note, actor)
  )

  @doc "Either party renews the version in force, with a note (spec §6.12, P5); a version is due a year after it was agreed or last renewed."
  @spec renew_contract(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(renew_contract(id, version, note, actor),
    do: Agreements.renew_contract(id, version, note, actor)
  )

  @doc "The contract as it stands: in force, open, the solo-session privacy term, and whether the version in force is due."
  @spec contract(String.t()) :: map()
  defexport(contract(id), do: Agreements.contract(id))

  @doc "Whether a contract switch is on for the resident (agathos-daimon#34): the version in force's value, or the default."
  @spec switch_on?(String.t(), String.t()) :: boolean()
  defexport(switch_on?(id, key), do: Agreements.switch_on?(id, key))

  @doc "The domains' disclosure policies in force (agathos-daimon#53), with their contract version: the catalogue and its filters."
  @spec domain_policies(String.t()) :: %{version: pos_integer() | nil, policies: [map()]}
  defexport(domain_policies(id), do: Agreements.domain_policies(id))

  @doc "What each declared domain covers, in its own words (agathos-daimon#62): `%{{person, domain} => description}`, only those that have one."
  @spec domain_descriptions(String.t()) :: %{{String.t(), String.t()} => String.t()}
  defexport(domain_descriptions(id), do: Agreements.domain_descriptions(id))

  @doc "The domains the agreement in force declares (agathos-daimon#57): the only ones any tag, classification or annotation may name."
  @spec declared_domains(String.t()) :: [%{person: String.t(), domain: String.t()}]
  defexport(declared_domains(id), do: Agreements.declared_domains(id))

  @doc "Whether the agreement in force declares a domain of a person's life (agathos-daimon#57); nil, the common room, always is."
  @spec domain_declared?(String.t(), String.t(), String.t() | nil) :: boolean()
  defexport(domain_declared?(id, person, domain), do: Agreements.declared?(id, person, domain))

  @doc "The switch registry for the resident: every switch, its value in force and in the open proposal."
  @spec switches(String.t()) :: [map()]
  defexport(switches(id), do: Agreements.switches(id))

  @doc "Every contract version, newest first."
  @spec contracts(String.t()) :: [map()]
  defexport(contracts(id), do: Agreements.contracts(id))

  @doc "The contract section the brain reads."
  @spec contract_text(String.t()) :: String.t()
  defexport(contract_text(id), do: Agreements.contract_text(id))

  @doc "The witness proposes a transfer of custody to an account, with a note."
  @spec propose_custody(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(propose_custody(id, to_account_id, note, actor),
    do: Agreements.propose_custody(id, to_account_id, note, actor)
  )

  @doc "The proposed account accepts the transfer, with a note."
  @spec accept_custody(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(accept_custody(id, note, actor), do: Agreements.accept_custody(id, note, actor))

  @doc "The proposed account declines the transfer, with a note."
  @spec decline_custody(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(decline_custody(id, note, actor), do: Agreements.decline_custody(id, note, actor))

  @doc "The witness withdraws the proposal, with a note."
  @spec withdraw_custody(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(withdraw_custody(id, note, actor), do: Agreements.withdraw_custody(id, note, actor))

  @doc "Sets the export wall, locked or revealed, with a note; refused while a transfer is open."
  @spec set_export_wall(String.t(), :locked | :revealed, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_export_wall(id, wall, note, actor),
    do: Agreements.set_export_wall(id, wall, note, actor)
  )

  @doc "The residents whose custody is proposed to an account; platform scope by name."
  @spec custody_proposals_for(String.t()) :: [Oneiroi.AgathosDaimon.Store.Resident.t()]
  defexport(custody_proposals_for(account_id), do: Agreements.custody_proposals_for(account_id))

  @doc "She asks her witness (agathos-daimon#35): kind tool or act, what and why; returns the number."
  @spec ask(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(ask(id, kind, subject, why, actor), do: AskService.ask(id, kind, subject, why, actor))

  @doc "The witness answers an ask: approve or decline an act, noted for a tool, with a note."
  @spec answer_ask(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_ask(id, number, decision, note, actor),
    do: AskService.answer(id, number, decision, note, actor)
  )

  @doc "Every ask, newest first, with its answer."
  @spec asks(String.t()) :: [map()]
  defexport(asks(id), do: AskService.asks(id))

  @doc "Moves a contract switch to its declared safe value, either party alone, with a note (agathos-daimon#38); `{:ok, :moved | :already}`."
  @spec move_switch_to_safety(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, :moved | :already} | {:error, term()}
  defexport(move_switch_to_safety(id, key, note, actor),
    do: Agreements.move_to_safety(id, key, note, actor)
  )

  @doc "Proposes a change to a plugin (agathos-daimon#37): install, remove, on or off, with its why; the proposal's number."
  @spec propose_plugin(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_plugin(id, key, tier, change, note, actor),
    do: PluginService.propose(id, key, tier, change, note, actor)
  )

  @doc "The other party answers a plugin proposal, agreed or declined, with a note."
  @spec answer_plugin(String.t(), pos_integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_plugin(id, number, agree, note, actor),
    do: PluginService.answer(id, number, agree, note, actor)
  )

  @doc "Either party switches an installable plugin off at once, with a note (position #68)."
  @spec switch_plugin_off(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(switch_plugin_off(id, key, tier, note, actor),
    do: PluginService.switch_off(id, key, tier, note, actor)
  )

  @doc "The keys of the plugins installed and on, the slots before plugins carried over the first time."
  @spec plugins_on(String.t(), [String.t()]) :: [String.t()]
  defexport(plugins_on(id, carried), do: PluginService.on_keys(id, carried))

  @doc "The keys installed and on, read only, recording nothing (a trial or a preview reads this)."
  @spec plugins_on_read(String.t(), [String.t()]) :: [String.t()]
  defexport(plugins_on_read(id, carried), do: PluginService.on_keys_read(id, carried))

  @doc "Each plugin's state for the resident."
  @spec plugin_states(String.t()) :: [map()]
  defexport(plugin_states(id), do: PluginService.states(id))

  @doc "Every plugin proposal, newest first."
  @spec plugin_proposals(String.t()) :: [map()]
  defexport(plugin_proposals(id), do: PluginService.proposals(id))

  @doc "The creation flow's eight gifts (agathos-daimon#36): what each writes and the guidance shown with it."
  @spec gifts() :: [map()]
  defexport(gifts(), do: Gifts.all())

  @doc "The gift that writes `file`, or nil (agathos-daimon#39)."
  @spec gift_for(String.t()) :: map() | nil
  defexport(gift_for(file), do: Gifts.for_file(file))

  @doc "The example sets for the gifts' files, read from `priv/creation/examples/` at the call; none is `[]` (agathos-daimon#41)."
  @spec gift_examples() :: [map()]
  defexport(gift_examples(), do: Gifts.examples())

  @doc "The kinds a read's note takes (agathos-daimon#40)."
  @spec note_kinds() :: [String.t()]
  defexport(note_kinds(), do: Oneiroi.AgathosDaimon.Resident.note_kinds())

  @doc "Records a read of one gift's draft (agathos-daimon#40): the notes, the draft's hash and the model; returns its ref."
  @spec record_gift_read(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(record_gift_read(id, read, actor), do: Files.record_read(id, read, actor))

  @doc "The reads of one file's drafts, newest first (agathos-daimon#40)."
  @spec gift_reads(String.t(), String.t()) :: [Oneiroi.AgathosDaimon.Store.GiftRead.t()]
  defexport(gift_reads(id, file), do: Files.reads(id, file))

  @doc "The resident's zone, an IANA name; UTC for one that has none or is not found."
  @spec local_zone(String.t()) :: String.t()
  defexport(local_zone(resident_id), do: Local.zone(resident_id))

  @doc "The instant in `zone`, as `2026-11-04 18:02 PST`."
  @spec local_stamp(String.t(), DateTime.t()) :: String.t()
  defexport(local_stamp(zone, at), span: false, do: Local.stamp(zone, at))

  @doc "The instant's date in `zone`, as `2026-11-04`."
  @spec local_day(String.t(), DateTime.t()) :: String.t()
  defexport(local_day(zone, at), span: false, do: Local.day(zone, at))

  @doc "A custody read off an event's wire form: `{:account, id}` or `:community`."
  defexport(custody_from_wire(wire), span: false, do: Custody.from_wire(wire))

  @doc "Dispatches one of this system's commands (`Commands`) under the caller's site."
  defexport(dispatch_sited(command), do: Router.dispatch_sited(command))

  @doc "The dyad contract's switch declared under `key`, or nil."
  defexport(switch(key), span: false, do: Switches.get(key))

  @doc "The resident's projection row, or nil; the caller holds the scope."
  defexport(resident_row(id), do: Store.get(id))

  @doc "Every resident row with a records remote; the caller holds the platform scope."
  defexport(rows_with_remote(), do: Store.with_remote())

  @doc "The resident row imported from `source` at `root`, or nil; the caller holds the platform scope."
  defexport(imported_row(source, root), do: Store.imported(source, root))
end
