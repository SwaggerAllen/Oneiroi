defmodule Oneiroi.Kumbukumbu.ContextTexts do
  @moduledoc false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu.ContextRecord
  alias Oneiroi.Kumbukumbu.Store.ContextText
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  # This connection belongs to EventStore. The role and resident scope
  # apply only to the insert. EventStore appends on the same transaction.
  def write_before_append(conn, resident_id, texts, at) do
    query = &Postgrex.query(conn, &1, &2)
    {digests, words} = texts |> Enum.sort() |> Enum.unzip()

    with {:ok, _} <- query.("SET LOCAL ROLE oneiroi_app", []),
         {:ok, _} <-
           query.(
             "SELECT set_config('oneiroi.scope', 'resident', true), " <>
               "set_config('oneiroi.resident_id', $1, true)",
             [resident_id]
           ),
         {:ok, _} <-
           query.(
             """
             INSERT INTO public.kumbukumbu_context_text (resident_id, digest, text, at)
             SELECT $1::text::uuid, digest, words, $4::timestamp
             FROM unnest($2::text[], $3::bytea[]) AS source(digest, words)
             ON CONFLICT (resident_id, digest) DO NOTHING
             """,
             [resident_id, digests, words, DateTime.to_naive(at)]
           ),
         {:ok, _} <- query.("RESET ROLE", []) do
      :ok
    end
  end

  def insert(repo, resident_id, texts, at) do
    rows =
      for {digest, text} <- Enum.sort(texts),
          do: %{resident_id: resident_id, digest: digest, text: text, at: at}

    repo.insert_all(ContextText, rows,
      on_conflict: :nothing,
      conflict_target: [:resident_id, :digest]
    )

    :ok
  end

  def fetch(repo, resident_id, digests) do
    repo.all(
      from(t in ContextText,
        where: t.resident_id == ^resident_id and t.digest in ^digests,
        select: {t.digest, t.text}
      )
    )
    |> Map.new()
  end

  @doc false
  def export(resident_id, digests),
    do: Scope.resident(resident_id, fn -> fetch(Repo, resident_id, digests) end)

  def verify(texts, digest) do
    case Map.fetch(texts, digest) do
      {:ok, words} ->
        if ContextRecord.hash(words) == digest, do: {:stored, words}, else: {:differs, nil}

      :error ->
        {:missing, nil}
    end
  end
end
