defmodule OneiroiWeb.SessionChannel do
  @moduledoc """
  The conversation's live events (spec §5): `session:<resident_id>:<key>`.
  A witness joins a session of a resident they witness and may read (a
  private session of hers is refused, as its transcript is); `send` runs
  a turn on the brain's session process, and the turn says it started,
  its step (`status`), then `turn` with the captured messages, or
  `failed`. Her reply is not streamed (brain#111; the witness,
  2026-11-21): it lands whole.

  The read is checked at the join and again whenever the session is
  locked after its open (sunna/work#3, kumbukumbu#28): on the lock's
  notice the channel re-reads as the witness and, refused, says
  `locked` and closes, so nothing of the session is pushed after it.
  """
  use Phoenix.Channel

  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Gaia.Principal

  @impl Phoenix.Channel
  def join("session:" <> rest, _params, socket) do
    %Principal{account_id: account_id} = socket.assigns.principal

    # The lock's notice is heard from before the read is checked, so a
    # lock landing between the check and the subscription is not missed.
    :ok = PubSub.subscribe(:kumbukumbu, :session_locked)

    with [resident_id, key] <- String.split(rest, ":", parts: 2),
         true <- resident_id in Oneiroi.Gaia.witnessed_residents(account_id),
         true <- readable?(account_id, key) do
      :ok = PubSub.subscribe(:brain, :session)
      # What is generating now (brain#114), so a client joining mid-turn
      # shows it working and hears its end.
      {:ok, Oneiroi.Brain.working(resident_id, key),
       assign(socket, resident_id: resident_id, session_key: key)}
    else
      _ -> {:error, %{reason: "not witnessed"}}
    end
  end

  @impl Phoenix.Channel
  def handle_in("send", %{"text" => text} = params, socket) when is_binary(text) do
    %{resident_id: resident_id, session_key: key, principal: principal} = socket.assigns
    actor = Principal.actor(principal)
    # Taken by the session's queue (brain#45), which runs the turn off
    # this process; the outcome arrives on
    # the topic like every other event of the turn.
    ref = params["client_ref"] || Oneiroi.Kumbukumbu.turn_ref()

    kind = Oneiroi.Brain.interactive_surface(resident_id, key)

    # Her work session takes his message under the turn route's checks
    # (sunna/work#5): a closed task's reads and takes none.
    case Oneiroi.Sunna.work_session_writable(principal.account_id, resident_id, key) do
      {:error, %{kind: refused, meaning: meaning}} ->
        {:reply, {:error, %{reason: meaning, kind: Atom.to_string(refused)}}, socket}

      _ok_or_not_work ->
        submit(socket, resident_id, key, text, actor, ref, kind)
    end
  end

  def handle_in("send", _params, socket),
    do: {:reply, {:error, %{reason: "text is required"}}, socket}

  defp submit(socket, resident_id, key, text, actor, ref, kind) do
    case Oneiroi.Brain.submit(resident_id, key, text, actor, ref, surface_kind: kind) do
      {:ok, taken} ->
        {:reply, {:ok, taken}, socket}

      {:error, %{kind: :brain_resident_guarded, meaning: meaning}} ->
        {:reply, {:error, %{reason: meaning}}, socket}

      {:error, _e} ->
        {:reply, {:error, %{reason: "the session could not take it"}}, socket}
    end
  end

  @impl Phoenix.Channel
  def handle_info({:oneiroi, topic, _payload, _trace} = envelope, socket) do
    %{resident_id: resident_id, session_key: key} = socket.assigns
    locked = PubSub.topic(:kumbukumbu, :session_locked)

    case {topic, PubSub.receive(envelope)} do
      {^locked, {^resident_id, ^key}} ->
        recheck(socket)

      {^locked, _other_session} ->
        {:noreply, socket}

      {_session, {^resident_id, ^key, payload}} ->
        push_event(socket, payload)
        {:noreply, socket}

      _other_session ->
        {:noreply, socket}
    end
  end

  # Locked after the join (sunna/work#3): read again as the witness, and
  # once refused, said and closed; nothing more of it reaches the socket.
  defp recheck(socket) do
    if readable?(socket.assigns.principal.account_id, socket.assigns.session_key) do
      {:noreply, socket}
    else
      push(socket, "locked", %{reason: "private"})
      {:stop, :normal, socket}
    end
  end

  defp readable?(account_id, key),
    do:
      match?(
        {:ok, _session, _messages, _total},
        Oneiroi.Kumbukumbu.transcript_range({:account, account_id}, key, 0, 0)
      )

  defp push_event(socket, {:turn_started, turn_ref}),
    do: push(socket, "turn_started", %{turn_ref: turn_ref})

  defp push_event(socket, {:turn, turn_ref, turn}),
    do: push(socket, "turn", Map.put(turn, :turn_ref, turn_ref))

  defp push_event(socket, {:turn_settled, turn_ref}),
    do: push(socket, "turn_settled", %{turn_ref: turn_ref})

  defp push_event(socket, {:status, turn_ref, state, detail}),
    do: push(socket, "status", %{turn_ref: turn_ref, state: state, detail: detail})

  defp push_event(socket, {:failed, turn_ref, reason}),
    do: push(socket, "failed", %{turn_ref: turn_ref, reason: reason})

  defp push_event(_socket, _other), do: :ok
end
