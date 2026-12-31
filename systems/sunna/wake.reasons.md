# sunna/wake: reasons

## #3
A question's wake to a resident (T154, 2026-12-27) was manifested, read, and woke her; her turn then crashed when a recall query was cancelled, and the log still read the wake as delivered and read, so nothing on the log told anyone it had failed, and nothing tried it again. The read mark cannot carry the failure: it is set before her runner is called and gaia#78 reads it as delivery attempted, nothing more, so the failure needs a mark of its own beside it. Recording it where every wake already passes (the house's, the household's, a succession's and the letters' routes) gives every channel an honest log at once, whichever of them later tries again. A wait outlasted is still her turn running, so it is no failure. Only a crash or a turn that never ran is worth another try: a decline is her state or her policy, and a spent budget stays spent, so a retry would only fail the same way.

## #5

A wake's manifest answered as failed while its event was in sent the caller to try again under a new id, so one wake could be logged twice, or a turn that was going to run was given up.
