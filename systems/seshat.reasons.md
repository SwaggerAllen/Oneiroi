# seshat: reasons

## #12
Spec §3.2's store table: files in the repo, git; derived indexes are
"an index run over files and projections", neither store nor event. The
event carries the hash and not the content because the content is
already a committed file and the log would hold every version twice.
The hash column being the index's, not the stream's, is the defect the
suite found: a rewrite that embedded nothing.

### #13, the bounds
The bound on a segment was 100, a guess, and the import's rehearsal on
Lily's repository left a 104-character wiki name behind under it. 255 is
a filesystem's own bound on a name. The whole path had no bound at all
while every column holding one is `:string`, 255 wide in Postgres, so a
deep enough path would have failed in a projector rather than at the
check; it is bounded there now.

### #15, the batches
The index sent every changed chunk in one request. Sized before Lily's
import, her library is about 549,000 tokens in a thousand-odd chunks,
where OpenAI documents an embeddings request at most 2,048 inputs and
300,000 tokens; the request would very likely have been refused and the
import would have completed with her library unsearchable. The bounds
are set well under those documented limits and are guesses, not
measurements against OpenRouter.

### #15, the groups
The paragraph re-cut (kumbukumbu#229) left every document's digest
empty, so the first write after its release re-embedded a whole library
in the run that follows the write, inside the writing request. Every
vector was held until one transaction at the end: at 1,536 floats a
vector, a few thousand paragraphs are hundreds of megabytes of process
heap, past the 2 GiB instance, and a killed run wrote nothing, so the
retried write started again from none and the instance was killed every
few minutes (apsu#67's memory watch read it). Written a group at a time,
a run holds one group's vectors, and a run that dies keeps the groups it
wrote. Each file's chunks still replace its old ones in one transaction,
so a search never sees two versions of a file.
