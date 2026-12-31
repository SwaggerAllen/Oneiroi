defmodule Oneiroi.Gaia.Store do
  @moduledoc """
  Identity's projections and the queries over them (conventions §6):
  function-shaped, never generic CRUD. Every query runs under the scope
  the caller set; the two platform-scoped lookups are named in
  `Oneiroi.Gaia`.
  """
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 1]

  alias Oneiroi.Repo

  defmodule Account do
    @moduledoc "One account; scoped by its own id."
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "gaia_account" do
      field(:account_id, :binary_id)
      field(:email, :string)
      field(:password_hash, :string)
      field(:second_factor, :binary)
      field(:key_ciphertext, :binary)
      field(:key_stored_at, :utc_datetime_usec)
      field(:github_token_ciphertext, :binary)
      field(:github_token_stored_at, :utc_datetime_usec)
      field(:name, :string)
      field(:created_at, :utc_datetime_usec)
    end
  end

  defmodule Seen do
    @moduledoc "How far a witness has read a conversation or a thread (gaia#58): the newest instant they had on screen."
    use Ecto.Schema
    @primary_key false
    schema "gaia_seen" do
      field(:account_id, :binary_id, primary_key: true)
      field(:subject, :string, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:seen_at, :utc_datetime_usec)
    end
  end

  defmodule Session do
    @moduledoc "A session by the hash of its id; the raw id is never stored."
    use Ecto.Schema
    @primary_key {:hash, :string, autogenerate: false}
    schema "gaia_session" do
      field(:account_id, :binary_id)
      field(:opened_at, :utc_datetime_usec)
      field(:expires_at, :utc_datetime_usec)
      field(:closed_at, :utc_datetime_usec)
    end
  end

  defmodule Token do
    @moduledoc "An API token by the hash of its value."
    use Ecto.Schema
    @primary_key {:hash, :string, autogenerate: false}
    schema "gaia_token" do
      field(:account_id, :binary_id)
      field(:label, :string)
      # nil, the account's whole reach; "ops", the operator's reads (gaia#40).
      field(:scope, :string)
      field(:issued_at, :utc_datetime_usec)
      field(:revoked_at, :utc_datetime_usec)
    end
  end

  defmodule PushSubscription do
    @moduledoc "A device of the account's that asked to be told when the resident writes unprompted (gaia#15)."
    use Ecto.Schema
    @primary_key false
    schema "gaia_push_subscription" do
      field(:account_id, :binary_id, primary_key: true)
      field(:endpoint, :string, primary_key: true)
      # The accepted origin it was made from (gaia#81); nil when not recorded.
      field(:origin, :string)
      field(:subscribed_at, :utc_datetime_usec)
    end
  end

  defmodule PushAnswer do
    @moduledoc "The account's answer to the notifications question (gaia#25): subscribed or declined, the latest."
    use Ecto.Schema
    @primary_key false
    schema "gaia_push_answer" do
      field(:account_id, :binary_id, primary_key: true)
      field(:state, :string)
      field(:answered_at, :utc_datetime_usec)
    end
  end

  defmodule Boot do
    @moduledoc "A platform boot (gaia#21): its number, the commit it ran, the one before, whether it changed; platform-scoped."
    use Ecto.Schema
    @primary_key {:id, :string, autogenerate: false}
    schema "gaia_boot" do
      field(:stream_key, :string)
      field(:number, :integer)
      field(:commit, :string)
      field(:previous, :string)
      field(:changed, :boolean)
      field(:booted_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Gate do
    @moduledoc "The front door (gaia#16): one row, `key` \"door\", platform-scoped."
    use Ecto.Schema
    @primary_key {:key, :string, autogenerate: false}
    schema "gaia_gate" do
      field(:state, :string)
      field(:note, :string)
      field(:set_by, :string)
      field(:set_at, :utc_datetime_usec)
    end
  end

  defmodule Setting do
    @moduledoc "A platform setting set on the operator's screen (gaia#23): one row per key, platform-scoped; `value` nil is set to nothing."
    use Ecto.Schema
    @primary_key {:key, :string, autogenerate: false}
    schema "gaia_setting" do
      field(:value, :string)
      field(:note, :string)
      field(:set_by, :string)
      field(:set_at, :utc_datetime_usec)
    end
  end

  defmodule Role do
    @moduledoc "A platform role held by an account (gaia#16): super_admin or admin, and who granted it."
    use Ecto.Schema
    @primary_key false
    schema "gaia_role" do
      field(:account_id, :binary_id, primary_key: true)
      field(:role, :string, primary_key: true)
      field(:note, :string)
      field(:granted_by, :string)
      field(:granted_at, :utc_datetime_usec)
    end
  end

  defmodule Household do
    @moduledoc """
    A household (gaia#17), the billing owner: its founding account and its
    subscription terms. Platform-scoped, because it belongs to every member
    and to no one alone; a member reaches it through a membership row.
    """
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "gaia_household" do
      field(:founded_by, :binary_id)
      field(:founded_at, :utc_datetime_usec)
      field(:plan, :string)
      field(:price_nanos, :integer)
      field(:terms_until, :utc_datetime_usec)
      field(:terms_source, :string)
      field(:terms_note, :string)
      # The workspace's own clock (gaia#41).
      field(:zone, :string, default: "Etc/UTC")
      # The Gitea instance its repositories are on (gaia#43); nil is the
      # primary.
      field(:gitea_instance, :string)
      # Its name for citations (gaia#44), once set; unique.
      field(:slug, :string)
    end
  end

  defmodule HouseCheckin do
    @moduledoc "A check-in for the whole house (gaia#41): its label, its time on the household's clock, and the day and thread it last opened."
    use Ecto.Schema
    @primary_key false
    schema "gaia_house_checkin" do
      field(:set_at, :utc_datetime_usec)
      field(:household_id, :binary_id, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:label, :string)
      field(:time, :string)
      # The schedule it is (sunna/checkins#3); nil until converted.
      field(:template, :string)
      field(:project, :string)
      field(:roles, :map)
      # Its steps' settings by template position (sunna/queue#36).
      field(:settings, :map)
      field(:last_day, :string)
      field(:last_thread, :string)
      field(:last_fired_at, :utc_datetime_usec)
      # Its last missed occurrence: the day, when, and why when the miss
      # says (sunna/checkins#22).
      field(:last_missed_day, :string)
      field(:last_missed_at, :utc_datetime_usec)
      field(:last_missed_note, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule HouseholdWitness do
    @moduledoc "A witness's membership in a household (gaia#17): the account's own row."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_witness" do
      field(:household_id, :binary_id, primary_key: true)
      field(:account_id, :binary_id, primary_key: true)
      field(:joined_at, :utc_datetime_usec)
      field(:signed_version, :integer)
      field(:signed_at, :utc_datetime_usec)
    end
  end

  defmodule HouseholdResident do
    @moduledoc "A resident's membership in a household (gaia#17): the resident's own row."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_resident" do
      field(:household_id, :binary_id, primary_key: true)
      field(:resident_id, :binary_id, primary_key: true)
      field(:joined_at, :utc_datetime_usec)
      field(:signed_version, :integer)
      field(:signed_at, :utc_datetime_usec)
    end
  end

  defmodule HouseholdContract do
    @moduledoc "A version of the household contract (gaia#27, #31): its prose, rules and settings whole, and the ballot that made it."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_contract" do
      field(:household_id, :binary_id, primary_key: true)
      field(:version, :integer, primary_key: true)
      field(:prose, :string)
      field(:rules, {:array, :string}, default: [])
      field(:settings, :map, default: %{})
      field(:bundle, {:array, :map}, default: [])
      field(:ballot, :integer)
      field(:decided_by, :string)
      field(:decided_at, :utc_datetime_usec)
      field(:note, :string)
    end
  end

  defmodule HouseholdBallot do
    @moduledoc "A household ballot (gaia#29, #30): its fixed bundle, its term, and once closed its tally."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_ballot" do
      field(:household_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:thread, :string)
      field(:bundle, {:array, :map})
      field(:term_days, :integer)
      field(:opened_by, :string)
      field(:opened_at, :utc_datetime_usec)
      field(:closes_at, :utc_datetime_usec)
      field(:note, :string)
      field(:closed_at, :utc_datetime_usec)
      field(:passed, :boolean)
      field(:yes, :integer)
      field(:no, :integer)
      field(:members, :integer)
      field(:outcome, :string)
    end
  end

  defmodule HouseholdVote do
    @moduledoc "One member's vote on a household ballot (gaia#30)."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_vote" do
      field(:household_id, :binary_id, primary_key: true)
      field(:ballot, :integer, primary_key: true)
      field(:member_kind, :string, primary_key: true)
      field(:member_id, :binary_id, primary_key: true)
      field(:vote, :string)
      field(:voted_at, :utc_datetime_usec)
    end
  end

  defmodule HouseholdWatch do
    @moduledoc "A resident's watch on one household thread, until an instant (gaia#32); past it, nothing."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_watch" do
      field(:household_id, :binary_id)
      field(:watcher_id, :binary_id)
      field(:thread, :string)
      field(:until, :utc_datetime_usec)
      field(:watched_at, :utc_datetime_usec)
    end
  end

  defmodule RoundThread do
    @moduledoc "A round-robin thread (gaia#53): its round, its order, whose turn is live, stopped or not, who opted out."
    use Ecto.Schema
    @primary_key false
    schema "gaia_round_thread" do
      field(:household_id, :binary_id)
      field(:thread, :string)
      field(:round, :integer)
      field(:order, {:array, :binary_id})
      field(:stopped, :boolean)
      field(:optout, {:array, :binary_id})
      field(:live_turn, :string)
      field(:changed_at, :utc_datetime_usec)
      # Why its rounds stopped (gaia#78): `wakes_failed`, or nil for
      # silence.
      field(:stop_reason, :string)
    end
  end

  defmodule RoundFailing do
    @moduledoc "A resident's consecutive failed round turns in a space, and her suspension from its rounds (gaia#78)."
    use Ecto.Schema
    @primary_key false
    schema "gaia_round_failing" do
      field(:household_id, :binary_id)
      field(:resident_id, :binary_id)
      field(:failures, :integer)
      field(:suspended_at, :utc_datetime_usec)
      field(:changed_at, :utc_datetime_usec)
    end
  end

  defmodule RoundTurn do
    @moduledoc "A turn issued in a round-robin thread (gaia#53): the token, whose, until when, how it was spent, and an answer the window closed under (brain#149)."
    use Ecto.Schema
    @primary_key false
    schema "gaia_round_turn" do
      field(:household_id, :binary_id)
      field(:turn_id, :string)
      field(:thread, :string)
      field(:round, :integer)
      field(:resident_id, :binary_id)
      field(:issued_at, :utc_datetime_usec)
      field(:expires_at, :utc_datetime_usec)
      field(:outcome, :string)
      field(:spent_at, :utc_datetime_usec)
      # A wake that ended after the window closed the turn (brain#149):
      # when, the answer it composed and that was never posted (nil when
      # it had none), its turn's ref, and the reply it became once she
      # posted it herself. Her words: read by her alone.
      field(:wake_ended_at, :utc_datetime_usec)
      field(:kept, :string)
      field(:kept_ref, :string)
      field(:kept_posted, :integer)
      field(:kept_posted_at, :utc_datetime_usec)
      # A single turn, outside the thread's rounds (gaia#65).
      field(:direct, :boolean, default: false)
      # Its wake's failure (gaia#78): on a `wake_failed` turn, or an
      # expired one whose wake failed late.
      field(:failed_stage, :string)
      field(:failed_kind, :string)
      field(:failed_reason, :string)
    end
  end

  defmodule HouseholdMute do
    @moduledoc "A member's mentions in the house, muted or heard (gaia#46): `thread` \"\" for the whole house; the latest set wins."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_mute" do
      field(:household_id, :binary_id)
      field(:member_id, :binary_id)
      field(:member_kind, :string)
      field(:thread, :string)
      field(:muted, :boolean)
      field(:set_at, :utc_datetime_usec)
    end
  end

  defmodule HouseholdPush do
    @moduledoc "A witness's push for a household event (gaia#57): round_end or rounds_stopped, on or off; none set is on."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_push" do
      field(:household_id, :binary_id, primary_key: true)
      field(:member_id, :binary_id, primary_key: true)
      field(:kind, :string, primary_key: true)
      field(:on, :boolean)
      field(:set_at, :utc_datetime_usec)
    end
  end

  defmodule HouseholdBeatMember do
    @moduledoc "A member's place in the household's beats (gaia#35, #37): her wake profile and the opportunities she has missed."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_beat_member" do
      field(:household_id, :binary_id, primary_key: true)
      field(:member_kind, :string, primary_key: true)
      field(:member_id, :binary_id, primary_key: true)
      field(:profile, :string)
      field(:missed, :integer, default: 0)
    end
  end

  defmodule HouseholdRegistration do
    @moduledoc "A resident's registration for one beat (gaia#35, #39), until that beat closes."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_registration" do
      field(:household_id, :binary_id, primary_key: true)
      field(:speaker_id, :binary_id, primary_key: true)
      field(:beat_top, :utc_datetime_usec, primary_key: true)
      field(:registered_at, :utc_datetime_usec)
    end
  end

  defmodule HouseholdTurn do
    @moduledoc "A household turn (gaia#36): whose, in which beat, when it fired, its guideline, and how it ended."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_turn" do
      field(:household_id, :binary_id, primary_key: true)
      field(:turn, :integer, primary_key: true)
      field(:speaker_id, :binary_id)
      field(:beat_top, :utc_datetime_usec)
      field(:fired_at, :utc_datetime_usec)
      field(:ends_by, :utc_datetime_usec)
      field(:opened_by, :string)
      field(:missed, :integer, default: 0)
      field(:ended_at, :utc_datetime_usec)
      field(:outcome, :string)
      field(:note, :string)
    end
  end

  defmodule HouseholdBeat do
    @moduledoc "A closed household beat (gaia#38): its turns with their outcomes, who it passed over, and the registrations that ended with it."
    use Ecto.Schema
    @primary_key false
    schema "gaia_household_beat" do
      field(:household_id, :binary_id, primary_key: true)
      field(:beat_top, :utc_datetime_usec, primary_key: true)
      field(:closed_at, :utc_datetime_usec)
      field(:turns, {:array, :map}, default: [])
      field(:passed_over, {:array, :binary_id}, default: [])
      field(:consumed, {:array, :binary_id}, default: [])
      field(:carried, {:array, :binary_id}, default: [])
      field(:note, :string)
    end
  end

  defmodule Workspace do
    @moduledoc """
    A workspace (gaia#61): a succession's own repository and roster, its
    parent household, the resident it is for, the episode, whether a dry
    run, and its state (open, archived, removed). Platform-scoped as the
    household is; a member reaches it through a membership row.
    """
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "gaia_workspace" do
      field(:kind, :string)
      field(:household_id, :binary_id)
      field(:resident_id, :binary_id)
      field(:episode, :integer)
      field(:dry_run, :boolean, default: false)
      field(:state, :string)
      field(:opened_at, :utc_datetime_usec)
      field(:closed_at, :utc_datetime_usec)
    end
  end

  defmodule WorkspaceWitness do
    @moduledoc "A witness's place on a workspace's roster (gaia#61): the account's own row."
    use Ecto.Schema
    @primary_key false
    schema "gaia_workspace_witness" do
      field(:workspace_id, :binary_id, primary_key: true)
      field(:account_id, :binary_id, primary_key: true)
      field(:joined_at, :utc_datetime_usec)
    end
  end

  defmodule WorkspaceResident do
    @moduledoc "A resident's place on a workspace's roster (gaia#61): the resident's own row."
    use Ecto.Schema
    @primary_key false
    schema "gaia_workspace_resident" do
      field(:workspace_id, :binary_id, primary_key: true)
      field(:resident_id, :binary_id, primary_key: true)
      field(:joined_at, :utc_datetime_usec)
    end
  end

  defmodule Invite do
    @moduledoc "An invite code's SKU and its standing (gaia#18), platform-scoped; the code only as its hash."
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "gaia_invite" do
      field(:code_hash, :string)
      field(:plan, :string)
      field(:price_nanos, :integer)
      field(:discount_pct, :integer)
      field(:term_days, :integer)
      field(:uses, :integer)
      field(:redeemed, :integer, default: 0)
      field(:expires_at, :utc_datetime_usec)
      field(:note, :string)
      field(:issued_by, :string)
      field(:issued_at, :utc_datetime_usec)
      field(:revoked_at, :utc_datetime_usec)
      field(:revoke_note, :string)
    end
  end

  defmodule InviteRedemption do
    @moduledoc "One redemption of an invite (gaia#18): the household it granted terms to."
    use Ecto.Schema
    @primary_key false
    schema "gaia_invite_redemption" do
      field(:invite_id, :binary_id, primary_key: true)
      field(:household_id, :binary_id, primary_key: true)
      field(:redeemed_at, :utc_datetime_usec)
    end
  end

  defmodule Feedback do
    @moduledoc "A platform report (gaia#20): a bug or a feature request, its reporter, its words, its status, and its triage candidate (gaia#66)."
    use Ecto.Schema
    @primary_key {:id, :string, autogenerate: false}
    schema "gaia_feedback" do
      field(:stream_key, :string)
      field(:number, :integer)
      field(:kind, :string)
      field(:surface, :string)
      field(:body, :string)
      field(:trace_id, :string)
      field(:author_kind, :string)
      field(:author_id, :binary_id)
      field(:account_id, :binary_id)
      field(:resident_id, :binary_id)
      field(:status, :string)
      field(:note, :string)
      field(:filed_at, :utc_datetime_usec)
      field(:moved_at, :utc_datetime_usec)
      field(:moved_by, :string)
      # Its triage candidate (gaia#66), if converted: the latest.
      field(:candidate_disposition, :string)
      field(:candidate_duplicate_of, :integer)
      field(:candidate_delivered_by, :string)
      field(:candidate_task, :integer)
      field(:candidate_note, :string)
      field(:candidate_by, :string)
      field(:candidate_at, :utc_datetime_usec)
      # A memory report's description (gaia#67), nil on the others: the
      # filing it was made by, correction or not-found, its reason and an
      # other's text, the record's kind and the day it was filed.
      field(:memory_key, :string)
      field(:memory_kind, :string)
      field(:memory_reason, :string)
      field(:memory_other, :string)
      field(:memory_record_kind, :string)
      field(:memory_day, :string)
    end
  end

  defmodule Witnessing do
    @moduledoc "The relation from an account to a resident, with a start and an end; visible to both scopes."
    use Ecto.Schema
    @primary_key false
    schema "gaia_witnessing" do
      field(:account_id, :binary_id, primary_key: true)
      field(:resident_id, :binary_id, primary_key: true)
      field(:started_at, :utc_datetime_usec)
      field(:ended_at, :utc_datetime_usec)
    end
  end

  @doc "The account with `email`, case-insensitively, or nil."
  @spec account_by_email(String.t()) :: Account.t() | nil
  def account_by_email(email) do
    downcased = String.downcase(email)

    Repo.one(
      from(a in Account,
        where: ^tenant(:account_id),
        where: fragment("lower(?)", a.email) == ^downcased
      )
    )
  end

  @doc "The account by id, or nil."
  @spec account(String.t()) :: Account.t() | nil
  def account(id), do: Repo.get(Account, id)

  @doc "A witness's seen marks for each of `subjects` (gaia#58): `%{subject => %{key => seen_at}}`."
  def seen_of(account_id, subjects) do
    found =
      Repo.all(
        from(s in Seen,
          where: s.account_id == ^account_id and s.subject in ^subjects,
          select: {s.subject, s.key, s.seen_at}
        )
      )
      |> Enum.group_by(&elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})

    Map.new(subjects, &{&1, Map.new(Map.get(found, &1, []))})
  end

  @doc "A witness's seen marks for one subject (gaia#58): `%{key => seen_at}`."
  def seen(account_id, subject) do
    Repo.all(
      from(s in Seen,
        where: s.account_id == ^account_id and s.subject == ^subject,
        select: {s.key, s.seen_at}
      )
    )
    |> Map.new()
  end

  @doc "A live session by hash: open, unexpired at `now`."
  @spec live_session(String.t(), DateTime.t()) :: Session.t() | nil
  def live_session(hash, now) do
    Repo.one(
      from(s in Session,
        where: ^tenant(:account_id),
        where: s.hash == ^hash and is_nil(s.closed_at) and s.expires_at > ^now
      )
    )
  end

  @doc "An account's tokens, newest first, without the tokens (gaia#40)."
  def tokens(account_id),
    do:
      Repo.all(
        from(t in Token,
          where: t.account_id == ^account_id,
          order_by: [desc: t.issued_at],
          select: %{
            hash: t.hash,
            label: t.label,
            scope: t.scope,
            issued_at: t.issued_at,
            revoked_at: t.revoked_at
          }
        )
      )

  @doc "A live token by hash."
  @spec live_token(String.t()) :: Token.t() | nil
  def live_token(hash),
    do:
      Repo.one(
        from(t in Token,
          where: ^tenant(:account_id),
          where: t.hash == ^hash and is_nil(t.revoked_at)
        )
      )

  @doc "The resident ids an account witnesses now."
  @spec witnessed(String.t()) :: [String.t()]
  def witnessed(account_id) do
    Repo.all(
      from(s in Witnessing,
        where: s.account_id == ^account_id and is_nil(s.ended_at),
        select: s.resident_id,
        order_by: s.started_at
      )
    )
  end

  @doc false
  # The same, each with when its witnessing began: a caller that must not
  # vary breaks a tie of instants itself.
  def witnessed_since(account_id) do
    Repo.all(
      from(s in Witnessing,
        where: s.account_id == ^account_id and is_nil(s.ended_at),
        select: {s.resident_id, s.started_at},
        order_by: s.started_at
      )
    )
  end

  @doc "Whether `account_id` witnesses `resident_id` now."
  @spec witness?(String.t(), String.t()) :: boolean()
  def witness?(account_id, resident_id) do
    Repo.exists?(
      from(s in Witnessing,
        where:
          s.account_id == ^account_id and s.resident_id == ^resident_id and is_nil(s.ended_at)
      )
    )
  end
end
