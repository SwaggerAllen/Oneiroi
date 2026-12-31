defmodule Oneiroi.AgathosDaimon.Residents do
  @moduledoc "The resident system's service functions: the command edge, where ids and instants are made."

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Router
  alias Oneiroi.AgathosDaimon.Store
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Scope

  @slug ~r/\A[a-z][a-z0-9-]{1,39}\z/

  def create(
        name,
        slug,
        witness_account_id,
        %Actor{} = actor,
        kind \\ "resident",
        forming \\ false
      ) do
    cond do
      not is_binary(name) or String.trim(name) == "" ->
        {:error, Error.new(:agathos_daimon_name_required, :agathos_daimon_residents_create_name)}

      not (is_binary(slug) and Regex.match?(@slug, slug)) ->
        {:error, Error.new(:agathos_daimon_slug_invalid, :agathos_daimon_residents_create_slug)}

      Scope.platform(fn -> Store.slug_taken?(slug) end) ->
        {:error,
         Error.new(:agathos_daimon_slug_taken, :agathos_daimon_residents_create_slug_taken)}

      true ->
        dispatch_create(name, slug, witness_account_id, actor, kind, forming)
    end
  end

  defp dispatch_create(name, slug, witness_account_id, actor, kind, forming) do
    id = Ecto.UUID.generate()

    command = %Commands.CreateResident{
      actor: actor,
      at: Clock.now(),
      id: id,
      name: String.trim(name),
      slug: slug,
      witness_account_id: witness_account_id,
      kind: kind,
      forming: forming
    }

    with {:ok, _events} <- Router.dispatch_sited(command), do: {:ok, id}
  end

  @doc "Wakes a forming resident (agathos-daimon#46)."
  def awaken(id, note, %Actor{} = actor) do
    command = %Commands.AwakenResident{actor: actor, at: Clock.now(), id: id, note: note}
    with {:ok, _events} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Deletes a resident who has had no first conversation (agathos-daimon#49)."
  def discard(id, note, %Actor{} = actor) do
    command = %Commands.DiscardResident{actor: actor, at: Clock.now(), id: id, note: note}
    with {:ok, _events} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Returns a resident who has lived nothing yet to forming (agathos-daimon#47)."
  def return_to_formation(id, note, %Actor{} = actor) do
    command = %Commands.ReturnToFormation{actor: actor, at: Clock.now(), id: id, note: note}
    with {:ok, _events} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Who may reach a resident (agathos-daimon#46); `:open` for one not found, which nothing reaches anyway."
  def admission(id) do
    case fetch(id) do
      {:ok, %{admission: "forming"}} -> :forming
      {:ok, %{admission: "witness_only"}} -> :witness_only
      _open -> :open
    end
  end

  # A succession's fork copy is the platform's, never a resident the
  # witness keeps (agathos-daimon#63).
  def for_witness(account_id),
    do: Scope.account(account_id, fn -> Enum.reject(Store.all(), &(&1.state == "fork")) end)

  def fetch(id) do
    case Scope.resident(id, fn -> Store.get(id) end) do
      nil -> :error
      row -> {:ok, row}
    end
  end

  @doc "Residents' names by id, those that exist: a house roster's (gaia#77), under the platform scope by name."
  def names([]), do: %{}

  def names(ids) when is_list(ids), do: Scope.platform(fn -> Store.names(ids) end)

  @doc "Residents' slugs by id, those that exist: a house's mention handles (gaia#89), under the platform scope by name."
  def slugs([]), do: %{}

  def slugs(ids) when is_list(ids), do: Scope.platform(fn -> Store.slugs(ids) end)

  @doc "The resident a slug names, or nil: slugs are platform-wide, so read under the platform scope by name."
  def id_by_slug(slug) when is_binary(slug), do: Scope.platform(fn -> Store.id_by_slug(slug) end)

  @doc "Marks the resident lapsed (spec §6.2); idempotent on one already lapsed."
  def lapse(id, reason, %Actor{} = actor) do
    command = %Commands.LapseResident{actor: actor, at: Clock.now(), id: id, reason: reason}

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Resumes a lapsed resident; idempotent on one already active."
  def resume(id, reason, %Actor{} = actor) do
    command = %Commands.ResumeResident{actor: actor, at: Clock.now(), id: id, reason: reason}

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Transfers custody with a note: a decision (spec §6.2)."
  def transfer_custody(id, to, note, %Actor{} = actor) do
    command = %Commands.TransferCustody{actor: actor, at: Clock.now(), note: note, id: id, to: to}
    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Every resident, under the platform scope by name."
  def all, do: Scope.platform(fn -> Store.all() end)

  @doc "Every active resident, under the platform scope by name: the roster a nightly job walks."
  def active, do: Scope.platform(fn -> Enum.filter(Store.all(), &(&1.state == "active")) end)

  def mint_id(id, kind, %Actor{} = actor) when is_binary(kind) do
    command = %Commands.MintId{actor: actor, at: Clock.now(), id: id, kind: kind}

    with {:ok, [%{number: number}]} <- Router.dispatch_sited(command), do: {:ok, number}
  end

  @doc "Pins the chat model (spec §6.4): `reason` is `run` for a regression favourite, `witness` otherwise."
  def pin_model(id, model, reason, %Actor{} = actor) do
    command = %Commands.PinModel{
      actor: actor,
      at: Clock.now(),
      id: id,
      model: model,
      reason: reason
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Records on her own stream that a succession rolled forward (janus#26)."
  def record_succession(id, episode, model, note, %Actor{} = actor) do
    command = %Commands.RecordSuccession{
      actor: actor,
      at: Clock.now(),
      id: id,
      episode: episode,
      model: model,
      note: note
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  # ---- the state store (agathos-daimon#32) ----

  @doc "The resident writes, or verifies, a line of her present."
  def set_state_line(id, key, text, %Actor{} = actor) do
    command = %Commands.SetStateLine{actor: actor, at: Clock.now(), id: id, key: key, text: text}
    with {:ok, _events} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "The resident clears a line she no longer keeps."
  def clear_state_line(id, key, %Actor{} = actor) do
    command = %Commands.ClearStateLine{actor: actor, at: Clock.now(), id: id, key: key}
    with {:ok, _events} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "The lines of her present, by key."
  def state_lines(id), do: Scope.resident(id, fn -> Store.state_lines() end)

  # ---- the self-conversation (spec §12, P41) ----

  @doc "The resident writes a letter to its next self; returns its number."
  def write_self_letter(id, text, %Actor{} = actor, provenance \\ nil) do
    command = %Commands.WriteSelfLetter{
      actor: actor,
      at: Clock.now(),
      id: id,
      text: text,
      session_key: provenance[:session_key],
      turn_ref: provenance[:turn_ref],
      # Nothing writes unclassified (kumbukumbu#134): with no turn's
      # labels given, the common room, hers to classify after.
      labels: provenance[:labels] || [%{"kind" => "common_room"}]
    }

    with {:ok, events} <- Router.dispatch_sited(command),
         do: {:ok, events |> Enum.find(&match?(%{number: _}, &1)) |> Map.fetch!(:number)}
  end

  @doc "The letters, by number, with their delivery: the resident's own read and the platform's, which leave no receipt."
  def self_letters(id), do: Scope.resident(id, fn -> Store.self_letters() end)

  @doc "The receipts, newest first: every read of the channel by someone other than the resident."
  def self_letter_receipts(id), do: Scope.resident(id, fn -> Store.self_letter_receipts() end)

  @doc """
  A read by someone other than the resident: the receipt is recorded
  first and the letters returned after, so no read happens without its
  receipt (spec §12, P41). `{:ok, %{letters, receipts}}`; the receipts
  include this one.
  """
  def read_self_letters(id, %Actor{} = actor) do
    letters = self_letters(id)
    numbers = Enum.map(letters, & &1.number)
    command = %Commands.ReadSelfLetters{actor: actor, at: Clock.now(), id: id, numbers: numbers}

    with {:ok, _} <- Router.dispatch_sited(command),
         do: {:ok, %{letters: letters, receipts: self_letter_receipts(id)}}
  end

  @doc """
  The export carried the letters written at or before `cutoff` (the
  export's watermark) into the repository: a receipt of the export's
  kind for the ones not carried before, or nothing when there are none.
  """
  def letters_exported(id, %DateTime{} = cutoff, %Actor{} = actor) do
    numbers =
      id
      |> self_letters()
      |> Enum.filter(&(is_nil(&1.exported_at) and DateTime.compare(&1.written_at, cutoff) != :gt))
      |> Enum.map(& &1.number)

    if numbers == [] do
      :ok
    else
      command = %Commands.MarkSelfLettersExported{
        actor: actor,
        at: Clock.now(),
        id: id,
        numbers: numbers
      }

      with {:ok, _} <- Router.dispatch_sited(command), do: :ok
    end
  end

  @doc "The incoming instance read the letters on its first turn under `model`: delivered once, the rest ignored."
  def deliver_self_letters(id, numbers, model, %Actor{} = actor) do
    command = %Commands.DeliverSelfLetters{
      actor: actor,
      at: Clock.now(),
      id: id,
      numbers: numbers,
      model: model
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Records that the resident was told of the model change; idempotent."
  def model_told(id, %Actor{} = actor) do
    command = %Commands.RecordModelTold{actor: actor, at: Clock.now(), id: id, model: nil}
    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Completes an import (spec §6.2): the seeded files, the adopted count and the not-transferred list, on the stream after `Imported`, and what was translated from the source platform's records when anything was (agathos-daimon#30)."
  # `left_behind` is names, or `{name, reason}` pairs (sima-qian#22).
  def complete_import(id, seeded, adopted, left_behind, translated, %Actor{} = actor)
      when is_list(seeded) and is_integer(adopted) and is_list(left_behind) do
    pairs =
      Enum.map(left_behind, fn
        {name, reason} -> {name, reason}
        name -> {name, nil}
      end)

    command = %Commands.CompleteImport{
      actor: actor,
      at: Clock.now(),
      id: id,
      seeded: seeded,
      adopted: adopted,
      not_transferred: Enum.map(pairs, &elem(&1, 0)),
      reasons: for({name, reason} <- pairs, is_binary(reason), into: %{}, do: {name, reason}),
      translated: translated
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Records a fixture's ask to continue (spec §12, P57); a resident who is not a fixture is refused."
  def record_continuation_ask(id, %{tier: tier} = ask, %Actor{} = actor) do
    command = %Commands.RecordContinuationAsk{
      actor: actor,
      at: Clock.now(),
      id: id,
      turn_ref: ask.turn_ref,
      tier: tier,
      words: ask.words,
      reason: ask.reason,
      judge_model: ask.judge_model
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Records that she was told the witness's proposals through `through` (brain#110); the mark only moves forward."
  def proposals_told(id, through, %Actor{} = actor) do
    command = %Commands.RecordProposalsTold{
      actor: actor,
      at: Clock.now(),
      id: id,
      through: through
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Records that the resident was told where it woke; idempotent."
  def import_told(id, %Actor{} = actor) do
    command = %Commands.RecordImportTold{actor: actor, at: Clock.now(), id: id}
    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Sets the resident's time zone (spec §6.7): an IANA name the database knows, checked by shifting a known instant into it."
  def set_timezone(id, zone, %Actor{} = actor) do
    with :ok <- zone_ok(zone) do
      command = %Commands.SetTimezone{actor: actor, at: Clock.now(), id: id, timezone: zone}
      with {:ok, _} <- Router.dispatch_sited(command), do: :ok
    end
  end

  @doc "Sets what her turns run on (brain#154); the brain checks the values and her model first."
  def set_runtime(id, %{runtime: runtime, backend: backend, offline: offline}, %Actor{} = actor) do
    command = %Commands.SetRuntime{
      actor: actor,
      at: Clock.now(),
      id: id,
      runtime: runtime,
      backend: backend,
      offline: offline
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  defp zone_ok(zone) when is_binary(zone) do
    case DateTime.shift_zone(~U[2026-01-01 00:00:00Z], zone) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        {:error,
         Error.caught(
           :agathos_daimon_timezone_invalid,
           :agathos_daimon_residents_zone_unknown,
           reason
         )}
    end
  end

  defp zone_ok(_zone),
    do:
      {:error,
       Error.new(:agathos_daimon_timezone_invalid, :agathos_daimon_residents_zone_not_text)}

  @doc "Registers an adapter with a role; returns the token, shown once. Registering again rotates it."
  def register_adapter(id, adapter, role, %Actor{} = actor) do
    raw = 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    command = %Commands.RegisterAdapter{
      actor: actor,
      at: Clock.now(),
      id: id,
      adapter: adapter,
      role: role,
      token_hash: hash(raw)
    }

    # A token shown once (conventions §8): recorded with the read copy late
    # counts as recorded, and the token is handed over, since it can never
    # be read again; it works once the copy catches up.
    case Router.dispatch_sited(command) do
      {:ok, _} -> {:ok, raw}
      {:error, %{cause: :consistency_timeout}} -> {:ok, raw, :not_ready_yet}
      {:error, _} = failed -> failed
    end
  end

  def revoke_adapter(id, adapter, %Actor{} = actor) do
    command = %Commands.RevokeAdapter{actor: actor, at: Clock.now(), id: id, adapter: adapter}

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "The adapter a bearer token names, or `:error`. A platform-scope read by name (gaia#8)."
  def authenticate_adapter(raw) when is_binary(raw) do
    Scope.platform(fn ->
      case Store.live_adapter(hash(raw)) do
        nil ->
          :error

        a ->
          {:ok, %AdapterPrincipal{resident_id: a.resident_id, adapter: a.adapter, role: a.role}}
      end
    end)
  end

  def authenticate_adapter(_raw), do: :error

  def adapters(id), do: Scope.resident(id, fn -> Store.adapters() end)

  defp hash(raw), do: :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
end
