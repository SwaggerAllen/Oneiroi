defmodule Oneiroi.Seshat.MemoryReports.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_memory_consent_refused,
       "the requested consent decision could not be recorded (seshat/memory_reports#8, #9)",
       remedy:
         "Review the filing’s consent status and address the reason given before trying again."},
      {:seshat_memory_args,
       "a memory report's arguments name what it is, each in its shape: kind, reason, account and, for a correction, subject, old and new, or for a not-found, what and where you looked (seshat#134)",
       remedy: "give the one named, in the shape named; nothing was filed"},
      {:seshat_memory_unresolved,
       "a memory filing names records the library resolves: a citation that does not resolve is refused and never guessed (seshat#134)",
       remedy:
         "name it as a search hit, a footnote or a citation names it; a search of yours with no citation goes in looked_named, in your own words"},
      {:seshat_memory_not_yours,
       "each surface keeps its owner (seshat#136, #137): she corrects hers and files not-founds; her witness corrects his own words and proposes corrections to hers; neither corrects the other's, and no one files about another resident's memory",
       remedy:
         "write to the other party that you think it is wrong; a proposal waits on her answer"},
      {:seshat_memory_never_corrected,
       "keepsakes, letters she received and other people's words (mail, feeds, correspondence, external sources, books, a house's or a succession's documents) are never corrected (seshat#136)",
       remedy: "write a note of your own beside it instead"},
      {:seshat_memory_not_correctable,
       "the memory door corrects her library documents in place, records of a moment beside their words, and his own words by him; this kind is none of those (seshat#136)",
       remedy: "write to your witness about it"},
      {:seshat_memory_other_door,
       "a correction fixes facts (a date, a name, a number, a citation, an attribution, a quotation): a stance, style, a tag, a domain, a classification or an identity file has its own door (seshat#136)",
       remedy: "use the door named"},
      {:seshat_memory_moved,
       "a correction binds to the exact version it read, and the record has moved past it; nothing landed (seshat#135)",
       remedy: "read it again and file again against the version it holds now"},
      {:seshat_memory_not_read,
       "a correction from a turn replaces only words that turn read whole (brain#177, seshat#135); nothing was recorded",
       remedy: "read the words in this turn, every page holding them, then file again"},
      {:seshat_memory_words_absent,
       "a correction names the exact words it replaces, as they stand in the version read (seshat#135)",
       remedy: "quote them exactly as you read them"},
      {:seshat_memory_private_words,
       "a memory report describes what happened and never carries the private part's words, a path, a citation or a traversal (gaia#67)",
       remedy:
         "say what happened in your own words without them; the preview shows the report exactly as it will be sent"},
      {:seshat_memory_lease,
       "her witness's editor holds that file (seshat#55), so the correction cannot land in it now; nothing was recorded",
       remedy: "file again once the lease is released or takeable"},
      {:seshat_memory_no_proposal,
       "no open correction proposal of her witness's has that number (seshat#137)",
       remedy: "memory (action: \"report_list\") names the proposals waiting on you"},
      {:seshat_memory_no_notice,
       "a memory notice is opened by its recipient alone, and no notice of yours has that name (seshat#139)",
       remedy: "memory (action: \"report_list\") names your notices"},
      {:seshat_memory_no_filing, "no filing of hers has that number (seshat#141)",
       remedy: "memory (action: \"report_list\") names her filings"}
    ]
  end
end
