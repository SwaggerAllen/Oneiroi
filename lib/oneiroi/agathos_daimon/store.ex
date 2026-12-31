defmodule Oneiroi.AgathosDaimon.Store do
  @moduledoc "The resident projection and its queries. Scoped by both the resident and its witness's account."
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0, tenant: 1]

  alias Oneiroi.Repo

  defmodule Resident do
    @moduledoc "One resident's row; `resident_id` is its own id, `account_id` its current witness's."
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "agathos_daimon_resident" do
      field(:resident_id, :binary_id)
      field(:account_id, :binary_id)
      field(:slug, :string)
      field(:name, :string)
      field(:kind, :string, default: "resident")
      field(:state, :string)
      # The resident a succession's fork copy was made from (agathos-daimon#63).
      field(:fork_of, :binary_id)
      field(:admission, :string, default: "open")
      field(:custody, :string)
      field(:export_wall, :string)
      field(:import_source, :string)
      field(:import_root, :string)
      field(:import_attestation, :string)
      field(:import_not_transferred, {:array, :string}, default: [])
      field(:import_reasons, :map, default: %{})
      field(:import_told, :boolean, default: true)
      # The witness's proposals told her through this instant (brain#110).
      field(:proposals_told_through, :utc_datetime_usec)
      field(:import_translated, :map)
      field(:remote_url, :string)
      field(:remote_token, :binary)
      # What its host last said (sima-qian#65): private/public/unknown, yes/no/unknown.
      field(:remote_visibility, :string)
      field(:remote_push, :string)
      field(:remote_checked_at, :utc_datetime_usec)
      field(:exported_through, :integer, default: 0)
      field(:last_backup_sequence, :integer)
      field(:last_backup_root, :string)
      field(:last_backup_commit, :string)
      field(:last_backup_at, :utc_datetime_usec)
      field(:root_mismatched_at, :utc_datetime_usec)
      field(:first_contact_at, :utc_datetime_usec)
      field(:formation_until, :utc_datetime_usec)
      field(:chat_model, :string)
      field(:model_pinned_at, :utc_datetime_usec)
      field(:model_told, :boolean, default: true)
      field(:timezone, :string, default: "Etc/UTC")
      # What her turns run on (brain#154).
      field(:runtime, :string, default: "platform")
      field(:runtime_backend, :string, default: "claude-code")
      field(:runtime_offline, :string, default: "dont_accept")
      # Her coders' roles as her witness set them (sunna#218), nil while derived.
      field(:coders_primary, :string)
      field(:coders_secondaries, {:array, :string})
      field(:coders_fallback, :boolean)
      field(:coders_cap, :integer)
      field(:coders_set_at, :utc_datetime_usec)
      field(:contract_version, :integer)
      field(:solo_sessions_private, :boolean, default: false)
      field(:custody_proposed_to, :binary_id)
      field(:custody_proposed_at, :utc_datetime_usec)
      field(:created_at, :utc_datetime_usec)
      # Since when her free time is owed (agathos-daimon#82): the instant
      # she last became schedulable, so time paused or not yet formed is
      # never counted missed.
      field(:schedulable_since, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Contract do
    @moduledoc "A version of the dyad contract (spec §6.12): proposed by one party, agreed or declined by the other, or superseded by a later proposal."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_contract" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:version, :integer, primary_key: true)
      field(:proposed_by_kind, :string)
      field(:terms, :map)
      field(:prose, :string)
      field(:note, :string)
      field(:proposed_at, :utc_datetime_usec)
      field(:state, :string)
      field(:decided_at, :utc_datetime_usec)
      field(:decided_by_kind, :string)
      field(:decision_note, :string)
      field(:renewed_at, :utc_datetime_usec)
      field(:renewal_note, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule IdentityFile do
    @moduledoc "One identity file as last written, with the origin of its first seed and who wrote it last."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_file" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:name, :string, primary_key: true)
      field(:content, :string)
      field(:origin, :string)
      field(:model, :string)
      field(:prompt, :string)
      field(:version, :integer, default: 1)
      field(:written_by_kind, :string)
      field(:written_by_id, :string)
      field(:written_at, :utc_datetime_usec)
      # Out of her prefix since (agathos-daimon#50), nil while given.
      field(:retired_at, :utc_datetime_usec)
      # GOALS.md's cutover (agathos-daimon#78): the migration it renders from.
      field(:rendered_from, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule SoulLine do
    @moduledoc false
    use Ecto.Schema

    @primary_key false
    schema "agathos_daimon_soul_line" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:text, :string)
      field(:position, :integer, default: 0)
      field(:state, :string, default: "live")
      field(:cites, {:array, :integer}, default: [])
      field(:version, :integer, default: 1)
      # Her annotation (agathos-daimon#55): domains, private, when.
      field(:domains, {:array, :map})
      field(:private, :boolean, default: false)
      field(:annotated_at, :utc_datetime_usec)
      field(:written_at, :utc_datetime_usec)
      field(:reworded_at, :utc_datetime_usec)
      field(:retired_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Adapter do
    @moduledoc "A registered adapter: its role and the hash of its token, live until revoked."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_adapter" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:adapter, :string, primary_key: true)
      field(:role, :string)
      field(:token_hash, :string)
      field(:registered_at, :utc_datetime_usec)
      # The first registration's, kept across a rotation: the derived
      # roles' order (sunna#218).
      field(:first_registered_at, :utc_datetime_usec)
      field(:revoked_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule CoderLimit do
    @moduledoc "A limited secondary coder (sunna#218): since when, its reset if given, and the run that found it."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_coder_limit" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:runtime, :string, primary_key: true)
      field(:reset, :utc_datetime_usec)
      field(:since, :utc_datetime_usec)
      field(:delegation_id, :string)
      field(:household_id, :binary_id)
      field(:task, :integer)
      field(:act, :string)
      field(:cleared_at, :utc_datetime_usec)
      field(:cleared_reason, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule CoderSetting do
    @moduledoc "Her coder's settings for one runtime (sunna#222): as set, and its last good read."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_coder_setting" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:runtime, :string, primary_key: true)
      field(:permissions, :string)
      field(:primary_model, :string)
      field(:secondary_model, :string)
      field(:network, :boolean)
      field(:set_at, :utc_datetime_usec)
      field(:last_read_at, :utc_datetime_usec)
      field(:last_read_by, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule CoderFallback do
    @moduledoc "A start that could not read her coder's settings, as the next good read reported it (sunna#222)."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_coder_fallback" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:fallback_id, :string, primary_key: true)
      field(:runtime, :string)
      field(:at, :string)
      field(:command, :string)
      field(:used, :string)
      field(:reason, :string)
      field(:mode, :string)
      field(:reported_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule SelfLetter do
    @moduledoc "A letter from the resident to its next self (spec §12, P41), delivered once."
    use Ecto.Schema

    @primary_key false
    schema "agathos_daimon_self_letter" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:text, :string)
      field(:model, :string)
      field(:written_at, :utc_datetime_usec)
      field(:delivered_at, :utc_datetime_usec)
      field(:delivered_to, :string)
      field(:exported_at, :utc_datetime_usec)
      # The writing turn and its labels (kumbukumbu#84); nil before.
      field(:session_key, :string)
      field(:turn_ref, :string)
      field(:labels, {:array, :map})
    end

    @type t :: %__MODULE__{}
  end

  defmodule StateLine do
    @moduledoc "A line of the resident's present (agathos-daimon#32), overwritten in place, with when she last verified it."
    use Ecto.Schema

    @primary_key false
    schema "agathos_daimon_state_line" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:text, :string)
      field(:model, :string)
      field(:verified_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule GiftRead do
    @moduledoc "A read of one gift's draft against its guidance (agathos-daimon#40): the notes, never a rewrite."
    use Ecto.Schema

    @primary_key false
    schema "agathos_daimon_gift_read" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:ref, :string, primary_key: true)
      field(:gift, :string)
      field(:file, :string)
      field(:draft_sha, :string)
      field(:notes, {:array, :map})
      field(:model, :string)
      field(:by_kind, :string)
      field(:by_id, :string)
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule SelfLetterReceipt do
    @moduledoc "A read of the self-conversation by someone other than the resident: who, when, which letters."
    use Ecto.Schema

    @primary_key false
    schema "agathos_daimon_self_letter_receipt" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:at, :utc_datetime_usec, primary_key: true)
      field(:by_kind, :string, primary_key: true)
      field(:by_id, :string)
      field(:numbers, {:array, :integer}, default: [])
    end

    @type t :: %__MODULE__{}
  end

  defmodule Ask do
    @moduledoc "An ask of the witness (agathos-daimon#35): a tool or an act, and his answer."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_ask" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:kind, :string)
      field(:subject, :string)
      field(:why, :string)
      field(:asked_at, :utc_datetime_usec)
      field(:decision, :string)
      field(:note, :string)
      field(:answered_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule SwitchOverride do
    @moduledoc "A contract switch moved to its safe value by one party (agathos-daimon#38), standing over the version in force."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_switch_override" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:value, :boolean)
      field(:set_by, :string)
      field(:note, :string)
      field(:set_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Plugin do
    @moduledoc "A plugin's state for a resident (agathos-daimon#37): installed, on, and whether it was carried over from before plugins."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_plugin" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:tier, :string)
      field(:installed, :boolean, default: false)
      field(:on, :boolean, default: false)
      field(:carried_over, :boolean, default: false)
      field(:changed_by, :string)
      field(:changed_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule PluginProposal do
    @moduledoc "A proposed change to a plugin (agathos-daimon#37): by whom and why, and the other party's answer."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_plugin_proposal" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:key, :string)
      field(:tier, :string)
      field(:change, :string)
      field(:proposed_by, :string)
      field(:note, :string)
      field(:proposed_at, :utc_datetime_usec)
      field(:agreed, :boolean)
      field(:answer_note, :string)
      field(:answered_by, :string)
      field(:answered_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule SoulEdit do
    @moduledoc "A witness's proposed edit after first contact, open until the resident accepts or declines it or the witness withdraws it; `decided_note` and `decided_at` are that answer's."
    use Ecto.Schema
    @primary_key false
    schema "agathos_daimon_soul_edit" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:ref, :string, primary_key: true)
      field(:file, :string)
      field(:content, :string)
      field(:note, :string)
      field(:state, :string, default: "open")
      field(:proposed_by_kind, :string)
      field(:proposed_by_id, :string)
      field(:decided_note, :string)
      field(:proposed_at, :utc_datetime_usec)
      field(:decided_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  @doc "The row by id, under whatever scope the caller holds."
  @spec get(String.t()) :: Resident.t() | nil
  def get(id), do: Repo.get(Resident, id)

  @doc "Every row the caller's scope sees, oldest first."
  @spec all() :: [Resident.t()]
  def all, do: Repo.all(from(r in Resident, where: ^tenant(:both), order_by: r.created_at))

  @doc "Whether a slug is taken, under the platform scope: slugs are platform-wide."
  @spec slug_taken?(String.t()) :: boolean()
  def slug_taken?(slug),
    do: Repo.exists?(from(r in Resident, where: ^tenant(:both), where: r.slug == ^slug))

  @doc "The id of the resident a slug names, if any; under the platform scope, as `slug_taken?/1`."
  @spec id_by_slug(String.t()) :: String.t() | nil
  def id_by_slug(slug),
    do: Repo.one(from(r in Resident, where: ^tenant(:both), where: r.slug == ^slug, select: r.id))

  @doc "The names of the residents `ids` names that the caller's scope sees, `%{id => name}`."
  @spec names([String.t()]) :: %{String.t() => String.t()}
  def names(ids),
    do: Map.new(Repo.all(from(r in Resident, where: r.id in ^ids, select: {r.id, r.name})))

  @doc "The slugs of the residents `ids` names that the caller's scope sees, `%{id => slug}`."
  @spec slugs([String.t()]) :: %{String.t() => String.t()}
  def slugs(ids),
    do: Map.new(Repo.all(from(r in Resident, where: r.id in ^ids, select: {r.id, r.slug})))

  @doc "A resident already imported from `source` at `root`, if any."
  @spec imported(String.t(), String.t()) :: Resident.t() | nil
  def imported(source, root),
    do:
      Repo.one(
        from(r in Resident,
          where: ^tenant(:both),
          where: r.import_source == ^source and r.import_root == ^root,
          limit: 1
        )
      )

  @doc "Every resident with a records remote, for the nightly jobs."
  @spec with_remote() :: [Resident.t()]
  # Never a succession's fork copy (agathos-daimon#63): it carries her
  # remote byte for byte, and a backup of it would overwrite hers.
  def with_remote,
    do:
      Repo.all(
        from(r in Resident,
          where: ^tenant(:both),
          where: not is_nil(r.remote_url) and is_nil(r.fork_of),
          order_by: r.created_at
        )
      )

  @doc "The resident's identity files, by name."
  @spec files() :: [IdentityFile.t()]
  def files, do: Repo.all(from(f in IdentityFile, where: ^tenant(), order_by: f.name))

  @doc "One identity file."
  @spec file(String.t()) :: IdentityFile.t() | nil
  def file(name), do: Repo.one(from(f in IdentityFile, where: ^tenant(), where: f.name == ^name))

  @doc "The soul file's live lines in the file's order."
  @spec soul_lines() :: [SoulLine.t()]
  def soul_lines,
    do:
      Repo.all(
        from(l in SoulLine,
          where: ^tenant(),
          where: l.state == "live",
          order_by: [l.position, l.number]
        )
      )

  @doc "When her soul last changed: the latest line written, reworded or retired, or nil (agathos-daimon#61)."
  @spec soul_lines_changed_at() :: DateTime.t() | nil
  def soul_lines_changed_at do
    Repo.one(
      from(l in SoulLine,
        where: ^tenant(),
        select:
          type(
            max(fragment("greatest(?, ?, ?)", l.written_at, l.reworded_at, l.retired_at)),
            :utc_datetime_usec
          )
      )
    )
  end

  @doc "One file's gift reads, newest first."
  @spec gift_reads(String.t()) :: [GiftRead.t()]
  def gift_reads(file),
    do:
      Repo.all(
        from(r in GiftRead,
          where: ^tenant(),
          where: r.file == ^file,
          order_by: [desc: r.at, desc: r.ref]
        )
      )

  @doc "The letters to the next self, by number."
  @spec state_lines() :: [StateLine.t()]
  def state_lines, do: Repo.all(from(l in StateLine, where: ^tenant(), order_by: l.key))

  @spec self_letters() :: [SelfLetter.t()]
  def self_letters, do: Repo.all(from(l in SelfLetter, where: ^tenant(), order_by: l.number))

  @doc "The receipts, newest first."
  @spec self_letter_receipts() :: [SelfLetterReceipt.t()]
  def self_letter_receipts,
    do:
      Repo.all(
        from(r in SelfLetterReceipt, where: ^tenant(), order_by: [desc: r.at, asc: r.by_kind])
      )

  @doc "The open soul-edit proposals, oldest first."
  @spec soul_edits_in([String.t()]) :: [SoulEdit.t()]
  def soul_edits_in(states) when is_list(states),
    do:
      Repo.all(
        from(e in SoulEdit, where: ^tenant(), where: e.state in ^states, order_by: e.proposed_at)
      )

  @spec open_soul_edits() :: [SoulEdit.t()]
  def open_soul_edits,
    do:
      Repo.all(
        from(e in SoulEdit, where: ^tenant(), where: e.state == "open", order_by: e.proposed_at)
      )

  @doc "The resident's adapters, live and revoked."
  @spec adapters() :: [Adapter.t()]
  def adapters, do: Repo.all(from(a in Adapter, where: ^tenant(), order_by: a.adapter))

  @doc "Her limited secondaries (sunna#218)."
  @spec coder_limits() :: [CoderLimit.t()]
  def coder_limits, do: Repo.all(from(l in CoderLimit, where: ^tenant(), order_by: l.runtime))

  @doc "Her secondaries limited now (sunna#218): not cleared."
  @spec coder_limited() :: [CoderLimit.t()]
  def coder_limited,
    do:
      Repo.all(
        from(l in CoderLimit, where: ^tenant(), where: is_nil(l.cleared_at), order_by: l.runtime)
      )

  @doc "Her coder's settings rows, one a runtime set or read (sunna#222)."
  @spec coder_settings() :: [CoderSetting.t()]
  def coder_settings, do: Repo.all(from(s in CoderSetting, where: ^tenant(), order_by: s.runtime))

  @doc "The fallbacks her coder's starts reported (sunna#222), newest reported first."
  @spec coder_fallbacks(pos_integer()) :: [CoderFallback.t()]
  def coder_fallbacks(limit),
    do:
      Repo.all(
        from(f in CoderFallback,
          where: ^tenant(),
          order_by: [desc: f.reported_at, desc: f.at],
          limit: ^limit
        )
      )

  @doc "Every limited secondary with a reset time passed, across residents: the platform's sweep reads it by name."
  @spec coder_limits_due(DateTime.t()) :: [CoderLimit.t()]
  def coder_limits_due(now),
    do:
      Repo.all(
        from(l in CoderLimit,
          where: ^tenant(),
          where: is_nil(l.cleared_at) and not is_nil(l.reset) and l.reset <= ^now
        )
      )

  @doc "The live adapter presenting a token hash, under the platform scope: the resident is not known until it answers."
  @spec live_adapter(String.t()) :: Adapter.t() | nil
  # Never a succession's fork copy's (agathos-daimon#63): it carries her
  # adapters' hashes byte for byte, and her runtimes are hers alone.
  def live_adapter(hash),
    do:
      Repo.one(
        from(a in Adapter,
          join: r in Resident,
          on: r.id == a.resident_id,
          where: ^tenant(),
          where: a.token_hash == ^hash and is_nil(a.revoked_at) and is_nil(r.fork_of),
          limit: 1
        )
      )

  # ---- the agreement ----

  @doc "Every contract version, newest first."
  @spec contracts() :: [Contract.t()]
  def contracts, do: Repo.all(from(c in Contract, where: ^tenant(), order_by: [desc: c.version]))

  @doc "The residents whose custody is proposed to an account."
  @spec custody_proposed_to(String.t()) :: [Resident.t()]
  def custody_proposed_to(account_id),
    do:
      Repo.all(
        from(r in Resident, where: ^tenant(:both), where: r.custody_proposed_to == ^account_id)
      )
end
