defmodule Oneiroi.Seshat.Sources.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_external_invalid,
       "an external source is an http(s) URL: a web page, or a GitHub file (github.com/<owner>/<repo>/blob/<ref>/<path>)",
       remedy: "give the page's URL, or the file's GitHub URL"},
      {:seshat_external_not_fetched, "that external source has no copy yet",
       remedy: "wait for the reader's fetch, or ask for one"},
      {:seshat_external_copy_invalid,
       "a fetched copy is words of at most the library's bound, with the source's title",
       remedy: "fetch it again; a page past the bound is not kept"},
      {:seshat_research_settled, "that research question is already answered or failed",
       remedy: "ask it again as a new question"},
      {:seshat_digest_invalid, "a digest is asked from an instant",
       remedy: "the service sets it; a hand-made one is a bug"},
      {:seshat_digest_settled, "that digest is already compiled or failed",
       remedy: "ask for a new digest"},
      {:seshat_book_invalid,
       "a book is a readable, DRM-free EPUB with a title and at least one chapter of words, imported with a rights note: public-domain, house-shareable or purchased-drm-free (seshat#98)",
       remedy:
         "upload the .epub itself (not a Kindle file), and choose the rights note that is true of it"},
      {:seshat_book_no_such, "no such book, or no such chapter in it (seshat#98)",
       remedy:
         "book (action: \"read\") with only the book's slug shows its contents and her place in it"},
      {:seshat_book_not_read,
       "that chapter is not read on her record, so there is no read to take back (seshat#127)",
       remedy: "book (action: \"read\") with contents: true shows each chapter's state"}
    ]
  end
end
