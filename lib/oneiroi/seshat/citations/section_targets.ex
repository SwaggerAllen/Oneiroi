defmodule Oneiroi.Seshat.Citations.SectionTargets do
  @moduledoc """
  A numbered section of a repository's Markdown document as a target of
  the code scope (seshat#171, apsu#71):
  `github/<owner>/<repo>:section/<document path without .md>/<number>`,
  or the spec's short form `spec §<n>`, an occurrence of the same target.

  - **Its identity** is the repository, the document and the number,
    never a heading: at a commit the number may be carried by no
    heading, by one or by several, as the one section reader
    (`Oneiroi.Apsu.Docs.Tree`) reads them.
  - **At write**, a canonical citation with no pin is pinned at the
    default branch's head (`opens.pin_at`); it resolves when its number
    is carried at its pin by one heading or several, with an ambiguity
    notice for several; a number no heading carries there is "no such
    section". The short form is never pinned and never refused.
  - **Followed**, it opens the section as it stands now on the default
    branch, heading and body; pinned, it says when the heading's words
    or the body changed since, and the explicit pinned read gives the
    section as it stood. Several headings at either end are shown whole,
    in document order, under one header, and nothing picks one.
  - **Who may follow** is the code scope's rule (seshat#147).
  """

  alias Oneiroi.Apsu.Docs.Tree
  alias Oneiroi.Config
  alias Oneiroi.Seshat.Citations.Followed

  @doc "Follows a section citation for a reader (`account` the reader's, for the port)."
  def follow(c, account, opts) do
    port = Config.fetch!(:seshat, :code)

    with "github/" <> repo <- c.slug || :unreachable,
         true <- port.code_repo?(repo) || :unreachable,
         {:ok, doc, number} <- parts(c.ref) do
      path = doc <> ".md"
      t = %{port: port, account: account, repo: repo, path: path, number: number, c: c}

      if Followed.write?(opts), do: at_write(t), else: followed(t, opts)
    else
      _unreachable -> Followed.reason(:unreachable_repository)
    end
  end

  defp parts(ref) do
    case Regex.run(~r{\A(.+)/([0-9]+(?:\.[0-9]+)*)\z}, ref) do
      [_all, doc, number] -> {:ok, doc, number}
      nil -> :unreachable
    end
  end

  # ---- at write (seshat#148, #171) ----

  # The short form and a pinned citation are read at what they name; a
  # canonical one with no pin at the default branch's head, the pin the
  # write stores.
  defp at_write(%{c: %{spelling: :short_section}} = t), do: unpinned(t, [])

  defp at_write(%{c: c} = t) do
    with {:ok, pin} <- write_pin(t),
         {:ok, text} <- read(t, pin) do
      case Tree.section_at(text, t.number) do
        :none ->
          Followed.reason(:no_such_section, number: t.number, pin: short(pin))

        found ->
          Followed.ok(
            label(t, found),
            opens(t, commit: pin, pin_at: if(is_nil(c[:pin]), do: pin)),
            ambiguity(t, found, pin)
          )
      end
    end
  end

  defp write_pin(%{c: %{pin: pin}}) when is_binary(pin), do: {:ok, pin}

  defp write_pin(t) do
    case t.port.code_head(t.account, t.repo) do
      {:ok, sha} -> {:ok, sha}
      _unreachable -> Followed.reason(:unreachable_repository)
    end
  end

  # ---- followed ----

  defp followed(%{c: c} = t, opts) do
    case c[:pin] do
      pin when is_binary(pin) -> pinned(t, pin, Keyword.get(opts, :pinned, false))
      _none -> unpinned(t, Followed.anchor_notices(c))
    end
  end

  # The section now: one, or several shown whole; none is no such section.
  defp unpinned(t, notices) do
    with {:ok, now} <- read(t, nil) do
      case Tree.section_at(now, t.number) do
        :none ->
          Followed.reason(:no_such_section, number: t.number)

        found ->
          Followed.ok(
            label(t, found),
            opens(t, []),
            notices ++ ambiguity(t, found, nil),
            render(now, found, t, nil)
          )
      end
    end
  end

  defp pinned(t, pin, read?) do
    with {:ok, now} <- read(t, nil),
         {:ok, then} <- read(t, pin) do
      at_pin = Tree.section_at(then, t.number)
      at_now = Tree.section_at(now, t.number)

      cond do
        at_pin == :none ->
          Followed.reason(:no_such_section, number: t.number, pin: short(pin))

        read? ->
          Followed.ok(
            label(t, at_pin),
            opens(t, commit: pin),
            Followed.anchor_notices(t.c) ++ ambiguity(t, at_pin, pin),
            render(then, at_pin, t, nil)
          )

        at_now == :none ->
          Followed.reason(:no_section_now,
            number: t.number,
            pin: short(pin),
            held: held(at_pin)
          )

        true ->
          Followed.ok(
            label(t, at_now),
            opens(t, commit: pin),
            Followed.anchor_notices(t.c) ++
              matrix(t, {then, at_pin}, {now, at_now}, short(pin)),
            render(now, at_now, t, cited_words(at_pin))
          )
      end
    end
  end

  # The pin's count and now's (seshat#171): one and one compares words
  # and body; any case with several says what each end held, and never
  # changed since.
  defp matrix(_t, {then, {:one, h0}}, {now, {:one, h1}}, pin) do
    cond do
      h0.words != h1.words ->
        [Followed.notice(:section_renamed, pin: pin, then: h0.words, now: h1.words)]

      body(then, h0) != body(now, h1) ->
        [Followed.notice(:changed_since, pin: pin, read: true)]

      true ->
        []
    end
  end

  defp matrix(t, {_then, {:one, h0}}, {_now, {:many, hs}}, pin),
    do: [
      Followed.notice(:section_ambiguous,
        number: t.number,
        at: "the default branch",
        headings: hs,
        held: "at #{pin} one heading carried it, “#{h0.words}” (line #{h0.line})"
      )
    ]

  defp matrix(t, {_then, {:many, hs}}, {_now, {:one, _h}}, pin),
    do: [
      Followed.notice(:section_was_ambiguous, number: t.number, pin: pin, headings: hs)
    ]

  defp matrix(t, {_then, {:many, h0}}, {_now, {:many, hs}}, pin),
    do: [
      Followed.notice(:section_ambiguous,
        number: t.number,
        at: "the default branch",
        headings: hs,
        held: "at #{pin} #{length(h0)} headings carried it"
      )
    ]

  defp ambiguity(t, {:many, hs}, pin),
    do: [
      Followed.notice(:section_ambiguous,
        number: t.number,
        at: if(pin, do: short(pin), else: "the default branch"),
        headings: hs
      )
    ]

  defp ambiguity(_t, _one, _pin), do: []

  defp cited_words({:one, h}), do: h.words
  defp cited_words(_many), do: nil

  defp held({:one, h}), do: "“#{h.words}” (line #{h.line})"

  defp held({:many, hs}),
    do: "#{length(hs)} headings, " <> Enum.map_join(hs, ", ", &"“#{&1.words}” (line #{&1.line})")

  # ---- reading ----

  defp read(t, at) do
    case t.port.code_file(t.account, t.repo, t.path, at) do
      {:ok, text} -> {:ok, text}
      :absent -> Followed.reason(:no_such_section, number: t.number, pin: at && short(at))
      :unreachable_commit -> Followed.reason(:unreachable_commit)
      _unreachable -> Followed.reason(:unreachable_repository)
    end
  end

  defp body(text, h), do: text |> Tree.section_text(h) |> String.split("\n", parts: 2) |> tl()

  # One section whole; several, each whole with its line, under one
  # header, a heading whose words are the cited ones marked and never
  # chosen.
  defp render(text, {:one, h}, _t, _cited), do: Tree.section_text(text, h)

  defp render(text, {:many, hs}, t, cited) do
    "§#{t.number} is ambiguous: #{length(hs)} headings carry it.\n\n" <>
      Enum.map_join(hs, "\n\n", fn h ->
        mark = if cited && h.words == cited, do: ", the words cited", else: ""
        "--- Line #{h.line}#{mark}:\n" <> Tree.section_text(text, h)
      end)
  end

  defp label(t, {:one, h}), do: "§#{t.number} #{h.words} (#{t.path}, #{t.repo})"

  defp label(t, {:many, hs}),
    do: "§#{t.number}, ambiguous: #{length(hs)} headings (#{t.path}, #{t.repo})"

  defp opens(t, more),
    do: Followed.opens(t.c.slug, "section", t.path, [section: t.number] ++ more)

  defp short(pin), do: String.slice(pin, 0, 12)
end
