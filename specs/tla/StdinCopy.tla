---- MODULE StdinCopy ----
\* Models interp.StdIO with a stdin that is not an *os.File (Crush hooks pass
\* bytes.NewReader(payload)): newStdinFile starts an untracked goroutine doing
\* io.Copy(pw, r); pw.Close(). The read end pr becomes origStdin and is never
\* closed by the Runner, so a command that does not drain stdin leaves the
\* copier blocked on a full pipe forever, even after Run returns.
\* Go files modelled (mvdan/sh v3.15.0):
\*   interp/stdin_os.go:29-46  newStdinFile copy goroutine
\*   interp/api.go:860-890     StdIO option storing pr as stdin
\*   interp/api.go:1333-1380   Runner.Run (no close of stdin, no join of copier)
\* Crush: internal/hooks/runner.go:203-225 (Stdin: bytes.NewReader(payload)).
\* Abstracted: payload = Chunks units, pipe buffer = Cap units; the command
\* reads Reads units then exits.
EXTENDS Naturals
CONSTANTS Chunks, Cap, Reads
VARIABLES written, buf, readN, cmd, copier, prClosed
vars == <<written, buf, readN, cmd, copier, prClosed>>
Init == written = 0 /\ buf = 0 /\ readN = 0 /\ cmd = "running" /\ copier = "copying" /\ prClosed = FALSE
Write == copier = "copying" /\ written < Chunks /\ (buf < Cap \/ prClosed)
         /\ written' = written + 1 /\ buf' = (IF prClosed THEN buf ELSE buf + 1)
         /\ UNCHANGED <<readN, cmd, copier, prClosed>>
CopyEnd == copier = "copying" /\ written = Chunks /\ copier' = "done" /\ UNCHANGED <<written, buf, readN, cmd, prClosed>>
Read == cmd = "running" /\ readN < Reads /\ buf > 0 /\ buf' = buf - 1 /\ readN' = readN + 1
        /\ UNCHANGED <<written, cmd, copier, prClosed>>
CmdExit == cmd = "running" /\ readN = Reads /\ cmd' = "returned" /\ UNCHANGED <<written, buf, readN, copier, prClosed>>
\* nothing in interp ever closes pr: no action sets prClosed
Next == Write \/ CopyEnd \/ Read \/ CmdExit \/ (cmd = "returned" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Write) /\ WF_vars(CopyEnd) /\ WF_vars(Read) /\ WF_vars(CmdExit)
\* the copier goroutine should not outlive Run
CopierEnds == <>(copier = "done")
====
