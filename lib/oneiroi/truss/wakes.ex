defmodule Oneiroi.Truss.Wakes do
  @moduledoc """
  The platform's side of the wake (truss#5): a letter held for a primary
  coder's conversation is carried to the daemon on that coder's machine
  as a `wake` only when the platform's record shows the conversation
  running, idle on the daemon's word, and with no open turn; the daemon
  then makes its own three checks and types the one fixed line. The
  nonce is Kumbukumbu's (`issue_wake/4`), so the turn it begins is
  recognised as the platform's by nonce alone (kumbukumbu#169).

  A conversation has at most one wake standing: the turn a wake begins
  reads every held letter, so the oldest is named and the rest ride with
  it. A wake answered busy or typing stands no longer and is sent again
  when the daemon next reports that conversation idle. Claude Code with
  its conversation running is never woken from here: its letter watch
  wakes it (kumbukumbu#48). A daemon offline holds the letter; the bell
  says so once per held letter, and the reconnect's hello sends again.

  The wake with no session key (truss#10, `consider_pending/2`): a step
  handed off while her primary has no conversation open is bound pending
  and its letter held with no key; one null-key wake, naming the oldest
  such letter, asks the daemon to start a conversation, whose opening
  settles every pending binding (sunna#221). It is considered only at the
  handoff that binds pending, at the daemon's hello and at the witness's
  Try again, never at an answer; at most one stands a resident; a
  `no_session` parks it, and while the latest is parked nothing is sent
  unless the hello or Try again lifts it for one consideration. A park
  is read, not stored: the latest null-key wake answered `no_session`
  while a pending binding older than it remains; the bindings settling,
  by any path, ends it.
  """

  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Truss.Store
  alias Oneiroi.Truss.Store.Coder
  alias Oneiroi.Truss.Store.Daemon
  alias Oneiroi.Truss.Store.Wake
  alias Oneiroi.TrussContract.Message

  # A null-key wake unanswered this long at a hello stands no longer: the
  # daemon waits 60 s at most for a start (truss#10), so twice that has
  # outlived any start the hello could still answer.
  @start_grace_seconds 120

  @doc """
  Sends a wake for `key`'s held letters when every platform-side check
  passes; answers what it did: `{:sent, wake_id}`, or the reason it did
  not (`:nothing_held`, `:standing`, `:not_idle`, `:offline`, …).
  """
  @spec consider(String.t(), String.t()) :: {:sent, String.t()} | atom()
  def consider(resident_id, key) when is_binary(resident_id) and is_binary(key) do
    with {:ok, resident} <- resident(resident_id),
         :ok <- addressable(resident_id, key),
         {:ok, conversation} <- idle_conversation(resident_id, key),
         [{letter, _} | _] = routes <- wake_routes(resident_id, key),
         attempts = route_attempts(routes),
         :ok <- keyed_available(resident, key, letter, attempts),
         {:ok, coder, daemon} <- coder(resident, conversation.runtime) do
      # Offline first: what the daemon last reported of the coder is
      # stale once it is gone, and the letter waits on the bell.
      cond do
        not daemon.online -> offline(resident, key)
        (refused = wakeable(coder, conversation.runtime, key)) != :ok -> elem(refused, 1)
        target_rejected?(resident, coder, key, attempts) -> :wrong_target
        true -> send_wake(resident, coder, key, letter, attempts, nil)
      end
    else
      [] -> :nothing_held
      reason when is_atom(reason) -> reason
      {:skip, reason} -> reason
    end
  end

  def consider(_resident_id, _key), do: :no_key

  @doc """
  Considers the wake with no session key for her pending bindings
  (truss#10): `{:sent, wake_id}`, or why not (`:nothing_pending`,
  `:standing`, `:parked`, `:no_daemon`, `:offline`, …). `lift: true`
  (the daemon's hello, the witness's Try again) considers once past a
  park; nothing else does.
  """
  @spec consider_pending(String.t(), keyword()) :: {:sent, String.t()} | atom()
  def consider_pending(resident_id, opts \\ []) when is_binary(resident_id) do
    lift = opts[:lift] == true

    with {:ok, resident} <- resident(resident_id),
         {:ok, runtime} <- primary(resident_id),
         [_ | _] = pending <- Sunna.coder_pending_bindings(resident_id),
         [letter | _] <- Kumbukumbu.pending_letters(resident_id, pending),
         sent_count <-
           scoped(resident.account_id, fn -> Store.pending_wake_count(resident_id, letter) end),
         :ok <- pending_available(resident, pending, lift),
         {:ok, coder, daemon} <- coder(resident, runtime) do
      if daemon.online,
        do: send_wake(resident, coder, nil, letter, [], {sent_count, lift}),
        else: offline(resident)
    else
      [] -> :nothing_pending
      reason when is_atom(reason) -> reason
      {:skip, reason} -> reason
    end
  end

  defp pending_available(resident, pending, lift) do
    with :ok <- not_standing(resident) do
      if lift or not parked?(resident, pending), do: :ok, else: :parked
    end
  end

  # One null-key wake stands a resident at a time: sent and unanswered.
  defp not_standing(resident) do
    case scoped(resident.account_id, fn -> Store.standing_null_wakes(resident.id) end) do
      [] -> :ok
      [_ | _] -> :standing
    end
  end

  # Parked: a null-key wake answered `no_session` holds while a step it
  # parked is still pending. Settling, by any path, ends it; a later
  # handoff joins the batch it holds.
  defp parked?(resident, pending), do: parked_wake(resident, pending) != nil

  defp parked_wake(resident, pending) do
    waiting = MapSet.new(pending, &pending_attempt/1)

    scoped(resident.account_id, fn -> Store.parked_null_wakes(resident.id) end)
    |> Enum.find(fn w -> Enum.any?(w.parked_steps, &MapSet.member?(waiting, &1)) end)
  end

  defp pending_attempt(%{attempt_id: id}) when is_binary(id), do: id

  defp pending_attempt(%{household_id: h, act: act, since: since}),
    do: Sunna.coder_attempt_id(h, act, since)

  defp pending_attempts(pending),
    do: pending |> Enum.map(&pending_attempt/1) |> Enum.reject(&is_nil/1)

  defp keyed_available(resident, key, letter, attempts) do
    scoped(resident.account_id, fn ->
      before = DateTime.add(Clock.now(), -@start_grace_seconds, :second)
      Store.expire_keyed_wakes(resident.id, key, before)
      if Store.keyed_standing?(resident.id, key, letter, attempts), do: :standing, else: :ok
    end)
  end

  defp target_rejected?(_resident, _coder, _key, []), do: false

  defp target_rejected?(resident, coder, key, attempts) do
    wakes = scoped(resident.account_id, fn -> Store.attempt_wakes(resident.id, attempts) end)

    Enum.all?(attempts, fn attempt ->
      latest = Enum.find(wakes, &(attempt in &1.attempts))

      match?(%Wake{outcome: "wrong_target"}, latest) and
        latest.token_hash == coder.token_hash and latest.session_key == key and
        latest.reported_key == coder.session_key and
        not superseded_wake?(latest)
    end)
  end

  @doc "A step's latest wake for its current attempt, without letter text."
  def delivery(resident_id, attempt, runtime) do
    case resident(resident_id) do
      {:ok, resident} -> delivery_for(resident, attempt, runtime)
      _ -> nil
    end
  end

  defp delivery_for(resident, attempt, runtime) do
    last =
      scoped(resident.account_id, fn -> Store.attempt_wakes(resident.id, [attempt]) end)
      |> List.first()

    case {last, coder(resident, runtime)} do
      {%Wake{outcome: outcome, acked: acked}, _} ->
        %{
          status: outcome || if(acked, do: "acknowledged", else: "sent"),
          at: last.answered_at || last.sent_at
        }

      {nil, {:ok, _, %{online: false}}} ->
        %{status: "offline", at: nil}

      _ ->
        nil
    end
  end

  @doc "Periodically reconsider work for daemons that last reported idle."
  def reconcile do
    for {account_id, coders} <-
          Scope.platform(&Store.online_idle_coders/0) |> Enum.group_by(& &1.account_id) do
      idle(account_id, coders)
      reconcile_pending(account_id, coders)
    end

    :ok
  end

  defp reconcile_pending(account_id, coders) do
    residents = AgathosDaimon.for_witness(account_id)
    before = DateTime.add(Clock.now(), -@start_grace_seconds, :second)

    for slug <- coders |> Enum.map(& &1.slug) |> Enum.uniq(),
        %{id: id} <- [Enum.find(residents, &(&1.slug == slug))] do
      scoped(account_id, fn -> Store.supersede_stale_null_wakes(id, before) end)
      consider_pending(id)
    end
  end

  defp primary(resident_id) do
    case AgathosDaimon.coders(resident_id).primary do
      runtime when is_binary(runtime) -> {:ok, runtime}
      _none -> {:skip, :no_primary}
    end
  end

  @doc """
  Her start-needed state for the bell (truss#10): `{reason, coder,
  daemon, held}` while a step waits pending and either her latest
  null-key wake is parked (`:parked`) or her primary has no daemon
  registered (`:no_daemon`); nil otherwise. Derived, never stored.
  """
  @spec start_needed(String.t()) :: map() | nil
  def start_needed(resident_id) do
    with {:ok, resident} <- resident(resident_id),
         {:ok, runtime} <- primary(resident_id),
         [_ | _] = pending <- Sunna.coder_pending_bindings(resident_id),
         [_ | _] = letters <- Kumbukumbu.pending_letters(resident_id, pending) do
      base = %{slug: resident.slug, runtime: runtime, held: length(letters)}

      case coder(resident, runtime) do
        {:skip, :no_daemon} ->
          Map.merge(base, %{reason: :no_daemon, daemon: nil, since: hd(pending).since})

        {:ok, _coder, daemon} ->
          parked(base, daemon, parked_wake(resident, pending))
      end
    else
      _none -> nil
    end
  end

  @doc """
  The witness's Try again (truss#10): one consideration past a park, for
  a resident he witnesses; answers what it did as a word.
  """
  @spec retry(String.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def retry(account_id, resident_id) do
    if resident_id in Gaia.witnessed_residents(account_id) do
      case consider_pending(resident_id, lift: true) do
        {:sent, _wake_id} -> {:ok, "sent"}
        reason -> {:ok, Atom.to_string(reason)}
      end
    else
      {:error,
       Oneiroi.Truss.Error.new(:truss_not_witnessed, :truss_wakes_retry_not_witnessed,
         refusal: "not_witnessed"
       )}
    end
  end

  @doc """
  At a daemon's hello, for each resident whose coder it lists: a null-key
  wake left unanswered past a start's time no longer stands (its run
  stopped with the daemon, or the reply was lost), and the wake with no
  session key is considered once, past any park (truss#10).
  """
  @spec hello(String.t(), [map()]) :: :ok
  def hello(account_id, coders) do
    residents = AgathosDaimon.for_witness(account_id)
    before = DateTime.add(Clock.now(), -@start_grace_seconds, :second)

    for slug <- coders |> Enum.map(& &1.slug) |> Enum.uniq(),
        %{id: id} <- [Enum.find(residents, &(&1.slug == slug))] do
      scoped(account_id, fn -> Store.supersede_stale_null_wakes(id, before) end)
      consider_pending(id, lift: true)
    end

    :ok
  end

  @doc """
  On a reconnect, the wakes the daemon never acknowledged stand no
  longer: the nonce is never stored, so each held letter is considered
  afresh once the hello is read, under a new wake.
  """
  @spec supersede_unacked(String.t(), String.t()) :: non_neg_integer()
  def supersede_unacked(account_id, token_hash) do
    scoped(account_id, fn ->
      token_hash
      |> Store.unacked_wakes()
      |> Enum.count(&(Store.update_wake(&1.wake_id, outcome: "superseded") == 1))
    end)
  end

  @doc "Retires standing daemon wakes at the key the coder slot superseded."
  def supersede_coder_wakes(resident_id, key) when is_binary(key) do
    case resident(resident_id) do
      {:ok, resident} ->
        scoped(resident.account_id, fn -> Store.supersede_keyed_wakes(resident_id, key) end)

      {:skip, :no_resident} ->
        :ok
    end
  end

  @doc "A daemon acknowledged a wake."
  def acked(account_id, token_hash, msg_id),
    do: scoped(account_id, fn -> Store.mark_wake_acked(token_hash, msg_id) end)

  @doc "What the daemon answered a wake; a wrong target rings the bell once."
  def answered(account_id, token_hash, %Message.WakeResult{wake_id: id, outcome: outcome}) do
    case scoped(account_id, fn -> Store.wake(id) end) do
      %Wake{token_hash: ^token_hash} = w ->
        at_addressable_key(w.resident_id, w.session_key, fn ->
          record_answer(account_id, w, outcome)
        end)

        :ok

      _other ->
        Logger.warning("truss: a wake_result named no wake of this daemon", component: "truss")
        :ok
    end
  end

  defp record_answer(account_id, w, outcome) do
    updated =
      scoped(account_id, fn ->
        if is_nil(w.session_key), do: Store.lock_pending_wakes(w.resident_id)

        Store.update_wake(w.wake_id,
          outcome: outcome,
          answered_at: Clock.now(),
          acked: true,
          parked_steps: parks(w, outcome)
        )
      end)

    if updated == 1 and outcome in ["wrong_target", "no_session"], do: ring(w.resident_id)
    if updated == 1, do: Gaia.notify(account_id)
  end

  # A null-key wake answered `no_session` parks on the steps pending now
  # (truss#10); any other answer parks nothing.
  defp parks(%Wake{session_key: nil, resident_id: id, attempts: attempts}, "no_session") do
    for step <- Sunna.coder_pending_bindings(id),
        pending_attempt(step) in attempts,
        do: pending_attempt(step)
  end

  defp parks(_wake, _outcome), do: []

  @doc "Each idle coder a daemon reports, considered for its held letters."
  def idle(account_id, coders) do
    residents = AgathosDaimon.for_witness(account_id)

    for %{idle: true, session_key: key, slug: slug} <- coders,
        is_binary(key),
        %{id: id} <- [Enum.find(residents, &(&1.slug == slug))] do
      consider(id, key)
    end
  end

  @doc """
  The resident's held letters waiting on an offline daemon, for the
  bell: those held for a coder's session key, and those held by her
  pending bindings on her primary's daemon (truss#10's nil-key source).
  """
  def offline_holds(resident_id) do
    case resident(resident_id) do
      {:ok, resident} ->
        keyed =
          resident
          |> offline_coders()
          |> Enum.filter(fn {_daemon, _coder, key} -> addressable(resident_id, key) == :ok end)
          |> Enum.flat_map(fn {d, c, key} ->
            letters = Kumbukumbu.held_letters(resident_id, key)
            Enum.map(letters, &%{daemon: d, coder: c, letter: &1, held: length(letters)})
          end)

        keyed ++ offline_pending(resident, keyed)

      _other ->
        []
    end
  end

  defp offline_pending(resident, keyed) do
    with {:ok, runtime} <- primary(resident.id),
         [_ | _] = pending <- Sunna.coder_pending_bindings(resident.id),
         [_ | _] = letters <- Kumbukumbu.pending_letters(resident.id, pending),
         {:ok, coder, %Daemon{online: false} = d} <- coder(resident, runtime) do
      seen = MapSet.new(keyed, & &1.letter)

      for letter <- letters,
          not MapSet.member?(seen, letter),
          do: %{daemon: d, coder: coder, letter: letter, held: length(letters)}
    else
      _none -> []
    end
  end

  defp offline_coders(resident) do
    scoped(resident.account_id, fn ->
      for %Coder{session_key: key} = c <- Store.coders_of_account(resident.account_id),
          c.slug == resident.slug,
          is_binary(key),
          %Daemon{online: false} = d <- [Store.daemon(c.token_hash)],
          do: {d, c, key}
    end)
  end

  @doc "The resident's conversations whose latest keyed wake found the wrong target, for the bell; a null-key wake is start-needed's (truss#10)."
  def wrong_targets(resident_id) do
    case resident(resident_id) do
      {:ok, resident} ->
        scoped(resident.account_id, fn -> wrong_targets_for(resident_id) end)

      _other ->
        []
    end
  end

  defp wrong_targets_for(resident_id) do
    wakes = Store.latest_wakes(resident_id)

    for %Wake{session_key: key} = wake <- Enum.uniq_by(wakes, & &1.session_key),
        is_binary(key),
        wake.outcome in ["wrong_target", "no_session"],
        addressable(resident_id, key) == :ok,
        not superseded_wake?(wake),
        current_attempt?(wake),
        do: {wake, Store.daemon(wake.token_hash)}
  end

  defp current_attempt?(%Wake{attempts: []}), do: true

  defp current_attempt?(%Wake{} = w) do
    w.resident_id
    |> wake_routes(w.session_key)
    |> route_attempts()
    |> Enum.any?(&(&1 in w.attempts))
  end

  defp wake_routes(resident_id, key) do
    for {letter, step} <- Kumbukumbu.held_coder_routes(resident_id, key),
        attempt = Sunna.coder_wake_attempt(resident_id, key, step),
        attempt != :waiting,
        do: {letter, attempt}
  end

  defp route_attempts(routes) do
    for {_, attempt} <- routes, is_binary(attempt), uniq: true, do: attempt
  end

  defp resident(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: account_id, slug: slug}} when is_binary(account_id) ->
        {:ok, %{id: resident_id, account_id: account_id, slug: slug}}

      _other ->
        {:skip, :no_resident}
    end
  end

  defp idle_conversation(resident_id, key) do
    case Kumbukumbu.conversation(resident_id, key) do
      nil -> {:skip, :no_conversation}
      %{ended: true} -> {:skip, :ended}
      %{open_turn: turn} when not is_nil(turn) -> {:skip, :turn_open}
      %{runtime: runtime} = c when is_binary(runtime) -> {:ok, c}
      _other -> {:skip, :no_runtime}
    end
  end

  defp coder(resident, runtime) do
    scoped(resident.account_id, fn ->
      Store.coders_of_account(resident.account_id)
      |> Enum.filter(&(&1.slug == resident.slug and &1.runtime == runtime))
      |> Enum.map(&{&1, Store.daemon(&1.token_hash)})
      |> Enum.find(fn {_c, d} -> match?(%Daemon{}, d) end)
    end)
    |> case do
      {coder, daemon} -> {:ok, coder, daemon}
      nil -> {:skip, :no_daemon}
    end
  end

  # Not errors: a wake not sent now, named for the log and the caller.
  # Claude Code running this conversation wakes itself (kumbukumbu#48);
  # a conversation the daemon reports running waits until it is idle.
  defp wakeable(%Coder{session_key: key}, "claude-code", key), do: {:skip, :wakes_itself}
  defp wakeable(%Coder{session_key: key, idle: false}, _runtime, key), do: {:skip, :not_idle}
  defp wakeable(%Coder{}, _runtime, _key), do: :ok

  defp parked(_base, _daemon, nil), do: nil

  defp parked(base, daemon, w),
    do: Map.merge(base, %{reason: :parked, daemon: daemon, since: w.answered_at || w.sent_at})

  defp send_wake(resident, coder, key, letter, attempts, pending_send) do
    case Kumbukumbu.issue_wake(resident.id, key, letter, :daemon) do
      {:ok, %{wake_id: wake_id, nonce: nonce}} ->
        wake = %Wake{
          wake_id: wake_id,
          account_id: resident.account_id,
          resident_id: resident.id,
          token_hash: coder.token_hash,
          slug: coder.slug,
          runtime: coder.runtime,
          session_key: key,
          attempts: attempts,
          reported_key: coder.session_key,
          letter: letter,
          msg_id: Ecto.UUID.generate(),
          sent_at: Clock.now()
        }

        at_addressable_key(resident.id, key, fn ->
          send_issued_wake(resident, wake, nonce, pending_send)
        end)

      {:error, e} ->
        Logger.warning("truss: a wake was not issued", Oneiroi.Error.metadata(e))
        :not_issued
    end
  end

  defp send_issued_wake(resident, %Wake{session_key: nil} = wake, nonce, pending_send) do
    scoped(resident.account_id, fn -> insert_pending_wake(resident, wake, pending_send) end)
    |> sent(resident, wake, nonce)
  end

  defp send_issued_wake(resident, wake, nonce, nil) do
    # A deliberate resume can make the key addressable again while a
    # send issued under the previous slot holder is still in flight.
    if superseded_wake?(wake) do
      :superseded
    else
      scoped(resident.account_id, fn -> Store.insert_wake(wake) end)
      |> sent(resident, wake, nonce)
    end
  end

  defp insert_pending_wake(resident, %Wake{letter: letter} = wake, {sent_count, lift}) do
    Store.lock_pending_wakes(resident.id)
    pending = Sunna.coder_pending_bindings(resident.id)

    # Another consideration may have sent and received an answer while
    # this one issued its nonce. Even a busy wake that left no park wins.
    with [^letter | _] <- Kumbukumbu.pending_letters(resident.id, pending),
         :ok <- pending_available(resident, pending, lift),
         ^sent_count <- Store.pending_wake_count(resident.id, letter),
         :ok <- Store.insert_wake(%{wake | attempts: pending_attempts(pending)}) do
      if lift, do: Store.unpark(resident.id)
      :ok
    else
      letters when is_list(letters) -> :nothing_pending
      count when is_integer(count) -> :standing
      reason when is_atom(reason) -> reason
    end
  end

  defp superseded_wake?(%Wake{session_key: nil}), do: false

  defp superseded_wake?(%Wake{resident_id: resident_id, wake_id: wake_id}),
    do: Kumbukumbu.superseded_coder_wake?(resident_id, wake_id)

  defp addressable(resident_id, key) do
    if Kumbukumbu.coder_supersession(resident_id, key), do: :superseded, else: :ok
  end

  defp at_addressable_key(_resident_id, nil, fun), do: fun.()

  defp at_addressable_key(resident_id, key, fun) do
    Kumbukumbu.with_coder_slot_lock(resident_id, fn ->
      with :ok <- addressable(resident_id, key), do: fun.()
    end)
  end

  defp sent(reason, _resident, _wake, _nonce)
       when reason in [:nothing_pending, :parked, :standing],
       do: reason

  defp sent(:ok, resident, %Wake{} = w, nonce) do
    message = %Message.Wake{
      msg_id: w.msg_id,
      wake_id: w.wake_id,
      coder: "coder:" <> resident.id,
      slug: w.slug,
      runtime: w.runtime,
      session_key: w.session_key,
      letter: w.letter,
      nonce: nonce
    }

    PubSub.broadcast(:truss, :daemons, {:send, w.token_hash, message})
    {:sent, w.wake_id}
  end

  defp offline(resident) do
    ring(resident.id)
    Gaia.notify(resident.account_id)
    :offline
  end

  defp offline(resident, key),
    do: at_addressable_key(resident.id, key, fn -> offline(resident) end)

  defp ring(resident_id) do
    PubSub.broadcast(
      :apsu,
      :notices,
      {resident_id, %{kind: "TrussWake", stream: "truss", ref: nil, position: Notices.head()}}
    )
  end

  defp scoped(account_id, fun), do: Scope.account(account_id, fun)
end
