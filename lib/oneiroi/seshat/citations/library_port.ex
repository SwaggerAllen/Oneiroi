defmodule Oneiroi.Seshat.Citations.LibraryPort do
  @moduledoc """
  What citations read of the library: her published documents, the noun book, the aggregate's state and the migration's one write. A port rather than a call:
  the library calls citations at its writes and reads, so a call back from
  citations would be the cycle Boundary and `mix xref graph --format
  cycles` reject (plan 3.7). The implementation is
  `Oneiroi.Seshat.Library.CitationPort`, which the Library facade declares in the
  system's `ports` registry (`Citations.Ports`, apsu#93).
  """

  alias Oneiroi.Seshat.Citations.Ports

  @doc "The last commit of her repository that changed this path."
  @callback last_changed(String.t(), String.t()) :: String.t() | nil

  @doc "Her published documents (`Library.Published.all/1`)."
  @callback published(resident_id :: String.t()) :: [map()]

  @doc "The noun book as a reader sees it (`Library.NounBook.read/3`)."
  @callback noun_book(resident_id :: String.t(), reader :: term(), room :: term()) ::
              {list(), term()}

  @doc "The noun book as a reader sees it, over the entries `names` name and what they depend on (`Library.NounBook.read_named/5`, seshat/library#2)."
  @callback noun_book_named(
              resident_id :: String.t(),
              reader :: term(),
              room :: term(),
              names :: [String.t()],
              backlinks :: boolean()
            ) :: {list(), term()}

  @doc "An occurrence of one of her events as the doc a reader reached gives it, read directly (`Library.EventRecall.occurrence/3`, kumbukumbu/memory#14), or nil where that reader does not reach it."
  @callback event_occurrence(resident_id :: String.t(), doc :: map(), occurrence :: String.t()) ::
              map() | nil

  @doc "The nouns whose entries cite any of `citations`, by what they cite (`Library.NounBook.citing/2`), or `:unfolded` before her rows keep it."
  @callback noun_book_citing(resident_id :: String.t(), citations :: [String.t()]) ::
              {:ok, [String.t()]} | :unfolded

  @doc "Her library aggregate's state, read from its stream."
  @callback state(resident_id :: String.t()) :: map()

  @doc "Parsed conversation sections and the first damaged marker (seshat/citations#25)."
  @callback message_sections(binary()) :: map()

  @doc "Writes many documents in one commit (`Library.Documents.write_all/4`)."
  @callback write_all(
              resident_id :: String.t(),
              entries :: [map()],
              actor :: Oneiroi.Actor.t(),
              message :: String.t()
            ) ::
              {:ok, term()} | {:error, term()}

  @doc "The library's implementation."
  @spec impl() :: module()
  def impl, do: Ports.impl(__MODULE__)
end
