defmodule Oneiroi.Kumbukumbu.ConversationStore.ContextTexts do
  @moduledoc false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu.ConversationStore.ContextRecord
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextText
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

  @doc """
  A turn's retrieval run read back whole (kumbukumbu#250): a reference's
  body from the store, each paragraph's words beside its digest, in one
  read; a paragraph whose words are not stored reads `text: nil` with
  why. A run recorded inline before it reads as it was.
  """
  def retrieval_run(repo, resident_id, run) do
    case ContextRecord.run_digests(run) do
      [] ->
        run

      [digest | _] = digests ->
        texts = fetch(repo, resident_id, Enum.uniq(digests))

        body(verify(texts, digest), digest, texts)
    end
  end

  defp body({:stored, body}, _digest, texts) do
    body
    |> Jason.decode!()
    |> Map.update("paragraphs", [], fn paragraphs -> Enum.map(paragraphs, &words(&1, texts)) end)
  end

  defp body({reading, nil}, digest, _texts),
    do: %{"digest" => digest, "status" => Atom.to_string(reading)}

  defp words(%{"digest" => digest} = paragraph, texts) do
    case verify(texts, digest) do
      {:stored, words} ->
        Map.put(paragraph, "text", words)

      {reading, nil} ->
        Map.merge(paragraph, %{"text" => nil, "status" => Atom.to_string(reading)})
    end
  end

  defp words(paragraph, _texts), do: paragraph

  def verify(texts, digest) do
    case Map.fetch(texts, digest) do
      {:ok, words} ->
        if ContextRecord.hash(words) == digest, do: {:stored, words}, else: {:differs, nil}

      :error ->
        {:missing, nil}
    end
  end
end
