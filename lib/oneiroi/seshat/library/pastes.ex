defmodule Oneiroi.Seshat.Library.Pastes do
  @moduledoc "One message, recomputed against the revision it will replace (seshat/library#25 to #33)."

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.Leases
  alias Oneiroi.Seshat.Library.MessageRequest
  alias Oneiroi.Seshat.Library.MessageSections
  alias Oneiroi.SimaQian

  def paste(id, attrs, actor) do
    with {:ok, target, message} <- MessageRequest.check(id, attrs, actor) do
      witness = Gaia.witness_display_name(actor.id, %{})

      request = %{
        id: id,
        actor: actor,
        path: target.path,
        preamble: target.preamble,
        message: Map.put(message, :witness, witness)
      }

      attempt(request, 3)
    end
  end

  defp attempt(request, tries) do
    case read(request) do
      {:error, %{kind: :sima_qian_repos_conflict}} -> conflict(request, tries)
      result -> result
    end
  end

  defp conflict(%{preamble: nil} = request, tries) when tries > 1, do: attempt(request, tries - 1)

  defp conflict(%{preamble: nil}, _),
    do: {:error, Error.new(:seshat_paste_busy, :seshat_pastes_busy)}

  defp conflict(request, _) do
    # A concurrent first add may be this very submission. Only look
    # for its id here, never turn a failed create into an update.
    case SimaQian.repo_read({:resident, request.id}, request.path) do
      {:ok, content, sha} -> existing(request, content, sha)
      {:error, %{kind: :sima_qian_repos_absent}} -> taken(request.path)
      other -> other
    end
  end

  defp read(request) do
    case SimaQian.repo_read({:resident, request.id}, request.path) do
      {:ok, content, sha} ->
        if request.preamble || Documents.registered?(request.id, request.path),
          do: existing(request, content, sha),
          else: missing(request.path)

      {:error, %{kind: :sima_qian_repos_absent}} ->
        absent(request)

      other ->
        other
    end
  end

  defp absent(%{preamble: nil} = request), do: missing(request.path)

  defp absent(request) do
    if Documents.registered?(request.id, request.path),
      do: conflict(request, 0),
      else: write(request, request.preamble, MessageSections.parse(request.preamble), :absent)
  end

  defp existing(request, content, sha) do
    parsed = MessageSections.parse(content)

    case MessageSections.lookup(content, parsed, request.message) do
      {:replay, section, placement} ->
        message = Map.put(request.message, :added, section.added)
        bytes = MessageSections.build(message)

        with {:ok, indexed} <- Documents.finish_message(request, content, bytes, note(message)) do
          {:ok,
           %{
             path: request.path,
             kind: "human-correspondence",
             changed: false,
             created: false,
             replayed: true,
             indexed: indexed,
             section: section,
             placement: placement
           }}
        end

      {:used, section} ->
        {:error,
         Error.new(:seshat_paste_submission_used, :seshat_pastes_used,
           shown: %{path: request.path, section: section}
         )}

      :new ->
        extend(request, content, parsed, sha)
    end
  end

  defp extend(request, content, parsed, sha) do
    cond do
      request.preamble != nil ->
        taken(request.path)

      earlier = !request.message.confirm && MessageSections.duplicate(parsed, request.message) ->
        details = %{from: earlier.from, written: earlier.written, path: request.path}

        {:error,
         Error.new(:seshat_paste_duplicate, :seshat_pastes_duplicate, shown: %{earlier: details})}

      true ->
        write(request, content, parsed, {sha, content})
    end
  end

  defp write(request, content, parsed, revision) do
    added = Calendar.strftime(Clock.now(), "%Y-%m-%dT%H:%M:%S+00:00")
    message = Map.put(request.message, :added, added)
    {words, placement, offset, section} = MessageSections.insert(content, parsed, message)

    opts = [
      note: note(message),
      revision: revision,
      message_section: {offset, section},
      kept: [{offset, offset + byte_size(section)}]
    ]

    with {:ok, result} <- Leases.write(request.id, request.path, words, request.actor, opts) do
      answer = Map.take(result, [:path, :kind, :changed, :indexed])

      {:ok,
       Map.merge(answer, %{
         created: revision == :absent,
         placement: placement,
         section: Map.take(message, [:id, :from, :written, :added])
       })}
    end
  end

  defp note(message), do: "Added a message from #{message.from}"

  defp missing(path),
    do: {:error, Error.new(:seshat_no_such_document, :seshat_pastes_missing, path: path)}

  defp taken(path),
    do:
      {:error,
       Error.new(:seshat_paste_invalid, :seshat_pastes_taken, path: path, shown: %{path: path})}
end
