defmodule Oneiroi.Gaia.Account do
  @moduledoc """
  The account aggregate on `account-<id>` (spec §3.1). Pure: no clock,
  no randomness, no ids minted here; every instant and every hash arrives
  on the command (conventions §6).
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events

  defstruct [
    :id,
    :email,
    :password_hash,
    :second_factor,
    :name,
    key?: false,
    github?: false,
    sessions: MapSet.new(),
    tokens: MapSet.new(),
    witnessings: MapSet.new(),
    push: MapSet.new(),
    seen: %{},
    push_answer: nil,
    pushed: MapSet.new()
  ]

  @type t :: %__MODULE__{}

  # ---- execute ----

  def execute(%__MODULE__{id: nil}, %Commands.CreateAccount{} = c) do
    %Events.AccountCreated{
      actor: c.actor,
      at: c.at,
      id: c.id,
      email: c.email,
      password_hash: c.password_hash
    }
  end

  def execute(%__MODULE__{id: id}, %Commands.CreateAccount{}),
    do: {:error, Error.new(:gaia_account_exists, :gaia_account_create_exists, account_id: id)}

  def execute(%__MODULE__{id: nil}, command),
    do:
      {:error,
       Error.new(:gaia_no_such_account, :gaia_account_absent, account_id: Map.get(command, :id))}

  def execute(%__MODULE__{} = _a, %Commands.EnrollSecondFactor{} = c) do
    %Events.SecondFactorEnrolled{
      actor: c.actor,
      at: c.at,
      id: c.id,
      secret_ciphertext: c.secret_ciphertext
    }
  end

  def execute(%__MODULE__{} = _a, %Commands.OpenSession{} = c) do
    %Events.SessionOpened{
      actor: c.actor,
      at: c.at,
      id: c.id,
      session_hash: c.session_hash,
      expires_at: c.expires_at
    }
  end

  def execute(%__MODULE__{sessions: sessions}, %Commands.CloseSession{} = c) do
    if MapSet.member?(sessions, c.session_hash),
      do: %Events.SessionClosed{actor: c.actor, at: c.at, id: c.id, session_hash: c.session_hash},
      else: {:error, Error.new(:gaia_not_a_principal, :gaia_account_close_session_absent)}
  end

  # "truss" (truss#3): a daemon's token, which holds the truss socket
  # and opens nothing else.
  def execute(%__MODULE__{}, %Commands.IssueToken{scope: scope})
      when scope not in [nil, "ops", "truss"],
      do: {:error, Error.new(:gaia_token_scope_invalid, :gaia_account_issue_token_scope_invalid)}

  def execute(%__MODULE__{}, %Commands.IssueToken{} = c) do
    %Events.TokenIssued{
      actor: c.actor,
      at: c.at,
      id: c.id,
      token_hash: c.token_hash,
      label: c.label,
      scope: c.scope
    }
  end

  def execute(%__MODULE__{tokens: tokens}, %Commands.RevokeToken{} = c) do
    if MapSet.member?(tokens, c.token_hash),
      do: %Events.TokenRevoked{actor: c.actor, at: c.at, id: c.id, token_hash: c.token_hash},
      else: {:error, Error.new(:gaia_no_such_token, :gaia_account_revoke_token_absent)}
  end

  # Storing over a stored key is the rotation; the log keeps both.
  def execute(%__MODULE__{}, %Commands.StoreKey{} = c) do
    %Events.KeyStored{actor: c.actor, at: c.at, id: c.id, key_ciphertext: c.key_ciphertext}
  end

  def execute(%__MODULE__{key?: true}, %Commands.RevokeKey{} = c),
    do: %Events.KeyRevoked{actor: c.actor, at: c.at, id: c.id}

  def execute(%__MODULE__{}, %Commands.RevokeKey{}),
    do: {:error, Error.new(:gaia_no_key, :gaia_account_revoke_key_absent)}

  # The GitHub read token (gaia#24), the witness's alone, as the key is.
  def execute(%__MODULE__{}, %Commands.StoreGithubToken{} = c),
    do: %Events.GithubTokenStored{
      actor: c.actor,
      at: c.at,
      id: c.id,
      token_ciphertext: c.token_ciphertext
    }

  def execute(%__MODULE__{github?: true}, %Commands.RevokeGithubToken{} = c),
    do: %Events.GithubTokenRevoked{actor: c.actor, at: c.at, id: c.id}

  def execute(%__MODULE__{}, %Commands.RevokeGithubToken{}),
    do: {:error, Error.new(:gaia_no_github_token, :gaia_account_revoke_github_absent)}

  # The witness's name (gaia#45); the same name again is no event.
  # A mark only moves forward (gaia#58): reading an older screen again
  # is no event.
  def execute(%__MODULE__{seen: seen}, %Commands.MarkSeen{} = c) do
    cond do
      not (is_binary(c.subject) and c.subject != "" and is_binary(c.key) and c.key != "" and
               match?(%DateTime{}, c.seen_at)) ->
        {:error, Error.new(:gaia_seen_invalid, :gaia_account_seen_shape)}

      DateTime.compare(Map.get(seen, {c.subject, c.key}, ~U[1970-01-01 00:00:00Z]), c.seen_at) !=
          :lt ->
        []

      true ->
        %Events.SeenMarked{
          actor: c.actor,
          at: c.at,
          id: c.id,
          subject: c.subject,
          key: c.key,
          seen_at: c.seen_at
        }
    end
  end

  def execute(%__MODULE__{name: name}, %Commands.NameWitness{name: name}), do: []

  def execute(%__MODULE__{}, %Commands.NameWitness{} = c),
    do: %Events.WitnessNamed{actor: c.actor, at: c.at, id: c.id, name: c.name}

  # A device subscribes once and unsubscribes once (gaia#15): the same
  # endpoint again is no event either way.
  def execute(%__MODULE__{push: push}, %Commands.SubscribePush{} = c) do
    if MapSet.member?(push, c.endpoint),
      do: [],
      else: %Events.PushSubscribed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        endpoint: c.endpoint,
        origin: c.origin
      }
  end

  def execute(%__MODULE__{push: push}, %Commands.UnsubscribePush{} = c) do
    if MapSet.member?(push, c.endpoint),
      do: %Events.PushUnsubscribed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        endpoint: c.endpoint,
        reason: c.reason
      },
      else: []
  end

  # The notifications question (gaia#25): "No thanks" is recorded once,
  # and again only after a subscription answered it the other way.
  def execute(%__MODULE__{push_answer: :declined}, %Commands.DeclinePush{}), do: []

  def execute(%__MODULE__{}, %Commands.DeclinePush{} = c),
    do: %Events.PushDeclined{actor: c.actor, at: c.at, id: c.id}

  # One push per needs-you entry, ever (gaia#26): of the entries named,
  # only those never pushed for this resident are recorded; none new is
  # no event, and so no push.
  def execute(%__MODULE__{pushed: pushed}, %Commands.RecordNeedsYouPush{} = c) do
    fresh =
      c.entries
      |> Enum.map(&%{"kind" => to_string(&1["kind"]), "ref" => to_string(&1["ref"])})
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(pushed, pushed_key(c.resident_id, &1)))

    if fresh == [],
      do: [],
      else: %Events.NeedsYouPushed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        entries: fresh
      }
  end

  # Idempotent on purpose: the witnessing handler replays (conventions §7).
  def execute(%__MODULE__{witnessings: s}, %Commands.StartWitnessing{} = c) do
    if MapSet.member?(s, c.resident_id),
      do: [],
      else: %Events.WitnessingStarted{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id
      }
  end

  def execute(%__MODULE__{witnessings: s}, %Commands.EndWitnessing{} = c) do
    if MapSet.member?(s, c.resident_id),
      do: %Events.WitnessingEnded{actor: c.actor, at: c.at, id: c.id, resident_id: c.resident_id},
      else: []
  end

  # ---- apply ----

  def apply(%__MODULE__{} = a, %Events.AccountCreated{} = e) do
    %{a | id: e.id, email: e.email, password_hash: e.password_hash}
  end

  def apply(%__MODULE__{} = a, %Events.SecondFactorEnrolled{} = e),
    do: %{a | second_factor: e.secret_ciphertext}

  def apply(%__MODULE__{} = a, %Events.SessionOpened{} = e),
    do: %{a | sessions: MapSet.put(a.sessions, e.session_hash)}

  def apply(%__MODULE__{} = a, %Events.SessionClosed{} = e),
    do: %{a | sessions: MapSet.delete(a.sessions, e.session_hash)}

  def apply(%__MODULE__{} = a, %Events.TokenIssued{} = e),
    do: %{a | tokens: MapSet.put(a.tokens, e.token_hash)}

  def apply(%__MODULE__{} = a, %Events.TokenRevoked{} = e),
    do: %{a | tokens: MapSet.delete(a.tokens, e.token_hash)}

  def apply(%__MODULE__{} = a, %Events.KeyStored{}), do: %{a | key?: true}
  def apply(%__MODULE__{} = a, %Events.KeyRevoked{}), do: %{a | key?: false}
  def apply(%__MODULE__{} = a, %Events.GithubTokenStored{}), do: %{a | github?: true}
  def apply(%__MODULE__{} = a, %Events.GithubTokenRevoked{}), do: %{a | github?: false}
  def apply(%__MODULE__{} = a, %Events.WitnessNamed{} = e), do: %{a | name: e.name}

  def apply(%__MODULE__{} = a, %Events.SeenMarked{} = e),
    do: %{a | seen: Map.put(a.seen, {e.subject, e.key}, e.seen_at)}

  def apply(%__MODULE__{} = a, %Events.PushSubscribed{} = e),
    do: %{a | push: MapSet.put(a.push, e.endpoint), push_answer: :subscribed}

  def apply(%__MODULE__{} = a, %Events.PushDeclined{}), do: %{a | push_answer: :declined}

  def apply(%__MODULE__{} = a, %Events.NeedsYouPushed{} = e),
    do: %{
      a
      | pushed: Enum.reduce(e.entries, a.pushed, &MapSet.put(&2, pushed_key(e.resident_id, &1)))
    }

  def apply(%__MODULE__{} = a, %Events.PushUnsubscribed{} = e),
    do: %{a | push: MapSet.delete(a.push, e.endpoint)}

  def apply(%__MODULE__{} = a, %Events.WitnessingStarted{} = e),
    do: %{a | witnessings: MapSet.put(a.witnessings, e.resident_id)}

  def apply(%__MODULE__{} = a, %Events.WitnessingEnded{} = e),
    do: %{a | witnessings: MapSet.delete(a.witnessings, e.resident_id)}

  # An entry recorded at the push carries string keys; the same entry read
  # back from the stored event carries atom keys. Both are one key (gaia#26):
  # a rebuild that met only the second crashed every command on the account,
  # sign-in included (2026-11-11).
  defp pushed_key(resident_id, %{"kind" => kind, "ref" => ref}), do: {resident_id, kind, ref}
  defp pushed_key(resident_id, %{kind: kind, ref: ref}), do: {resident_id, kind, ref}
end
