defmodule Oneiroi.Kvasir.Emergency do
  @moduledoc """
  The emergency path (db-access-consent §8, kvasir#27): the one bypass,
  deliberate and visible. Its conditions:
  - **Off by default:** `KVASIR_EMERGENCY`.
  - **Separately credentialed:** an `emergency` credential, which opens
    nothing on the investigator path, and the reverse.
  - **Not routed through buffers.**

  Disclosure is write-ahead. For each affected resident the bypass's
  intent receipt and a disclosure letter are written before the window
  opens. If any of them cannot be written, the path does not open, and
  the receipts written for the rest close as failed (T-X1).

  A window is one incident's and time-boxed, at most an hour. Each read
  in it is a registered operation, run read-only as custody's are, and
  receipted. `close/1` is the containment record: the window ends and
  every resident's bypass closes as completed. Minimum rows, no retained
  copies and no reuse for another fault are the operator's terms; the
  receipts make them checkable.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Executor
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Letters
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Kvasir.Request
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  Opens a window: `%{"request" => %{"incident", "residents", "reason",
  "minutes"}, "credential", "signature"}`, the signature an emergency
  credential's over the request's canonical bytes.
  """
  @spec open(map(), keyword()) :: {:ok, String.t()} | {:error, Error.t()}
  def open(%{"request" => req, "credential" => cred, "signature" => sig}, opts \\ []) do
    letters = Keyword.get(opts, :letters, Letters)

    Independence.as(:emergency, fn ->
      with :ok <- on(),
           {:ok, bytes} <- canonical(req),
           {:ok, signature} <- decode(sig),
           :ok <- credential(cred, bytes, signature),
           {:ok, residents, minutes} <- terms(req) do
        id = Ecto.UUID.generate()

        opening = %{
          id: id,
          cred: cred,
          incident: req["incident"],
          residents: residents,
          minutes: minutes
        }

        disclose(id, residents, req, letters, opening)
      end
    end)
  end

  @doc "A read inside an open window: a registered operation's request, run read-only, receipted."
  @spec read(String.t(), map()) :: {:ok, [map()]} | {:error, Error.t()}
  def read(window_id, request) do
    Independence.as(:emergency, fn ->
      with {:ok, w} <- live(window_id),
           {:ok, typed} <- Request.validate(request),
           true <- typed.run.resident in w.residents || :outside do
        outcome = Executor.run(typed.op, typed.run)

        _ =
          Receipts.write(typed.run.resident, %{
            submission_id: window_id,
            kind: "emergency",
            phase: "outcome",
            outcome: read_outcome(outcome),
            actor: "custody"
          })

        read_result(outcome)
      else
        :outside -> {:error, Error.new(:kvasir_emergency_closed, :kvasir_emergency_outside)}
        {:error, _} = refused -> refused
      end
    end)
  end

  @doc "Closes a window: the containment record, each resident's bypass completed."
  @spec close(String.t()) :: :ok | {:error, Error.t()}
  def close(window_id), do: Independence.as(:emergency, fn -> do_close(window_id) end)

  defp do_close(window_id) do
    with {:ok, w} <- opened(window_id) do
      entry(window_id, w.credential_id, w.incident, w.residents, "closed", Clock.now())

      for r <- w.residents do
        Receipts.write(r, %{
          submission_id: window_id,
          kind: "emergency",
          phase: "outcome",
          outcome: "completed",
          actor: "custody"
        })
      end

      :ok
    end
  end

  # Every resident's bypass receipt and disclosure letter, before the
  # window: any that cannot be written and nothing opens.
  defp disclose(id, residents, req, letters, open) do
    written =
      Enum.reduce_while(residents, [], fn r, done ->
        with {:ok, _} <-
               Receipts.write(r, %{
                 submission_id: id,
                 kind: "emergency",
                 phase: "intent",
                 actor: "custody"
               }),
             :ok <- letters.deliver(r, letter(req)) do
          {:cont, [r | done]}
        else
          _ -> {:halt, {:failed, [r | done]}}
        end
      end)

    case written do
      {:failed, done} ->
        for r <- done do
          Receipts.write(r, %{
            submission_id: id,
            kind: "emergency",
            phase: "outcome",
            outcome: "failed",
            actor: "custody"
          })
        end

        {:error, Error.new(:kvasir_disclosure_unwritten, :kvasir_emergency_disclose)}

      _all ->
        window(open.id, open.cred, open.incident, open.residents, open.minutes)
        {:ok, id}
    end
  end

  defp read_outcome({:ok, _}), do: "completed"
  defp read_outcome(_failed), do: "failed"

  defp read_result({:ok, rows}), do: {:ok, rows}

  defp read_result({:failed, _}),
    do: {:error, Error.new(:kvasir_evaluation_failed, :kvasir_emergency_read)}

  defp letter(req),
    do:
      "Emergency access to your records is opening (incident #{req["incident"]}): #{req["reason"]} " <>
        "It is the platform's bypass, time-boxed to #{req["minutes"]} minutes, every read receipted, " <>
        "and its containment recorded when it closes. You are told before it begins."

  defp window(id, cred, incident, residents, minutes) do
    entry(id, cred, incident, residents, "opened", DateTime.add(Clock.now(), minutes * 60))
  end

  defp entry(id, cred, incident, residents, how, closes) do
    Scope.platform(fn ->
      Repo.insert_all("kvasir_emergency", [
        %{
          id: dump(Ecto.UUID.generate()),
          credential_id: cred,
          incident: incident,
          residents: Enum.map(residents, &dump/1),
          entry: how <> ":" <> id,
          closes_at: closes,
          at: Clock.now()
        }
      ])
    end)

    :ok
  end

  defp live(window_id) do
    with {:ok, w} <- opened(window_id) do
      if w.closed or DateTime.compare(w.closes_at, Clock.now()) != :gt,
        do: {:error, Error.new(:kvasir_emergency_closed, :kvasir_emergency_live)},
        else: {:ok, w}
    end
  end

  defp opened(window_id) do
    rows =
      Scope.platform(fn ->
        Repo.all(
          from(e in "kvasir_emergency",
            where: e.entry in ^["opened:" <> window_id, "closed:" <> window_id],
            select: %{
              entry: e.entry,
              credential_id: e.credential_id,
              incident: e.incident,
              residents: e.residents,
              closes_at: type(e.closes_at, :utc_datetime_usec)
            }
          )
        )
      end)

    case Enum.find(rows, &String.starts_with?(&1.entry, "opened:")) do
      nil ->
        {:error, Error.new(:kvasir_emergency_closed, :kvasir_emergency_unknown)}

      w ->
        {:ok,
         %{
           w
           | residents: Enum.map(w.residents, &(Ecto.UUID.load(&1) |> elem(1)))
         }
         |> Map.put(:closed, Enum.any?(rows, &String.starts_with?(&1.entry, "closed:")))}
    end
  end

  defp on do
    if Oneiroi.Config.fetch!(:kvasir, :emergency),
      do: :ok,
      else: {:error, Error.new(:kvasir_emergency_off, :kvasir_emergency_on)}
  end

  defp canonical(req) do
    case Canonical.encode(req) do
      {:ok, bytes} -> {:ok, bytes}
      :error -> {:error, Error.new(:kvasir_submission_malformed, :kvasir_emergency_canonical)}
    end
  end

  defp decode(sig) do
    case is_binary(sig) && Base.url_decode64(sig, padding: false) do
      {:ok, s} -> {:ok, s}
      _ -> {:error, Error.new(:kvasir_submission_malformed, :kvasir_emergency_signature)}
    end
  end

  defp credential(cred, bytes, sig) do
    case Credentials.verify(cred, bytes, sig, "emergency") do
      :ok ->
        :ok

      {:error, _} ->
        {:error, Error.new(:kvasir_emergency_credential, :kvasir_emergency_credential)}
    end
  end

  defp terms(%{"incident" => i, "residents" => rs, "reason" => why, "minutes" => m})
       when is_binary(i) and is_list(rs) and rs != [] and is_binary(why) and is_integer(m) and
              m in 1..60 do
    if Enum.all?(rs, &match?({:ok, _}, Ecto.UUID.cast(&1))),
      do: {:ok, rs, m},
      else: {:error, Error.new(:kvasir_value_invalid, :kvasir_emergency_residents)}
  end

  defp terms(_other), do: {:error, Error.new(:kvasir_value_invalid, :kvasir_emergency_terms)}

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end
