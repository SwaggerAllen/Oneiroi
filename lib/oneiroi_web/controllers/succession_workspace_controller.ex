defmodule OneiroiWeb.SuccessionWorkspaceController do
  @moduledoc """
  A succession's workspace as a witness on its roster reads and writes it
  (seshat#114): the house's shelf pointed at the succession's own
  repository, `/v1/residents/:id/succession/workspace/…`, `:id` the
  resident whose succession it is. Membership is the roster's, checked by
  the library on every call: a witness off it is refused by name, never
  shown that a workspace exists.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Seshat
  alias OpenApiSpex.Schema

  tags(["succession"])

  @id [in: :path, type: :string, required: true]

  operation(:files,
    summary:
      "The succession's workspace as Records lists it (seshat#114): WORKSPACE.md (its roster), each thread and each document",
    parameters: [id: @id],
    responses: [
      ok:
        {"the files", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/LibraryIndex"}}
    ]
  )

  def files(conn, %{"id" => id}),
    do: within(conn, id, &Seshat.household_files(actor(conn), space: &1))

  operation(:shelf,
    summary:
      "The succession's workspace's shelf (seshat#118): the workspace commit, its threads, last updated first, and its documents, C0's copies among them, fifty at a time from `from`",
    parameters: [id: @id, from: [in: :query, type: :integer]],
    responses: [ok: {"the shelf", "application/json", %Schema{type: :object}}]
  )

  def shelf(conn, %{"id" => id} = params) do
    from =
      case Integer.parse(to_string(params["from"] || "0")) do
        {n, ""} when n >= 0 -> n
        _other -> 0
      end

    within(conn, id, &Seshat.household_shelf(actor(conn), from, space: &1))
  end

  operation(:work_threads,
    summary: "Work's list at this succession workspace's commit (seshat/household#9)",
    parameters: [id: @id],
    responses: [
      ok:
        {"the workspace's tasks and threads", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/WorkThreads"}}
    ]
  )

  def work_threads(conn, %{"id" => id}),
    do: within(conn, id, &Seshat.household_work_threads(actor(conn), %{space: &1}))

  operation(:read,
    summary:
      "One thread whole, a document, or WORKSPACE.md, from the succession's workspace, by its path; at pins a commit",
    parameters: [
      id: @id,
      path: [in: :query, type: :string, required: true],
      at: [in: :query, type: :string]
    ],
    responses: [ok: {"the thread or document", "application/json", %Schema{type: :object}}]
  )

  def read(conn, %{"id" => id} = params) do
    path = to_string(params["path"] || "")
    at = blank(params["at"])
    within(conn, id, &Seshat.household_read(actor(conn), path, at: at, space: &1))
  end

  operation(:search,
    summary:
      "The succession's workspace searched: every word of q in its threads, documents and WORKSPACE.md; scope narrows to threads, records or charter",
    parameters: [
      id: @id,
      q: [in: :query, type: :string, required: true],
      scope: [in: :query, type: :string]
    ],
    responses: [ok: {"the hits", "application/json", %Schema{type: :object}}]
  )

  def search(conn, %{"id" => id} = params) do
    scope =
      if params["scope"] in ~w(threads records charter), do: params["scope"], else: "everything"

    q = to_string(params["q"] || "")
    within(conn, id, &Seshat.household_search(actor(conn), q, scope, space: &1))
  end

  operation(:post,
    summary:
      "Post to the succession's workspace as this witness: a thread (title, content) or a document of a household kind at a path; no ballot, beat or turn runs there",
    parameters: [id: @id],
    request_body:
      {"the post", "application/json",
       %Schema{
         type: :object,
         properties: %{
           title: %Schema{type: :string},
           content: %Schema{type: :string},
           path: %Schema{type: :string},
           kind: %Schema{type: :string},
           doc: %Schema{type: :string}
         }
       }},
    responses: [created: {"the post", "application/json", %Schema{type: :object}}]
  )

  def post(conn, %{"id" => id} = params) do
    attrs = Map.take(params, ~w(title content path kind doc mode))
    within(conn, id, &Seshat.household_post(actor(conn), attrs, space: &1), 201)
  end

  operation(:reply,
    summary: "Reply in a thread of the succession's workspace as this witness",
    parameters: [id: @id],
    request_body:
      {"the reply", "application/json",
       %Schema{
         type: :object,
         required: [:thread, :content],
         properties: %{
           thread: %Schema{type: :string},
           content: %Schema{type: :string},
           in_reply_to: %Schema{type: :integer}
         }
       }},
    responses: [created: {"the reply", "application/json", %Schema{type: :object}}]
  )

  def reply(conn, %{"id" => id} = params) do
    attrs = %{"content" => params["content"], "in_reply_to" => params["in_reply_to"]}
    thread = to_string(params["thread"] || "")
    within(conn, id, &Seshat.household_reply(actor(conn), thread, attrs, space: &1), 201)
  end

  operation(:promote,
    summary:
      "Promote a file to the succession's workspace (seshat#99, #114): a resident's own act, so a witness is refused by name",
    parameters: [id: @id],
    request_body:
      {"the promotion", "application/json",
       %Schema{
         type: :object,
         required: [:path],
         properties: %{
           path: %Schema{type: :string},
           commit: %Schema{type: :string},
           terms: %Schema{type: :string, enum: ["workspace_only", "may_reshare"]},
           note: %Schema{type: :string}
         }
       }},
    responses: [created: {"the copy", "application/json", %Schema{type: :object}}]
  )

  def promote(conn, %{"id" => id} = params) do
    attrs = Map.take(params, ~w(commit terms note))
    path = to_string(params["path"] || "")
    within(conn, id, &Seshat.household_promote(actor(conn), path, attrs, space: &1), 201)
  end

  # The workspace of hers whose roster the caller is on, then the call in
  # it; a caller on none is refused as the library names it.
  defp within(conn, resident_id, fun, status \\ 200) do
    with {:ok, space} <- Seshat.succession_space(actor(conn), resident_id),
         {:ok, result} <- fun.(space) do
      conn |> put_status(status) |> json(result)
    else
      {:error, %{kind: :seshat_workspace_not_member} = e} ->
        error(conn, 403, e)

      {:error, %{kind: :seshat_workspace_removed} = e} ->
        error(conn, 410, e)

      {:error, %{kind: kind} = e}
      when kind in [:seshat_household_no_such_document, :seshat_household_no_such_thread] ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  defp blank(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: v)
  defp blank(_v), do: nil
end
