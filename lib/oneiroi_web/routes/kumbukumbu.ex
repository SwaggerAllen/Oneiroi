defmodule OneiroiWeb.Routes.Kumbukumbu do
  @moduledoc """
  Kumbukumbu's routes: the adapter contract's MCP server, sessions and turns, memory, letters, reacts, search and what waits.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:mcp, :post, "/", :MCPController, :rpc},
      {:witness, :get, "/residents/:id/sessions", :ConversationController, :index},
      {:witness, :post, "/residents/:id/sessions", :ConversationController, :create},
      {:witness, :get, "/residents/:id/sessions/:key", :ConversationController, :show},
      {:witness, :post, "/residents/:id/sessions/:key/turns", :ConversationController, :turn},
      {:witness, :post, "/residents/:id/sessions/:key/turns/:turn_ref/domain",
       :ConversationController, :tag_domain},
      {:witness, :post, "/residents/:id/sessions/:key/preview", :ConversationController,
       :preview},
      {:witness, :post, "/residents/:id/sessions/:key/stop", :ConversationController, :stop},
      {:witness, :get, "/residents/:id/transcripts/search", :ConversationController, :search},
      {:witness, :get, "/residents/:id/tool-uses", :ConversationController, :tool_uses},
      {:witness, :get, "/residents/:id/search", :SearchController, :search},
      {:witness, :get, "/residents/:id/capture-failures", :ConversationController, :failures},
      {:witness, :post, "/residents/:id/capture-failures/retry-credits", :ConversationController,
       :retry_credits},
      {:witness, :post, "/residents/:id/capture-failures/:turn_ref/retry",
       :ConversationController, :retry},
      {:witness, :post, "/residents/:id/capture-failures/:turn_ref", :ConversationController,
       :resolve},
      {:witness, :get, "/residents/:id/turns/:turn_ref/context", :ConversationController,
       :injections},
      {:witness, :get, "/residents/:id/turns/:turn_ref/traversals", :ConversationController,
       :traversals},
      {:witness, :get, "/residents/:id/turns/:turn_ref/calls", :ToolCallController, :index},
      {:witness, :get, "/residents/:id/turns/:turn_ref/calls/:n", :ToolCallController, :show},
      {:witness, :get, "/residents/:id/turns/:turn_ref/reaches", :RetrievalPatternController,
       :show},
      {:witness, :get, "/residents/:id/retrieval-patterns", :RetrievalPatternController, :index},
      {:witness, :get, "/ops/residents/:id/retrieval-patterns", :RetrievalPatternController,
       :operator},
      {:witness, :post, "/residents/:id/turns", :ConversationController, :capture},
      {:witness, :post, "/residents/:id/turn-start", :ConversationController, :turn_start},
      # A coder's conversation (kumbukumbu#169-#171): its end and resume,
      # its attempt record, and a Stop continuation's nonce.
      {:witness, :post, "/residents/:id/sessions/:key/end", :ConversationController,
       :end_session},
      {:witness, :post, "/residents/:id/sessions/:key/resume", :ConversationController,
       :resume_session},
      {:witness, :post, "/residents/:id/attempts", :AttemptController, :record},
      {:witness, :post, "/residents/:id/continuations", :AttemptController, :continuation},
      {:witness, :get, "/residents/:id/context", :ConversationController, :context},
      {:witness, :get, "/residents/:id/waiting", :WaitingController, :show},
      {:witness, :get, "/residents/:id/bookmarks", :MemoryController, :bookmarks},
      {:witness, :get, "/residents/:id/density", :MemoryController, :density},
      {:witness, :get, "/residents/:id/index", :MemoryController, :index_now},
      {:witness, :get, "/residents/:id/retrieval", :MemoryController, :retrieval},
      {:witness, :get, "/residents/:id/retrieval/turns/:turn", :MemoryController, :learning},
      {:witness, :get, "/residents/:id/retrieval/cutover", :MemoryController, :cutover},
      {:witness, :get, "/residents/:id/letters", :MemoryController, :letters},
      {:witness, :post, "/residents/:id/letters", :MemoryController, :send_letter},
      {:witness, :get, "/residents/:id/letters/addresses", :MemoryController, :letter_addresses},
      {:witness, :get, "/residents/:id/letters/parties", :MemoryController, :letter_parties},
      {:witness, :get, "/residents/:id/bookmarks/:number", :MemoryController, :bookmark},
      {:witness, :post, "/residents/:id/bookmarks/:number/pin", :MemoryController, :pin},
      {:witness, :delete, "/residents/:id/bookmarks/:number/pin", :MemoryController, :unpin},
      {:witness, :get, "/residents/:id/bookmark-proposals", :MemoryController, :proposals},
      {:witness, :post, "/residents/:id/bookmark-proposals", :MemoryController, :propose},
      {:witness, :get, "/residents/:id/record-classification-proposals", :MemoryController,
       :record_classification_proposals},
      {:witness, :post, "/residents/:id/record-classification-proposals", :MemoryController,
       :propose_record_classification},
      {:witness, :get, "/residents/:id/tags", :MemoryController, :tags},
      {:witness, :post, "/residents/:id/tags", :MemoryController, :create_tag},
      {:witness, :post, "/residents/:id/tags/:slug/decision", :MemoryController, :decide_tag},
      {:witness, :delete, "/residents/:id/tags/:slug", :MemoryController, :retire_tag},
      {:witness, :get, "/residents/:id/tags/:slug/taggings", :MemoryController, :tagged},
      {:witness, :post, "/residents/:id/taggings", :MemoryController, :apply_tag},
      {:witness, :delete, "/residents/:id/taggings", :MemoryController, :remove_tagging},
      {:witness, :get, "/residents/:id/revisions", :MemoryController, :revisions},
      {:witness, :post, "/residents/:id/revisions", :MemoryController, :revise},
      {:witness, :get, "/residents/:id/reacts", :ReactController, :index},
      {:witness, :post, "/residents/:id/reacts", :ReactController, :react},
      {:witness, :get, "/residents/:id/reacts/vocabulary", :ReactController, :vocabulary},
      {:witness, :put, "/residents/:id/reacts/vocabulary", :ReactController, :set_vocabulary}
    ]
  end
end
