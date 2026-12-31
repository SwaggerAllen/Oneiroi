defmodule Oneiroi.Gaia.Accounts do
  @moduledoc """
  Identity's service functions, behind `Oneiroi.Gaia`'s exports. The
  command edge: ids, hashes, random ids and instants are made here and
  handed to the aggregate, which stays pure (conventions §6).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Config
  alias Oneiroi.Config.Secret
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Door
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Principal
  alias Oneiroi.Gaia.Router
  alias Oneiroi.Gaia.Store
  alias Oneiroi.Gaia.Throttle
  alias Oneiroi.Scope

  # What a secret shown once says when its record is in and the read copy
  # behind it (conventions §8).
  @not_ready_yet "recorded; it may take a moment before it works"

  @doc "Creates an account; the password is hashed here and only the hash travels."
  def create(email, password, %Actor{} = actor) when is_binary(email) and is_binary(password) do
    id = Ecto.UUID.generate()

    command = %Commands.CreateAccount{
      actor: actor,
      at: Clock.now(),
      id: id,
      email: String.trim(email),
      password_hash: Argon2.hash_pwd_salt(password)
    }

    with {:ok, _events} <- Router.dispatch_sited(command), do: {:ok, id}
  end

  @doc """
  Verifies the credentials and opens a session. The lookup runs under the
  platform scope by name: the principal is not known until it answers.
  On a failure to verify the throttle's delay is applied before
  answering, and a missing account costs a hash verification too, so an
  email's existence cannot be read off the clock.

  Credentials that verified and a session the store could not open are
  `gaia_session_unavailable`, unthrottled: the steward's login answered
  401 invalid credentials during a deploy's overlap, when the session's
  dispatch timed out waiting on a projector, and each retry of the right
  password grew the delay. A session recorded whose read copy had not
  caught up is `gaia_session_not_ready`, unthrottled too: it can sign
  nobody in, and logging in again opens a new one.
  """
  def login(email, password, code) do
    now = Clock.now()
    account = Scope.platform(fn -> Store.account_by_email(email) end)

    with {:ok, account} <- verify_password(account, password),
         :ok <- verify_second_factor(account, code) do
      Throttle.clear(email)
      open_session(account, now)
    else
      :code_required ->
        slow(email)
        {:error, Error.new(:gaia_second_factor_required, :gaia_login_code_missing)}

      # One site for an unknown email, a wrong password and a wrong code:
      # the site rides the 401, and three would tell apart what the
      # clock is kept from telling.
      :invalid ->
        slow(email)
        {:error, Error.new(:gaia_invalid_credentials, :gaia_login_credentials_invalid)}
    end
  end

  defp open_session(account, now) do
    raw = random()

    command = %Commands.OpenSession{
      actor: Actor.new(:witness, account.id),
      at: now,
      id: account.id,
      session_hash: hash(raw),
      expires_at: DateTime.add(now, Config.fetch!(:gaia, :session_ttl_days), :day)
    }

    case Router.dispatch_sited(command) do
      {:ok, _events} ->
        {:ok, raw, %Principal{account_id: account.id, email: account.email, via: :session}}

      # Recorded, and the sessions' read copy had not caught up: a session
      # it lacks signs nobody in, so this stays a failure with words of its
      # own (conventions §8). Logging in again opens a new one; nobody holds
      # this one's key, and it expires on its own.
      {:error, %Error{cause: :consistency_timeout}} ->
        {:error, Error.new(:gaia_session_not_ready, :gaia_login_session_late)}

      {:error, reason} ->
        {:error, Error.caught(:gaia_session_unavailable, :gaia_login_session_not_opened, reason)}
    end
  end

  @doc "Closes the session the raw id names, under the account's scope."
  def logout(raw) do
    now = Clock.now()

    case Scope.platform(fn -> Store.live_session(hash(raw), now) end) do
      nil ->
        {:error, Error.new(:gaia_not_a_principal, :gaia_logout_session_absent)}

      session ->
        command = %Commands.CloseSession{
          actor: Actor.new(:witness, session.account_id),
          at: now,
          id: session.account_id,
          session_hash: session.hash
        }

        with {:ok, _} <- Router.dispatch_sited(command), do: :ok
    end
  end

  def authenticate_session(raw) when is_binary(raw) do
    now = Clock.now()

    Scope.platform(fn ->
      with %{account_id: account_id} <- Store.live_session(hash(raw), now),
           %{email: email} <- Store.account(account_id) do
        {:ok, %Principal{account_id: account_id, email: email, via: :session}}
      else
        _ -> :error
      end
    end)
  end

  def authenticate_session(_raw), do: :error

  def authenticate_token(raw) when is_binary(raw) do
    Scope.platform(fn ->
      with %{account_id: account_id} = token <- Store.live_token(hash(raw)),
           %{email: email} <- Store.account(account_id) do
        {:ok, %Principal{account_id: account_id, email: email, via: :token, scope: token.scope}}
      else
        _ -> :error
      end
    end)
  end

  def authenticate_token(_raw), do: :error

  def enroll_second_factor(account_id, %Actor{} = actor) do
    secret = NimbleTOTP.secret()
    ciphertext = secret |> Vault.encrypt() |> Base.encode64()

    command = %Commands.EnrollSecondFactor{
      actor: actor,
      at: Clock.now(),
      id: account_id,
      secret_ciphertext: ciphertext
    }

    with {:ok, ready} <- shown_once(Router.dispatch_sited(command)) do
      email = Scope.account(account_id, fn -> Store.account(account_id).email end)
      issuer = Config.fetch!(:gaia, :totp_issuer)

      {:ok,
       ready(
         %{
           secret: Base.encode32(secret, padding: false),
           uri: NimbleTOTP.otpauth_uri("#{issuer}:#{email}", secret, issuer: issuer)
         },
         ready
       )}
    end
  end

  # A secret shown once (conventions §8): recorded with the read copy late
  # counts as recorded, and the caller hands over the secret it holds,
  # since it can never be read again; it works once the copy catches up.
  defp shown_once({:ok, _events}), do: {:ok, true}
  defp shown_once({:error, %Error{cause: :consistency_timeout}}), do: {:ok, false}
  defp shown_once({:error, _} = failed), do: failed

  defp ready(shown, true), do: shown
  defp ready(shown, false), do: Map.put(shown, :note, @not_ready_yet)

  @doc """
  Stores the witness's OpenRouter key, encrypted under the vault, on the
  account (spec §6.11). Storing over a stored key is the rotation.
  """
  def store_key(account_id, raw_key, %Actor{} = actor) do
    raw_key = Secret.reveal(raw_key)
    key = if is_binary(raw_key), do: String.trim(raw_key), else: ""

    if key == "" do
      {:error, Error.new(:gaia_key_required, :gaia_store_key_blank)}
    else
      ciphertext = key |> Vault.encrypt() |> Base.encode64()

      command = %Commands.StoreKey{
        actor: actor,
        at: Clock.now(),
        id: account_id,
        key_ciphertext: ciphertext
      }

      with {:ok, _} <- Router.dispatch_sited(command), do: :ok
    end
  end

  def revoke_key(account_id, %Actor{} = actor) do
    command = %Commands.RevokeKey{actor: actor, at: Clock.now(), id: account_id}

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc """
  The witness's key, wrapped, for the provider port and nothing else: the
  wrapper's `unwrap/1` at the one call site is the word a reviewer sees.
  """
  def key_for(account_id) do
    Scope.account(account_id, fn ->
      with %{key_ciphertext: ciphertext} when is_binary(ciphertext) <- Store.account(account_id),
           {:ok, key} <- Vault.decrypt(ciphertext) do
        {:ok, Secret.wrap(key)}
      else
        _ -> {:error, Error.new(:gaia_no_key, :gaia_key_for_absent)}
      end
    end)
  end

  @doc "Stores the witness's GitHub read token (gaia#24), encrypted; storing again rotates it."
  def store_github_token(account_id, raw, %Actor{} = actor) do
    raw = Secret.reveal(raw)
    token = if is_binary(raw), do: String.trim(raw), else: ""

    if token == "" do
      {:error, Error.new(:gaia_github_token_required, :gaia_store_github_token_blank)}
    else
      command = %Commands.StoreGithubToken{
        actor: actor,
        at: Clock.now(),
        id: account_id,
        token_ciphertext: token |> Vault.encrypt() |> Base.encode64()
      }

      with {:ok, _} <- Router.dispatch_sited(command), do: :ok
    end
  end

  @doc "A witness has read `key` of `subject` up to `seen_at` (gaia#58); an older mark is nothing."
  def mark_seen(account_id, subject, key, %DateTime{} = seen_at, %Actor{} = actor) do
    command = %Commands.MarkSeen{
      actor: actor,
      at: Clock.now(),
      id: account_id,
      subject: subject,
      key: key,
      seen_at: seen_at
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "A witness's marks for one subject: `%{key => seen_at}`."
  def seen(account_id, subject),
    do: Scope.account(account_id, fn -> Store.seen(account_id, subject) end)

  @doc "`seen/2` for several subjects at once: `%{subject => %{key => seen_at}}`."
  def seen_of(account_id, subjects),
    do: Scope.account(account_id, fn -> Store.seen_of(account_id, subjects) end)

  @doc """
  Names the witness (gaia#45): one line, 1 to 60 characters, with a
  letter or digit in it. The household calls the witness by it, and
  the witness's documents go in a folder named for it.
  """
  def name_witness(account_id, raw, %Actor{} = actor) do
    name = if is_binary(raw), do: raw |> String.split() |> Enum.join(" "), else: ""

    if String.length(name) in 1..60 and folder_of(name) != nil do
      command = %Commands.NameWitness{actor: actor, at: Clock.now(), id: account_id, name: name}
      with {:ok, _} <- Router.dispatch_sited(command), do: :ok
    else
      {:error, Error.new(:gaia_witness_name_invalid, :gaia_name_witness_shape)}
    end
  end

  @doc "The witness's name, or nil before one is given."
  def witness_name(account_id) do
    Scope.account(account_id, fn ->
      case Store.account(account_id) do
        %{name: name} -> name
        _none -> nil
      end
    end)
  end

  @doc "The witness's name-folder segment: the name lowered, its runs of anything else one hyphen."
  def witness_folder(account_id), do: account_id |> witness_name() |> folder_of()

  @doc false
  def folder_of(nil), do: nil

  def folder_of(name) do
    case name
         |> String.downcase()
         |> String.replace(~r/[^\p{L}\p{N}]+/u, "-")
         |> String.trim("-") do
      "" ->
        nil

      folder ->
        folder |> String.normalize(:nfd) |> String.replace(~r/[^a-z0-9-]/u, "") |> nonblank()
    end
  end

  defp nonblank(""), do: nil
  defp nonblank(s), do: s

  def revoke_github_token(account_id, %Actor{} = actor) do
    command = %Commands.RevokeGithubToken{actor: actor, at: Clock.now(), id: account_id}
    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "The witness's GitHub read token, wrapped, for the pull requests port alone; nil when none is stored."
  def github_token_for(account_id) do
    Scope.account(account_id, fn ->
      with %{github_token_ciphertext: ciphertext} when is_binary(ciphertext) <-
             Store.account(account_id),
           {:ok, token} <- Vault.decrypt(ciphertext) do
        Secret.wrap(token)
      else
        _ -> nil
      end
    end)
  end

  @doc "Whether a GitHub read token is stored, and since when."
  def github_token_status(account_id) do
    Scope.account(account_id, fn ->
      case Store.account(account_id) do
        %{github_token_ciphertext: c, github_token_stored_at: at} when is_binary(c) ->
          %{present: true, stored_at: at}

        _ ->
          %{present: false, stored_at: nil}
      end
    end)
  end

  @doc "Whether a key is stored, and since when; the status the ledger screen shows."
  def key_status(account_id) do
    Scope.account(account_id, fn ->
      case Store.account(account_id) do
        %{key_ciphertext: c, key_stored_at: at} when is_binary(c) ->
          %{present: true, stored_at: at}

        _ ->
          %{present: false, stored_at: nil}
      end
    end)
  end

  def issue_token(account_id, label, %Actor{} = actor, opts \\ []) do
    raw = random()
    scope = Keyword.get(opts, :scope)

    command = %Commands.IssueToken{
      actor: actor,
      at: Clock.now(),
      id: account_id,
      token_hash: hash(raw),
      label: label,
      scope: scope
    }

    # An ops token reads the platform's ops routes (apsu#30): a super
    # admin's to mint, as the routes are a super admin's to read.
    if scope == "ops" and not Door.operator?(account_id) do
      {:error, Error.new(:gaia_token_scope_invalid, :gaia_accounts_ops_token_not_operator)}
    else
      case shown_once(Router.dispatch_sited(command)) do
        {:ok, true} -> {:ok, raw, hash(raw)}
        {:ok, false} -> {:ok, raw, hash(raw), :not_ready_yet}
        {:error, _} = failed -> failed
      end
    end
  end

  @doc "The account's tokens, newest first, without the tokens themselves (gaia#40)."
  def tokens(account_id),
    do: Scope.platform(fn -> Store.tokens(account_id) end)

  def revoke_token(account_id, token_hash, %Actor{} = actor) do
    command = %Commands.RevokeToken{
      actor: actor,
      at: Clock.now(),
      id: account_id,
      token_hash: token_hash
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  def witnessed_residents(account_id),
    do: Scope.account(account_id, fn -> Store.witnessed(account_id) end)

  @doc false
  # Each with when its witnessing began (`Store.witnessed_since/1`).
  def witnessed_since(account_id),
    do: Scope.account(account_id, fn -> Store.witnessed_since(account_id) end)

  @doc "The sha256 of a raw secret, hex; what the store holds."
  @spec hash(String.t()) :: String.t()
  def hash(raw), do: :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)

  defp random, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  defp verify_password(nil, _password) do
    Argon2.no_user_verify()
    :invalid
  end

  defp verify_password(account, password) do
    if Argon2.verify_pass(Secret.reveal(password), account.password_hash),
      do: {:ok, account},
      else: :invalid
  end

  defp verify_second_factor(%{second_factor: nil}, _code), do: :ok
  defp verify_second_factor(%{second_factor: _}, nil), do: :code_required

  defp verify_second_factor(%{second_factor: ciphertext}, code) do
    with {:ok, secret} <- Vault.decrypt(ciphertext),
         true <-
           NimbleTOTP.valid?(secret, Secret.reveal(code), time: DateTime.to_unix(Clock.now())) do
      :ok
    else
      _ -> :invalid
    end
  end

  defp slow(email) do
    delay = Throttle.failed(email, Config.fetch!(:gaia, :login_delay_ms))
    if delay > 0, do: Process.sleep(delay)
    :ok
  end

  @doc "The email of an account by id, platform scope by name."
  def email(account_id) when is_binary(account_id) do
    Scope.platform(fn ->
      case Store.account(account_id) do
        nil -> nil
        account -> account.email
      end
    end)
  end

  def email(_other), do: nil

  @doc "The id of the account with an email, platform scope by name."
  def id_for(email) when is_binary(email) do
    Scope.platform(fn ->
      case Store.account_by_email(email) do
        nil -> nil
        account -> account.id
      end
    end)
  end

  def id_for(_other), do: nil
end
