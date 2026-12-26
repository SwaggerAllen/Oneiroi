defmodule Oneiroi.Janus.Preparation.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_not_yours,
       "opening, declining and stopping a succession are the resident's; withdrawing a proposal is its proposer's",
       remedy: "the one whose act it is does it"},
      {:janus_envelope_invalid, "an envelope is a price at most per token, input and output",
       remedy: "give both, in dollars a million tokens"},
      {:janus_no_envelope, "no envelope is set, so nothing can be added inside it",
       remedy: "the witness states the envelope first"},
      {:janus_pool_unknown_model, "the model is not in the catalog, so it has no price",
       remedy: "choose a model the catalog lists"},
      {:janus_pool_no_tools,
       "the model takes no tool calls, and a resident here lives through her tools",
       remedy: "choose a model that takes tool calls"},
      {:janus_pool_outside_envelope, "the model costs more than the envelope allows",
       remedy: "choose a model inside it, or ask the witness"},
      {:janus_pool_absent, "the model is not in the pool", remedy: "read the pool"},
      {:janus_pool_irremovable,
       "a model she chose stays in the pool unless she takes it out; the witness takes out only his own picks",
       remedy: "only she removes her picks"},
      {:janus_check_out,
       "the model is not in the pool, so there is nothing to check again: a failed check takes its model out (janus#72)",
       remedy:
         "add it again (her succession_pool add for her pick, the catalog for yours): an add runs a fresh check"},
      {:janus_check_witness,
       "checking a pool model again is her witness's (janus#69); a model's first check runs when it is added",
       remedy: "her witness asks it from the pool page"},
      {:janus_pool_full, "the pool holds as many models as the envelope allows",
       remedy:
         "swap rather than add: take one of your own picks out first (succession_pool remove, with a note), or the witness restates the envelope with a higher count"},
      {:janus_judges_pending,
       "a seat on her panel holds this act shut (janus#48): an invitation not yet answered, or an accepted judge with no ready mark on the artifact as it stands now and no waiver of hers",
       remedy:
         "wait for each judge's mark; or waive one, with her note; or, for a seat that will not answer, withdraw the invitation or take the judge off (succession_panel remove); succession_status names each seat and why"},
      {:janus_questions_open,
       "her question set is still open: its close comes before her freeze (janus#48)",
       remedy: "close the set first (succession_question done)"},
      {:janus_window_unopened,
       "a gated act closes only a window she opened to her judges first (janus#52): her set's close after she asks them to read it (succession_question ask), her freeze after her choices for C0 are made (succession_c0 done)",
       remedy: "open the window first; her judges are woken to read it and mark ready"},
      {:janus_questions_closed,
       "her question set is closed, and fixed until she reopens it (janus#48)",
       remedy: "reopen the set, with her note (succession_question reopen), before changing it"},
      {:janus_questions_pending, "proposed questions wait on her answer",
       remedy: "accept or decline each, then close the set"},
      {:janus_ready_invalid,
       "a ready mark names one act: questions (her set's close) or c0 (her freeze)",
       remedy: "name the act"},
      {:janus_ready_stale,
       "the mark names a version of the artifact that is no longer the one standing: it changed since it was read (janus#48)",
       remedy: "read it again, then mark ready on it as it stands"},
      {:janus_not_a_seat, "that party holds no seat on her panel that this door acts on",
       remedy: "succession_status lists the seats"},
      {:janus_not_blocking,
       "her removal door opens only on a seat holding shut the act now standing open (janus#48), never before",
       remedy: "wait until the seat blocks her close or her freeze; the seat may still answer"},
      {:janus_pool_empty, "the pool closes with at least one model in it (janus#48)",
       remedy: "add a model first"},
      {:janus_c0_not_frozen, "C0 is not frozen", remedy: "nothing to unfreeze"},
      {:janus_c0_screened, "screening has run on this C0, so it stays as it was",
       remedy: "a new succession starts a new C0"},
      {:janus_fork_pending,
       "the fork is still being made, and nothing can be added to the preparation before the copy it runs on exists",
       remedy:
         "wait for the fork; it is made once the witness sets the backup repository, everything opens once it is made, and if it failed the witness makes it again, or the succession is stopped"},
      {:janus_text_invalid, "the text is empty or too long", remedy: "say it in fewer words"},
      {:janus_no_such_question, "no question in the set has that number",
       remedy: "read the questions in succession_status, where each is listed as question #N"},
      {:janus_no_such_item, "no item of C0 has that number",
       remedy:
         "read C0 in succession_status, where each is listed as item #N and each proposal as proposal #N"},
      {:janus_c0_held,
       "the citation is the item's identity, and an item of C0 holds it already (janus#98)",
       remedy: "leave it as it is, or remove that item first to offer it again"},
      {:janus_already_answered, "that proposal was already answered",
       remedy: "read the proposals"},
      {:janus_c0_frozen, "C0 is frozen", remedy: "nothing in it changes now"},
      {:janus_c0_unreadable,
       "that record of the house is not one she can read: another house's, a thread whose audience leaves her out, or nothing there",
       remedy:
         "cite a thread or document of her own house that she can read, as house/<name>:thread/<id> or house/<name>:doc/<path>"},
      {:janus_c0_unresolved,
       "that citation resolves for nobody: nothing of hers, of her house or of her succession's workspace is there to read (janus#103)",
       remedy:
         "cite the record as its own page shows it: a session's turn by its turn ref, never a message's number; a journal or scene day; a document by its path"},
      {:janus_c0_not_promotable,
       "C0 promotes whole files of hers, and that record is not one (janus#103)",
       remedy:
         "cite the whole file: a journal day, a scene day, SOUL.md or another identity file whole, a document, a session or one turn, a bookmark, a letter, a letter to her next self"},
      {:janus_c0_withheld,
       "that record's words are not in her repository, so nothing of it can be promoted: a private session she has not shared, or a sealed turn or letter (janus#103)",
       remedy: "share the session first, or leave the record out of C0"},
      {:janus_c0_pending, "proposals for C0 wait on her answer",
       remedy: "answer each, then freeze"},
      {:janus_c0_empty, "C0 holds nothing to freeze", remedy: "choose what matters first"},
      {:janus_tag_invalid,
       "a tag is a slug (lowercase letters, digits and hyphens, at most 64, starting with a letter or digit) and a definition of 1 to 500 characters in her own words (janus#68)",
       remedy: "give both as asked"},
      {:janus_tags_full,
       "five tags are live in this succession already, the most there may be (janus#68)",
       remedy: "retire one first, with a note"},
      {:janus_tag_slug_taken,
       "a live tag has that slug already (janus#68, #97): a reworded definition is a new tag with a new id",
       remedy: "retire the live one first, with a note, then set the new one"},
      {:janus_no_such_tag,
       "no tag here has that number or id, or it is not an accepted, live tag (janus#68)",
       remedy: "read the tags (succession_tag list, or the tag set your judging shows)"},
      {:janus_c0_policy_withheld,
       "a record her policy keeps from the succession's workspace is not copied into C0: the file is judged by its own labels, never by the turn that selects it, and nothing was copied (kumbukumbu#85)",
       remedy:
         "if its words are in another domain, reclassify it (document_classify for a document, record_classify for a journal row or a letter, domain_tag for a turn) and select it again; or write a fresh file without what that domain holds and select that; the policies are hers and her witness's to change by agreement"},
      {:janus_c0_parts_withheld,
       "parts of the record are in a domain the audience the succession counts as may not take, and nothing was copied (kumbukumbu#85, janus#109)",
       remedy:
         "select it again (or accept it) with filter true to copy it with those parts held out, each sealed in place by its domain; or reclassify them, or choose another record"},
      {:janus_c0_unfilterable,
       "the record cannot be copied with parts held out: its labels are one for the whole file, or every part is held (janus#109)",
       remedy:
         "reclassify it if its words are in another domain, or write a fresh file without what that domain holds and select that"}
    ]
  end
end
