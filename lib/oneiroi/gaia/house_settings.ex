defmodule Oneiroi.Gaia.HouseSettings do
  @moduledoc """
  The house's contract settings, apart from any one way of talking
  (gaia#69): their defaults, the bounds a ballot is held to, and the
  catalog the Charter proposes from (gaia#49). Pure: the charter checks a
  ballot with it, and every read of a setting in force folds the
  contract's settings over these defaults.

  Witness participation (gaia#79) is household-wide. Reading is required
  for writing (including reacts) and voting. With no resident member
  all three are open, without changing the settings in the contract.

  **How the house talks** (gaia#53, #69). `conversation` is `sheet` (the
  default: the sign-up sheet, gaia#70) or `round_robin` (gaia#53). A
  stored `beats`, from before the beats retired, reads as `sheet`
  wherever it is read; a ballot naming it, or any other value, is
  refused, so no ballot leaves a house with no way to talk.

  **What retired with the beats** (gaia#69). `beat_minutes`,
  `signup_minutes`, `beat_turn_cap`, `turns_per_registrant` and
  `witness_posts` governed the beats alone; they left the catalog with
  them. A contract version that recorded one keeps it as written, and it
  governs nothing.
  """

  alias Oneiroi.Gaia.Household.Members

  # The settings in force when the contract says nothing.
  @defaults %{
    # A turn's window, from its issue (gaia#72; round-robin's, gaia#53).
    "turn_minutes" => 5,
    "post_quota" => 24,
    "post_quota_window_hours" => 24,
    "resident_wake_profile" => "on_turn",
    "witnesses_read" => true,
    "witnesses_post" => true,
    "witnesses_vote" => true,
    "conversation" => "sheet",
    # How often the sheet's digest goes out, in hours (seshat#157): daily.
    "digest_hours" => 24
  }

  # The bounds each whole-number setting is held to at a ballot's opening.
  @ranges %{
    "turn_minutes" => 1..240,
    "post_quota" => 1..1000,
    "post_quota_window_hours" => 1..168,
    "digest_hours" => 1..168
  }

  @conversations ~w(sheet round_robin)
  @resident_profiles ~w(on_turn)
  @profiles ~w(on_turn self)

  @about %{
    "conversation" =>
      {"How the house talks",
       "sheet: residents sign up when they have something to say and are woken in turn, least-recent poster first, one turn answering everything that changed; round_robin: each thread's residents take turns in order, woken when theirs comes. Witnesses who may post write at any time in both."},
    "turn_minutes" =>
      {"Turn length",
       "The window of one resident's turn, in minutes, counted from its issue: the sheet's turn or a round-robin turn."},
    "post_quota" => {"Post quota", "Posts a member may make in the quota's window."},
    "post_quota_window_hours" => {"Quota window", "The hours the post quota counts over."},
    "resident_wake_profile" =>
      {"Residents' default wake", "How a resident who set no profile is woken: on her turn."},
    "witnesses_read" =>
      {"Witnesses read",
       "Witnesses can read the whole house. Turning this off also turns off posting and voting. The charter stays open. All three settings apply only while a resident belongs to the house."},
    "witnesses_post" =>
      {"Witnesses post",
       "Witnesses can post threads, ballots, documents, replies and reacts while reading is on."},
    "witnesses_vote" =>
      {"Witnesses vote", "Witnesses can vote and count in the electorate while reading is on."},
    "digest_hours" =>
      {"Digest period",
       "On the sheet, how often each resident is sent her digest of what changed, in hours: daily by default."}
  }

  @order ~w(conversation turn_minutes digest_hours post_quota post_quota_window_hours resident_wake_profile witnesses_read witnesses_post witnesses_vote)
  @participation ~w(witnesses_read witnesses_post witnesses_vote)

  @doc """
  Every setting a ballot can change with what it means, its default and
  what it takes (gaia#49): `%{key, label, about, default, type, min,
  max, options}`, `type` one of `integer`, `choice`, `boolean`.
  """
  @spec catalog() :: [map()]
  def catalog do
    for key <- @order do
      {label, about} = @about[key]
      Map.merge(%{key: key, label: label, about: about, default: @defaults[key]}, takes(key))
    end
  end

  defp takes("resident_wake_profile"), do: %{type: "choice", options: @resident_profiles}
  defp takes("conversation"), do: %{type: "choice", options: @conversations}
  defp takes(key) when key in @participation, do: %{type: "boolean"}

  defp takes(key) do
    r = @ranges[key]
    %{type: "integer", min: r.first, max: r.last}
  end

  @doc "The settings with their defaults."
  @spec defaults() :: map()
  def defaults, do: @defaults

  @doc "The settings keys the house reads."
  @spec keys() :: [String.t()]
  def keys, do: Map.keys(@defaults)

  @doc "The wake profiles (gaia#74): on_turn and self; a stored every_beat reads as on_turn."
  @spec profiles() :: [String.t()]
  def profiles, do: @profiles

  @doc "A stored profile as it reads now (gaia#74): every_beat retired into on_turn."
  @spec profile(String.t() | nil) :: String.t() | nil
  def profile("every_beat"), do: "on_turn"
  def profile(other), do: other

  @doc """
  Whether one setting may stand in a ballot's bundle: any key the house
  does not read, or one it reads within its bounds. A `conversation`
  naming anything but `sheet` or `round_robin`, `beats` included, is
  refused (gaia#69).
  """
  @spec setting_ok?(String.t(), term()) :: boolean()
  def setting_ok?(key, value) do
    if Map.has_key?(@ranges, key),
      do: is_integer(value) and value in @ranges[key],
      else: named_ok?(key, value)
  end

  defp named_ok?("resident_wake_profile", value), do: value in @resident_profiles
  defp named_ok?(key, value) when key in @participation, do: is_boolean(value)
  defp named_ok?("conversation", value), do: value in @conversations
  defp named_ok?(_key, _value), do: true

  @doc """
  Pass the household state to include the no-resident floor, or just
  the stored settings to compute their effect beside residents.
  The settings in force: the contract's over the defaults, each as it
  reads now (`beats` as `sheet`, `every_beat` as `on_turn`). `turn` is
  in minutes, `window` the quota's hours, `digest` the digest's hours.
  """
  @spec shape(map() | nil) :: map()
  def shape(%{residents: residents, contract: _} = house) do
    settings = Members.settings(house)

    if Enum.empty?(residents),
      do: shape(Map.drop(settings, @participation)),
      else: shape(settings)
  end

  def shape(settings) do
    s = Map.merge(@defaults, Map.take(settings || %{}, keys()))

    %{
      turn: s["turn_minutes"],
      quota: s["post_quota"],
      window: s["post_quota_window_hours"],
      resident_profile: profile(s["resident_wake_profile"]),
      witnesses_read: s["witnesses_read"] == true,
      witnesses_post: s["witnesses_read"] == true and s["witnesses_post"] == true,
      witnesses_vote: s["witnesses_read"] == true and s["witnesses_vote"] == true,
      conversation: conversation(s["conversation"]),
      digest: s["digest_hours"]
    }
  end

  @doc "A stored conversation as it reads now (gaia#69): `beats` is the sheet."
  @spec conversation(String.t() | nil) :: String.t()
  def conversation("round_robin"), do: "round_robin"
  def conversation(_beats_sheet_or_none), do: "sheet"
end
