defmodule Oneiroi.Gaia.Projectors.Accounts do
  @moduledoc "Folds the account stream into identity's four projections."
  use Oneiroi.Projection, name: "gaia_accounts"

  alias Ecto.Multi
  alias Oneiroi.Gaia.Events

  alias Oneiroi.Gaia.Store.{
    Account,
    PushAnswer,
    PushSubscription,
    Seen,
    Session,
    Token,
    Witnessing
  }

  fold(%Events.AccountCreated{} = e, _metadata, fn multi ->
    Multi.insert(multi, :account, %Account{
      id: e.id,
      account_id: e.id,
      email: e.email,
      password_hash: e.password_hash,
      created_at: e.at
    })
  end)

  fold(%Events.SecondFactorEnrolled{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :second_factor, account(e.id),
      set: [second_factor: Base.decode64!(e.secret_ciphertext)]
    )
  end)

  fold(%Events.PushSubscribed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :push,
      %PushSubscription{
        account_id: e.id,
        endpoint: e.endpoint,
        origin: e.origin,
        subscribed_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:account_id, :endpoint]
    )
    |> answer(e.id, "subscribed", e.at)
  end)

  # The notifications question's answer (gaia#25): the latest of a
  # device subscribing and "No thanks".
  fold(%Events.PushDeclined{} = e, _metadata, fn multi ->
    answer(multi, e.id, "declined", e.at)
  end)

  fold(%Events.PushUnsubscribed{} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :push,
      push(e.id, e.endpoint)
    )
  end)

  fold(%Events.KeyStored{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :key, account(e.id),
      set: [key_ciphertext: Base.decode64!(e.key_ciphertext), key_stored_at: e.at]
    )
  end)

  fold(%Events.KeyRevoked{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :key_revoked, account(e.id),
      set: [key_ciphertext: nil, key_stored_at: nil]
    )
  end)

  fold(%Events.GithubTokenStored{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :github, account(e.id),
      set: [
        github_token_ciphertext: Base.decode64!(e.token_ciphertext),
        github_token_stored_at: e.at
      ]
    )
  end)

  fold(%Events.GithubTokenRevoked{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :github_revoked, account(e.id),
      set: [github_token_ciphertext: nil, github_token_stored_at: nil]
    )
  end)

  fold(%Events.SeenMarked{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :seen,
      %Seen{account_id: e.id, subject: e.subject, key: e.key, seen_at: e.seen_at},
      on_conflict: [set: [seen_at: e.seen_at]],
      conflict_target: [:account_id, :subject, :key]
    )
  end)

  fold(%Events.WitnessNamed{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :named, account(e.id), set: [name: e.name])
  end)

  fold(%Events.SessionOpened{} = e, _metadata, fn multi ->
    Multi.insert(multi, :session, %Session{
      hash: e.session_hash,
      account_id: e.id,
      opened_at: e.at,
      expires_at: e.expires_at
    })
  end)

  fold(%Events.SessionClosed{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :closed, session(e.session_hash), set: [closed_at: e.at])
  end)

  fold(%Events.TokenIssued{} = e, _metadata, fn multi ->
    Multi.insert(multi, :token, %Token{
      hash: e.token_hash,
      account_id: e.id,
      label: e.label,
      scope: Map.get(e, :scope),
      issued_at: e.at
    })
  end)

  fold(%Events.TokenRevoked{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :revoked, token(e.token_hash), set: [revoked_at: e.at])
  end)

  fold(%Events.WitnessingStarted{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :witnessing,
      %Witnessing{account_id: e.id, resident_id: e.resident_id, started_at: e.at},
      on_conflict: [set: [started_at: e.at, ended_at: nil]],
      conflict_target: [:account_id, :resident_id]
    )
  end)

  fold(%Events.WitnessingEnded{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :ended, witnessing(e.id, e.resident_id), set: [ended_at: e.at])
  end)

  import Ecto.Query, only: [from: 2]

  defp account(id), do: from(a in Account, where: a.id == ^id)

  defp answer(multi, id, answer, at),
    do:
      Multi.insert(
        multi,
        :push_answer,
        %PushAnswer{account_id: id, state: answer, answered_at: at},
        on_conflict: [set: [state: answer, answered_at: at]],
        conflict_target: [:account_id]
      )

  defp push(id, endpoint),
    do: from(p in PushSubscription, where: p.account_id == ^id and p.endpoint == ^endpoint)

  # A session's and a token's hash is of a random secret, unique across
  # the store by construction, and the account stream is never replayed
  # into a copy (sima-qian#20), so the hash alone names one row.
  # oneiroi:allow projector_scope
  defp session(hash), do: from(s in Session, where: s.hash == ^hash)
  # oneiroi:allow projector_scope
  defp token(hash), do: from(t in Token, where: t.hash == ^hash)

  defp witnessing(a, r),
    do: from(s in Witnessing, where: s.account_id == ^a and s.resident_id == ^r)
end
