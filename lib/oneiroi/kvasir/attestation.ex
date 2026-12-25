defmodule Oneiroi.Kvasir.Attestation do
  @moduledoc """
  The conversation machinery's consent events and their attestation
  chain (db-access-consent §4.2a, kvasir#20).

  When a party answers an ask, or revokes, in its authenticated session,
  the machinery writes the event, the structured decision of §3, into
  the resident's own repository as a file under `custody/`. It then
  attests what the hash alone cannot prove:
  - the repository is the resident's registered one;
  - the file sits at the commit it named, in that path's history on the
    branch the machinery writes;
  - the author is that party in that session;
  - the decision has the shape of the eight fields.

  Custody and the gate read the events and their attestations and write
  neither. `verify/2` names the first link that fails, each its own
  denial (T-R1):
  - `kvasir_attestation_repository`
  - `kvasir_attestation_member`
  - `kvasir_attestation_history`
  - `kvasir_attestation_decision`
  - `kvasir_attestation_unavailable`, when the repository cannot be read.

  kvasir#14 open (q5): the doc fixes these properties but neither the
  branch nor the attestation's form. Today:
  - the branch is the repository's `main`, the one the platform writes;
  - the attestation is the machinery's own append-only record
    (`kvasir_attestation`): repository, path, commit, content digest,
    party, session, decision kind.

  A machinery signature, or a branch of its own, would change this
  module alone.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  @fields ~w(buffer_id validation_digest return_rung investigator provider purpose disposition expiry)
  @kinds ~w(consent refusal revocation)

  @doc "The eight fields a decision is over (§3)."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc """
  Records one decision as the machinery: the event file in her
  repository, then its attestation. Returns the attestation's id.
  """
  @spec record(String.t(), map()) :: {:ok, String.t()} | {:error, Error.t()}
  def record(
        resident,
        %{buffer_id: buffer, kind: kind, party: party, session: session, decision: decision} = e
      )
      when kind in @kinds do
    Independence.as(:machinery, fn ->
      # The event's own record is the attestation (kvasir#30): its actor
      # and its turn, beside the decision, rendered as a `consents`
      # document.
      event = %{
        "buffer" => buffer,
        "decision" => kind,
        "fields" => decision,
        "party" => party,
        "actor" => party,
        "session" => session,
        "turn" => Map.get(e, :turn),
        "at" => DateTime.to_iso8601(Clock.now())
      }

      {:ok, json} = Canonical.encode(event)
      bytes = document(kind, buffer, json)
      path = "consents/#{buffer}/#{kind}-#{slug(party)}-#{System.unique_integer([:positive])}.md"

      case committed(resident, path, bytes, "Custody: #{kind} on buffer #{buffer}") do
        {:ok, sha} when is_binary(sha) ->
          attest(
            resident,
            %{buffer: buffer, kind: kind, party: party, session: session},
            path,
            sha,
            bytes
          )

        _failed ->
          {:error, Error.new(:kvasir_attestation_unavailable, :kvasir_attestation_record)}
      end
    end)
  end

  # Her repository, written as the application (kvasir#33).
  defp committed(resident, path, bytes, message),
    do:
      Independence.as(:app, fn ->
        SimaQian.repo_write(
          {:resident, resident},
          [{:put, path, bytes, :any}],
          message,
          SimaQian.repo_platform()
        )
      end)

  # The `consents` document (kvasir#30): frontmatter naming its kind,
  # then the event's canonical record, verbatim, in a fenced block.
  defp document(kind, buffer, json),
    do:
      "---\nkind: consents\ndecision: #{kind}\nbuffer: #{buffer}\n---\n\n" <>
        "Your #{kind} on custody buffer #{buffer}, as the machinery recorded it.\n\n" <>
        "```json\n" <> json <> "\n```\n"

  @doc "The event a `consents` document records: its fenced canonical JSON, decoded."
  @spec event(binary()) :: {:ok, map()} | :error
  def event(bytes) do
    with [_, json] <- Regex.run(~r/```json\n(.*)\n```/s, bytes),
         {:ok, %{} = event} <- Jason.decode(json) do
      {:ok, event}
    else
      _ -> :error
    end
  end

  defp attest(resident, e, path, sha, bytes) do
    id = Ecto.UUID.generate()

    Scope.resident(resident, fn ->
      Repo.insert_all("kvasir_attestation", [
        %{
          id: dump(id),
          resident_id: dump(resident),
          buffer_id: e.buffer,
          decision_kind: e.kind,
          party: e.party,
          session_key: e.session,
          repository: "resident:#{resident}",
          path: path,
          commit_sha: sha,
          content_digest: Canonical.digest(bytes),
          attested_at: Clock.now()
        }
      ])
    end)

    {:ok, id}
  end

  @doc """
  Verifies one attestation against her repository: `{:ok, event}`, the
  decoded event, or the named link that failed. `expect` holds the
  buffer, the decision kind and the party set it must belong to.
  """
  @spec verify(String.t(), String.t(), map()) :: {:ok, map()} | {:error, Error.t()}
  def verify(resident, id, expect),
    do: Independence.within(:custody, fn -> do_verify(resident, id, expect) end)

  defp do_verify(resident, id, expect) do
    case row(resident, id) do
      nil -> {:error, Error.new(:kvasir_attestation_unavailable, :kvasir_attestation_absent)}
      a -> chain(resident, a, expect)
    end
  end

  @doc "The attestations of one buffer, oldest first."
  @spec of(String.t(), String.t()) :: [map()]
  def of(resident, buffer), do: Independence.within(:custody, fn -> do_of(resident, buffer) end)

  defp do_of(resident, buffer) do
    Scope.resident(resident, fn ->
      Repo.all(
        from(a in "kvasir_attestation",
          where: ^tenant(),
          where: a.buffer_id == ^buffer,
          order_by: a.attested_at,
          select: %{
            id: type(a.id, :binary_id),
            kind: a.decision_kind,
            party: a.party,
            at: type(a.attested_at, :utc_datetime_usec)
          }
        )
      )
    end)
  end

  defp chain(resident, a, expect) do
    repo = {:resident, resident}

    cond do
      a.repository != "resident:#{resident}" ->
        {:error, Error.new(:kvasir_attestation_repository, :kvasir_attestation_repo)}

      a.party not in expect.parties or a.buffer_id != expect.buffer ->
        {:error, Error.new(:kvasir_attestation_member, :kvasir_attestation_party)}

      true ->
        with {:ok, bytes} <- file(repo, a),
             :ok <- in_history(repo, a),
             do: shape(bytes, a, expect)
    end
  end

  defp file(repo, a) do
    case Independence.as(:app, fn -> SimaQian.repo_read(repo, a.path) end) do
      {:ok, bytes, _blob} ->
        if Canonical.digest(bytes) == a.content_digest,
          do: {:ok, bytes},
          else: {:error, Error.new(:kvasir_attestation_history, :kvasir_attestation_content)}

      _unreadable ->
        {:error, Error.new(:kvasir_attestation_unavailable, :kvasir_attestation_read)}
    end
  rescue
    _down -> {:error, Error.new(:kvasir_attestation_unavailable, :kvasir_attestation_raised)}
  end

  defp in_history(repo, a) do
    case Independence.as(:app, fn -> SimaQian.repo_history(repo, a.path, 20) end) do
      {:ok, commits} ->
        if Enum.any?(commits, &sha_of?(&1, a.commit_sha)),
          do: :ok,
          else: {:error, Error.new(:kvasir_attestation_history, :kvasir_attestation_commit)}

      _unreadable ->
        {:error, Error.new(:kvasir_attestation_unavailable, :kvasir_attestation_history_read)}
    end
  end

  defp sha_of?(commit, sha) do
    c = Map.get(commit, :commit) || Map.get(commit, :sha) || ""
    c != "" and (String.starts_with?(sha, c) or String.starts_with?(c, sha))
  end

  defp shape(bytes, a, expect) do
    with {:ok, event} <- event(bytes),
         true <- event["decision"] == a.decision_kind and event["decision"] == expect.kind,
         true <- event["party"] == a.party and event["session"] == a.session_key,
         %{} = f <- event["fields"],
         true <- Enum.sort(Map.keys(f)) == Enum.sort(@fields),
         true <- f["buffer_id"] == expect.buffer do
      {:ok, event}
    else
      _ -> {:error, Error.new(:kvasir_attestation_decision, :kvasir_attestation_shape)}
    end
  end

  defp row(resident, id) do
    Scope.resident(resident, fn ->
      Repo.one(
        from(a in "kvasir_attestation",
          where: a.id == type(^id, :binary_id),
          select: %{
            buffer_id: a.buffer_id,
            decision_kind: a.decision_kind,
            party: a.party,
            session_key: a.session_key,
            repository: a.repository,
            path: a.path,
            commit_sha: a.commit_sha,
            content_digest: a.content_digest
          }
        )
      )
    end)
  end

  defp slug(party), do: String.replace(party, ~r/[^A-Za-z0-9_-]/, "_")

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end
