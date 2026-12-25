defmodule Oneiroi.Brain.Library do
  @moduledoc """
  Her tools for the library, her documents, books, letters, the
  household's shelf and threads, the reacts and the platform's source
  (`systems/brain/library.md`). This module is the subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Toolkit,
      Oneiroi.Brain,
      Oneiroi.Brain.Bookmarks,
      Oneiroi.Brain.Queue,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna,
      Oneiroi.Xenia
    ],
    exports: [
      Introspection,
      Letters,
      Reactions
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :library

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:library_read_chars, "BRAIN_LIBRARY_READ_CHARS",
       cast: :integer,
       default: "12000",
       tag: :bound,
       usage:
         "how many characters of a document one library_read answers before it says where the next page starts (brain#43): about 3,000 tokens at four bytes a token, a guess at what one read may take of a turn's context, not measured"},
      {:source_dir, "BRAIN_SOURCE_DIR",
       default: ".",
       usage:
         "where the platform's own source is, for the resident to read the code running her (brain#46): the image copies it to /app/source and sets this; a checkout's root otherwise"}
    ]

  @doc false
  def errors,
    do: [
      {:brain_path_invalid,
       "a path in the source or the repository is relative and plain: no .., no absolute path, no .git or build output",
       remedy: "name the file from the root, as the listing shows it"},
      {:brain_path_absent, "nothing is at that path", remedy: "list the folder first"},
      {:brain_path_sealed,
       "the file is sealed: the judge's prompts are witness-only, by an explicit list (brain#46)",
       remedy: "ask the witness; the list itself is in the spec and open to argument"},
      {:brain_path_binary, "the file is not text", remedy: "read a text file"}
    ]

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Library.Reader, 17},
      {Oneiroi.Brain.Library.Letters, 18},
      {Oneiroi.Brain.Library.Correspondence, 19},
      {Oneiroi.Brain.Library.Library, 21},
      {Oneiroi.Brain.Library.Documents, 22},
      {Oneiroi.Brain.Library.Household, 23},
      {Oneiroi.Brain.Library.Source, 24}
    ]
end
