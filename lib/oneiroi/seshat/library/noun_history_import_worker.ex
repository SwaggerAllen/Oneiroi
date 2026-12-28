defmodule Oneiroi.Seshat.Library.NounHistoryImportWorker do
  @moduledoc """
  Her noun history recorded whole as rows (seshat/library#2), on the
  `seshat_nouns` queue: with `resident_id`, hers from her repository as
  it is now (`NounBook.import_history/2`), the one-time import of a book written
  before the rows were or the mend of rows a turn found were not her
  repository's; with none, the sweep, which queues one for every
  resident whose rows were never recorded.
  """
  use Oneiroi.Worker, queue: :seshat_nouns

  alias Oneiroi.Seshat.Library.NounBook

  def run(%{"resident_id" => id}) when is_binary(id), do: NounBook.import_history(id)

  def run(args) when map_size(args) == 0, do: NounBook.queue_unimported()
end
