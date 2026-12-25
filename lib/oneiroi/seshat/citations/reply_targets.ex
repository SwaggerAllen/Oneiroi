defmodule Oneiroi.Seshat.Citations.ReplyTargets do
  @moduledoc """
  One reply of a thread as a target (seshat#171, apsu#71):
  `house/<name>:thread/<id>/<n>`, a house thread's reply, and
  `<slug>:thread/<id>/<n>`, a reply of her own thread (seshat#106). A
  succession workspace's reply has no form.

  - **Its identity** is the thread and the number the thread's read
    shows, counted from 1, the trunk being the thread itself.
  - **Its pin.** A house reply is stored pinned, a pinless one at the
    shelf's head (`opens.pin_at`); her own thread's reply is unpinned. A
    reply is written once, so a pin never chooses its words and nothing
    says changed since about it. A pin from before the reply was written
    is "no such reply" at that pin; a number past the thread's count is
    "no such reply".
  - **Followed**, it opens in its thread: the thread's title and kind,
    the trunk's first line, the reply whole (author, when, what it
    answers, its reacts as the thread renders them, its words), its
    place among the replies and how many came after, and the household
    read of the thread since it. Following never replies, reacts, votes
    or watches, and enters the follower's delivered coverage of that
    reply alone (seshat#155).
  - **Who may follow** is whoever may read its thread: the house's
    members and their coders; her own thread's, her and her witness.
  """

  alias Oneiroi.Seshat.Citations.Followed
  alias Oneiroi.Seshat.Citations.HouseholdPort

  defp household, do: HouseholdPort.impl()

  @doc "Whether a thread ref names one reply (`<id>/<n>`)."
  @spec reply?(String.t()) :: boolean()
  def reply?(ref), do: String.contains?(ref, "/")

  @doc "A house thread's reply, followed for a member."
  def house(reader, c, opts, house) do
    {id, n} = parts(c.ref)
    thread = "threads/" <> id
    pin = c[:pin]
    write? = Followed.write?(opts)
    cover = if write? or Keyword.get(opts, :access_check, false), do: false, else: {:reply, n}

    with :ok <- at_pin(reader, house, thread, pin, n),
         {:ok, now} <- read(reader, %{house: house, path: thread, at: nil}, cover: cover),
         {:ok, reply} <- reply(now.replies, n) do
      Followed.ok(
        "reply #{n} of #{now.title || thread} (house #{house}, #{now.thread_kind || "house"} thread)",
        Followed.opens(c.slug, "thread", thread,
          reply: n,
          commit: pin || now.commit,
          pin_at: if(is_nil(pin), do: now.commit)
        ),
        Followed.anchor_notices(c),
        render(now, reply, n, "house #{house}", id)
      )
    end
  end

  @doc "A reply of her own thread, followed for her or her witness (`how`)."
  def own(reader, r, c, _opts, _how) do
    {id, n} = parts(c.ref)

    case household().thread(reader.actor, r.id, id) do
      {:ok, t} ->
        replies = Enum.map(t.replies, &Map.put(&1, :by_kind, nil))

        with {:ok, reply} <- reply(replies, n) do
          now = %{title: t.title, thread_kind: nil, trunk: t.trunk, replies: replies, reacts: []}

          Followed.ok(
            "reply #{n} of #{t.title || t.path} (#{r.slug}'s own thread)",
            Followed.opens(c.slug, "thread", t.path, reply: n),
            Followed.anchor_notices(c),
            render(now, reply, n, "her own threads", id)
          )
        end

      {:error, %{kind: :seshat_household_no_such_thread}} ->
        Followed.reason(:no_such_document)

      _not_hers ->
        Followed.reason(:not_published)
    end
  end

  defp parts(ref) do
    [id, n] = String.split(ref, "/", parts: 2)
    {id, String.to_integer(n)}
  end

  # A pin from before the reply was written is "no such reply" at that
  # pin, never the thread whole (seshat#171).
  defp at_pin(_reader, _house, _thread, nil, _n), do: :ok

  defp at_pin(reader, house, thread, pin, n) do
    case read(reader, %{house: house, path: thread, at: pin}, cover: false) do
      {:ok, then} ->
        if Enum.any?(then.replies, &(number(&1) == n)),
          do: :ok,
          else: Followed.reason(:no_such_reply_at_pin, pin: pin)

      {:unresolved, %{reason: :no_such_document}} ->
        Followed.reason(:no_such_reply_at_pin, pin: pin)

      unresolved ->
        unresolved
    end
  end

  defp read(reader, cite, opts) do
    case household().read_cited(reader.actor, cite, opts) do
      {:ok, doc} -> {:ok, doc}
      {:error, e} -> refused(e)
    end
  end

  # The house's refusals in the closed list's words, as a whole thread's
  # (seshat#147, #152).
  defp refused(%{site: :seshat_household_cited_house_unknown}), do: Followed.reason(:no_house)

  defp refused(%{kind: :seshat_household_witness_reads_off}),
    do: Followed.reason(:witnesses_read_off)

  defp refused(%{kind: :seshat_household_not_member}), do: Followed.reason(:not_yours)
  defp refused(%{kind: :sima_qian_repos_absent}), do: Followed.reason(:no_such_commit)
  defp refused(_e), do: Followed.reason(:no_such_document)

  defp reply(replies, n) do
    case Enum.find(replies, &(number(&1) == n)) do
      nil -> Followed.reason(:no_such_reply)
      reply -> {:ok, reply}
    end
  end

  defp number(%{meta: meta}) do
    case Integer.parse(to_string(meta["reply"] || "")) do
      {n, ""} -> n
      _unnumbered -> 0
    end
  end

  defp render(now, reply, n, where, id) do
    meta = reply.meta
    total = length(now.replies)
    later = Enum.count(now.replies, &(number(&1) > n))
    answers = if meta["in_reply_to"], do: ", answering ##{meta["in_reply_to"]}", else: ""
    first = now.trunk.body |> String.trim() |> String.split("\n", parts: 2) |> hd()

    reacts =
      case Enum.filter(Map.get(now, :reacts) || [], &(&1.post == n)) do
        [] -> ""
        mine -> "\n(reacts: " <> Enum.map_join(mine, ", ", &"#{&1.glyph} by #{&1.by}") <> ")"
      end

    """
    # #{now.title}
    #{kind_line(now.thread_kind)}threads/#{id}, #{where}. Its trunk opens: #{first}

    --- Reply ##{n} by #{meta["by"]} at #{meta["at"]}#{answers}:
    #{String.trim(reply.body)}#{reacts}

    Reply #{n} of #{total}; #{later} since. household_read with thread #{id} and since #{n} reads the thread after it.
    """
    |> String.trim_trailing()
  end

  defp kind_line(nil), do: ""
  defp kind_line(kind), do: "A #{kind} thread: "
end
