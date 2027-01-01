defmodule Oneiroi.Brain.Queue.HouseCopy do
  @moduledoc """
  The one decision on a promote-to-house step whose document is a house
  copy (sunna#214): skip, refresh or block, each with its note. Both of
  the work line's doors ask it as the holder (`WorkLoop`'s mechanical
  step and her line's start of a card) and do what it answers; neither
  keeps a pass on the citation's prefix.

  - a house citation whose path is not under `shared/<slug>/` is a
    document that starts in the house: `{:house_document, note}`, the
    pass sunna#95 gives it, unchanged;
  - a citation that is no workspace's is her own: `:own`, promoted as
    today (sunna#104, #107, #130);
  - a copy: identity (a) to (e) proven first, failing closed; then the
    draft head, looked up exactly and resolved to one commit in her
    repository (sima-qian#89); then a skip only on a proven match, a
    refresh at that head otherwise, and a block for whatever cannot be
    proven. In a succession workspace's queue (seshat#117) a refresh
    happens only when her file's last commit is the draft head.

  The refresh itself, and its explicit completion, is
  `HouseQueue.refresh_copy/5`.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  @house_note "the document is already in the house; nothing to share"
  @floor 7

  @type decision ::
          :own
          | {:house_document, String.t()}
          | {:skip, String.t()}
          | {:refresh, map()}
          | {:block, String.t()}

  @doc "sunna#95's note for a document that starts in the house."
  def house_note, do: @house_note

  @doc """
  The decision for `act` of `task` in the queue keyed `key`, as the
  resident holding it. `opts` names the reads a test stands in for:
  `resolve` (her repository's resolution of a short sha, sima-qian#89)
  and `last_commit` (her repository's last commit to a path).
  """
  @spec decide(String.t(), String.t(), pos_integer(), String.t(), keyword()) :: decision()
  def decide(resident_id, key, task, act, opts \\ []) do
    with %{layers: layers, history: history} <- Sunna.queue_task(key, task),
         acts = List.flatten(layers),
         %{artifact: artifact} = a when is_binary(artifact) <-
           Enum.find(acts, &(&1.act_id == act)) do
      case copy_of(artifact) do
        :own -> :own
        :house_document -> {:house_document, @house_note}
        {:copy, cited} -> copy(resident_id, key, a, acts, history, cited, opts)
        {:unreadable, why} -> blocked(why)
      end
    else
      _none -> {:block, "the platform could not read #{act} of task ##{task}"}
    end
  end

  # ---- what the citation names ----

  defp copy_of("house/" <> _ = cite), do: workspace_copy(cite, Seshat.house_citation(cite))

  defp copy_of("succession/" <> _ = cite),
    do: workspace_copy(cite, Seshat.succession_citation(cite))

  defp copy_of(_own), do: :own

  # A path under `shared/<slug>/` is always decided here, so a broken
  # copy can never slip into the house document's pass.
  defp workspace_copy(cite, {:ok, %{kind: "doc", path: "shared/" <> _ = path} = parsed}),
    do: {:copy, Map.merge(parsed, %{citation: cite, path: md(path)})}

  defp workspace_copy(cite, :error) do
    if String.contains?(cite, ":doc/shared/"),
      do: {:unreadable, "(a) the citation #{cite} cannot be read as a workspace's"},
      else: :house_document
  end

  defp workspace_copy(_cite, {:ok, _house_document}), do: :house_document

  # ---- the copy ----

  defp copy(resident_id, key, a, acts, history, cited, opts) do
    with {:ok, id} <- identity(resident_id, key, cited),
         {:ok, head} <- draft_head(resident_id, a, acts, history, id, opts) do
      compare(resident_id, key, id, head, opts)
    end
  end

  # Identity first, failing closed (sunna#214 (a) to (e)): any check
  # that fails blocks, naming it; nothing else is promoted in its place.
  defp identity(resident_id, key, cited) do
    with :ok <- own_workspace(key, cited),
         {:ok, her_slug, copy_slug, her_path} <- holder(resident_id, cited.path),
         {:ok, meta} <- readable(resident_id, key, cited.path),
         {:ok, claimed} <- sourced(meta, copy_slug, her_path),
         :ok <- hers(resident_id, her_slug, her_path) do
      {:ok,
       %{
         citation: cited.citation,
         copy: cited.path,
         slug: her_slug,
         path: her_path,
         claimed: claimed,
         source: meta["source"]
       }}
    end
  end

  # (a) the citation's workspace is the queue's own.
  defp own_workspace(key, %{house: house}) do
    cond do
      Sunna.queue_workspace?(key) ->
        blocked("(a) the copy is cited in house #{house}, not in this succession's workspace")

      Gaia.household_slug(key) == house ->
        :ok

      true ->
        blocked("(a) the copy is cited in house #{house}, not in this queue's own house")
    end
  end

  defp own_workspace(key, %{succession: name, citation: cite}) do
    case Seshat.queue_workspace(key) do
      %{kind: :succession, cite_prefix: prefix} when is_binary(prefix) ->
        if String.starts_with?(cite, prefix),
          do: :ok,
          else: blocked("(a) the copy is cited in succession #{name}, not this queue's own")

      _house ->
        blocked("(a) the copy is cited in succession #{name}, not in this queue's own house")
    end
  end

  # (b) the slug in the copy's path is the holder's.
  defp holder(resident_id, "shared/" <> rest) do
    {copy_slug, her_path} =
      case String.split(rest, "/", parts: 2) do
        [slug, path] -> {slug, path}
        [slug] -> {slug, ""}
      end

    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: ^copy_slug}} ->
        {:ok, copy_slug, copy_slug, her_path}

      {:ok, %{slug: slug}} ->
        blocked("(b) the copy is #{copy_slug}'s and the holder is #{slug}")

      _unknown ->
        blocked("(b) the holder is no resident the platform can read")
    end
  end

  # (c) the copy can be read and is a current mirror copy.
  defp readable(resident_id, key, copy) do
    her = Actor.new(:resident, resident_id)

    case Seshat.household_read(her, copy, space_opts(key)) do
      {:ok, %{content: text}} when is_binary(text) ->
        meta = front(text)

        cond do
          present?(meta["unpromoted_at"]) ->
            blocked(
              "(c) the copy #{copy} was unpromoted; promoting it again is the holder's choice, and her own promote still does it"
            )

          meta["mode"] != "mirror" ->
            blocked("(c) the copy #{copy} is no mirror copy")

          true ->
            {:ok, meta}
        end

      _unreadable ->
        blocked("(c) the copy #{copy} cannot be read")
    end
  end

  # (d) its claimed source parses and names the copy's own path. The sha
  # after `@` is the claimed sha, whatever it holds: doubt about it is
  # the comparison's, not identity's.
  defp sourced(meta, copy_slug, her_path) do
    own = "#{copy_slug}:#{md(her_path)}"

    case meta["source"] do
      source when is_binary(source) and source != "" ->
        {cited, claimed} =
          case String.split(source, "@", parts: 2) do
            [cited, claimed] -> {String.trim(cited), claimed}
            [cited] -> {String.trim(cited), nil}
          end

        cond do
          not String.contains?(cited, ":") ->
            blocked("(d) the copy's source #{source} cannot be read as a citation")

          cited_md(cited) == own ->
            {:ok, claimed}

          true ->
            blocked("(d) the copy's source names #{cited}, another than its own path #{own}")
        end

      _none ->
        blocked("(d) the copy has no source line")
    end
  end

  # (e) her own file at that path exists in her repository.
  defp hers(resident_id, slug, her_path) do
    if her_path != "" and is_binary(SimaQian.repo_text({:resident, resident_id}, md(her_path))),
      do: :ok,
      else: blocked("(e) her file #{slug}:#{md(her_path)} is gone from her repository")
  end

  defp blocked(check),
    do:
      {:block,
       "identity check #{check}; nothing was promoted. A person fixes it and reopens the step"}

  # ---- the draft head ----

  @doc """
  The draft head (sunna#214, O3): the pin of the latest finish of a
  `draft` in an earlier layer on the same document (sunna#108's key),
  the latest layer's counting; else her repository's last commit to
  her file; else none. `{:ok, raw}` or `{:block, note}`.
  """
  @spec head_of(String.t() | nil, String.t() | nil, String.t()) ::
          {:ok, String.t()} | {:block, String.t()}
  def head_of(pin, _last, _file) when is_binary(pin) and pin != "", do: {:ok, pin}
  def head_of(_pin, last, _file) when is_binary(last) and last != "", do: {:ok, last}

  def head_of(_pin, _last, file),
    do:
      {:block,
       "no draft head: no draft finished with a pin and her file #{file} has no commit; nothing was promoted"}

  defp draft_head(resident_id, a, acts, history, id, opts) do
    file = "#{id.slug}:#{id.path}"
    last = last_commit(resident_id, id.path, opts)

    with {:ok, raw} <- head_of(finish_pin(a, acts, history), last, file),
         {:ok, full} <- resolved(resident_id, raw, opts) do
      {:ok, draft_of(resident_id, id.path, full, opts)}
    end
  end

  # The draft the head is (seshat/library#20): a commit that only wrote
  # the platform's front matter (a publication) is the draft before it,
  # so a publish's own commit never reads as a draft the copy lacks.
  defp draft_of(resident_id, path, sha, opts) do
    case Keyword.get(opts, :draft_of) do
      nil -> Seshat.published_draft_of(resident_id, path, sha) || sha
      fun -> fun.(sha)
    end
  end

  defp finish_pin(a, acts, history) do
    key = Sunna.queue_doc_key(a.artifact)

    finishes =
      for d <- acts,
          d.type == "draft",
          d.layer < a.layer,
          is_binary(d.artifact),
          not String.starts_with?(d.artifact, "slot:"),
          Sunna.queue_doc_key(d.artifact) == key,
          h <- history,
          h.act_id == d.act_id and h.what == "done",
          do: {d, h}

    case finishes do
      [] ->
        nil

      finishes ->
        {%{layer: layer}, _h} = Enum.max_by(finishes, fn {d, _h} -> d.layer end)

        finishes
        |> Enum.filter(fn {d, _h} -> d.layer == layer end)
        |> List.last()
        |> elem(1)
        |> Map.get(:pin)
    end
  end

  defp last_commit(resident_id, path, opts) do
    case Keyword.get(opts, :last_commit) do
      nil ->
        case SimaQian.repo_log({:resident, resident_id}, path, 1) do
          {:ok, [%{sha: sha} | _]} -> sha
          _none -> nil
        end

      fun ->
        fun.(path)
    end
  end

  # The head resolves to exactly one commit in her repository
  # (sima-qian#89), or the step blocks: nothing is promoted when the
  # platform cannot say which revision to publish.
  defp resolved(resident_id, raw, opts) do
    case normalized(raw) do
      sha when is_binary(sha) and byte_size(sha) >= @floor ->
        case resolve(resident_id, sha, opts) do
          {:ok, full} ->
            {:ok, full}

          {:error, %{kind: :sima_qian_repos_ambiguous}} ->
            {:block,
             "the draft head #{raw} is ambiguous: it names more than one commit in her repository; nothing was promoted"}

          {:error, %{kind: :sima_qian_repos_absent}} ->
            {:block,
             "the draft head #{raw} does not resolve in her repository; nothing was promoted"}

          {:error, e} ->
            {:block,
             "the draft head #{raw} could not be resolved in her repository (#{inspect(Map.get(e, :kind, e))}); nothing was promoted"}
        end

      _short_or_unparseable ->
        {:block,
         "the draft head #{raw} is ambiguous: it is no sha of at least #{@floor} hex characters; nothing was promoted"}
    end
  end

  defp resolve(resident_id, sha, opts) do
    case Keyword.get(opts, :resolve) do
      nil -> SimaQian.repo_resolve({:resident, resident_id}, sha)
      fun -> fun.(sha)
    end
  end

  # ---- the comparison ----

  defp compare(resident_id, key, id, head, opts) do
    claimed = normalized(id.claimed)

    cond do
      matches?(claimed, head) ->
        {:skip,
         "the copy's source #{id.slug}:#{id.path}@#{claimed} holds her draft head #{short(head)}; nothing new to share"}

      Sunna.queue_workspace?(key) ->
        succession_refresh(resident_id, id, head, opts)

      true ->
        {:refresh, refresh(id, head)}
    end
  end

  # A succession's copy is made at her repository's head and takes no
  # commit (seshat#117): it is refreshed only when her file's last
  # commit is the draft head, a commit of the platform's front matter
  # alone counting as the draft before it (seshat/library#20).
  defp succession_refresh(resident_id, id, head, opts) do
    last = last_commit(resident_id, id.path, opts)

    case last && resolve(resident_id, normalized(last) || "", opts) do
      {:ok, full} ->
        if draft_of(resident_id, id.path, full, opts) == head,
          do: {:refresh, refresh(id, head)},
          else: succession_blocked(id, head, last)

      _other ->
        succession_blocked(id, head, last)
    end
  end

  defp succession_blocked(id, head, last),
    do:
      {:block,
       "a succession copy cannot be made at her draft head #{short(head)}: her file #{id.slug}:#{id.path}'s last commit is #{last || "none"}; nothing was promoted"}

  defp refresh(id, head),
    do: %{
      path: id.path,
      copy: id.copy,
      head: head,
      slug: id.slug,
      claimed: id.claimed
    }

  @doc """
  Whether a claimed sha matches the head (sunna#214): both normalized,
  one a prefix of the other, the shorter at least 7 characters. A
  claimed sha that is missing, unparseable or shorter is not proven.
  """
  @spec matches?(String.t() | nil, String.t() | nil) :: boolean()
  def matches?(claimed, head) do
    with a when is_binary(a) <- normalized(claimed),
         b when is_binary(b) <- normalized(head) do
      min(byte_size(a), byte_size(b)) >= @floor and
        (String.starts_with?(a, b) or String.starts_with?(b, a))
    else
      _unproven -> false
    end
  end

  @doc "A sha trimmed and lower-cased, made only of `0-9a-f`; nil for anything else (unparseable)."
  @spec normalized(term()) :: String.t() | nil
  def normalized(sha) when is_binary(sha) do
    s = sha |> String.trim() |> String.downcase()
    if s != "" and Regex.match?(~r/\A[0-9a-f]+\z/, s), do: s
  end

  def normalized(_none), do: nil

  @doc "A copy's front matter as plain strings, quotes taken off."
  @spec front(String.t()) :: %{String.t() => String.t()}
  def front(text) do
    case Regex.run(~r/\A---\n(.*?)\n---/s, text) do
      [_all, meta] ->
        for line <- String.split(meta, "\n"),
            [_l, k, v] <- [Regex.run(~r/^([A-Za-z_][A-Za-z0-9_]*):(.*)$/, line)],
            into: %{},
            do: {k, unquote_value(String.trim(v))}

      nil ->
        %{}
    end
  end

  defp unquote_value("\"" <> rest) do
    if String.ends_with?(rest, "\""), do: String.slice(rest, 0..-2//1), else: "\"" <> rest
  end

  defp unquote_value(v), do: v

  defp present?(v), do: is_binary(v) and String.trim(v) != ""

  defp short(sha), do: String.slice(sha, 0, 12)

  defp md(path), do: if(Path.extname(path) == "", do: path <> ".md", else: path)

  # `<slug>:<path>`, its path resolved as a citation resolves.
  defp cited_md(cited) do
    [slug, path] = String.split(cited, ":", parts: 2)
    "#{slug}:#{md(String.trim(path))}"
  end

  defp space_opts(key) do
    if Sunna.queue_workspace?(key), do: [space: {:succession, key}], else: []
  end
end
