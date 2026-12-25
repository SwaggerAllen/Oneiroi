# seshat: reasons

## #12
Spec §3.2's store table: files in the repo, git; derived indexes are
"an index run over files and projections", neither store nor event. The
event carries the hash and not the content because the content is
already a committed file and the log would hold every version twice.
The hash column being the index's, not the stream's, is the defect the
suite found: a rewrite that embedded nothing.
