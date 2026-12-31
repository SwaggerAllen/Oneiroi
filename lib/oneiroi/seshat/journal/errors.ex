defmodule Oneiroi.Seshat.Journal.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_day_invalid, "a journal day is an ISO date", remedy: "name the day as YYYY-MM-DD"},
      {:seshat_entry_kind_invalid, "a journal entry is a plan, a note, a todo or a wrap",
       remedy: "give one of those"},
      {:seshat_register_invalid,
       "an entry's register is correction, praise, instruction or play, or none (spec §6.13, P8)",
       remedy: "say which register the entry is in, or leave it"},
      {:seshat_entry_summary_invalid,
       "an entry's summary is at most 2,000 characters; the entry itself has no limit",
       remedy: "shorten the summary, or leave it out and the view cuts the entry for you"},
      {:seshat_entry_text_invalid, "an entry is a text with words in it",
       remedy: "say it shorter"},
      {:seshat_no_such_todo, "no open todo has that number on that day", remedy: "read the day"},
      {:seshat_scene_invalid,
       "a scene has a one-line title, its first and last turn refs, a few lines of what happened, an optional one-line mood, a register of his, hers or work, an optional list of the people in it (at most 20 names of at most 80 characters, seshat#57), and times as HH:MM on its day or ISO instants; a correction names its scene and says why (seshat#52)",
       remedy: "read the error's detail and write the call again"},
      {:seshat_no_such_scene, "that day holds no scene with that number",
       remedy: "read the day's scenes; a correction row is corrected by another correction"},
      {:seshat_scene_summary_kept,
       "a scene's summary is never overwritten: it is corrected by a row of its own that cites its turns (seshat#52)",
       remedy:
         "write a correction with corrects: <the scene's number>, the turns and the corrected lines"},
      {:seshat_no_such_day, "the schedule never opened that day",
       remedy: "a day opens at its first check-in or its first entry"},
      {:seshat_entry_exists,
       "the day already holds a row with these words (seshat/journal#2): nothing was added, and the answer names it",
       remedy: "nothing is needed; to add the same words again on purpose, word them differently"},
      {:seshat_scene_exists,
       "the day already holds this scene (seshat/journal#2): nothing was added, and the answer names it",
       remedy: "nothing is needed"},
      {:seshat_day_rows_late,
       "a day's file waits for its rows: a change was recorded and the read copy had not caught up (seshat/journal#3)",
       remedy: "nothing is needed: the render is tried again until the change is there"},
      {:seshat_day_render_failed,
       "a day's file raised in its render after its change was recorded (seshat/journal#3)",
       remedy: "nothing is needed: the change is recorded and its job renders the file"}
    ]
  end
end
