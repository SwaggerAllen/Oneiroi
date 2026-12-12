# The household's reacts ledger's rows (seshat#160, brain#189).

defmodule Oneiroi.Seshat.Store.HouseReact do
  @moduledoc "A member's react on a house thread's post (seshat#160): the household's, platform-scoped."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_react" do
    field(:household_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:thread, :string)
    field(:thread_title, :string)
    # "trunk", or a reply's number as text.
    field(:post, :string)
    field(:post_by_id, :binary_id)
    field(:glyph, :string)
    field(:by_id, :binary_id)
    field(:by_kind, :string)
    field(:by_name, :string)
    field(:reacted_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HouseReactTold do
  @moduledoc "How far the house's reacts on an author's posts were told her (brain#189): per household and author, only rising."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_react_told" do
    field(:household_id, :binary_id, primary_key: true)
    field(:author_id, :binary_id, primary_key: true)
    field(:through, :integer)
    field(:told_at, :utc_datetime_usec)
    field(:told_in, :string)
  end

  @type t :: %__MODULE__{}
end
