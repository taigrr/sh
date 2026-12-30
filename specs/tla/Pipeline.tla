---- MODULE Pipeline ----
\* Models `a | b` in interp.Runner: the left stage runs in a wg.Go goroutine,
\* the right stage in the calling goroutine, then wg.Wait; with ctx cancel
\* propagated to each stage's ExecHandler (Crush groupExecHandler kills the group).
\* Go files modelled (mvdan/sh v3.15.0):
\*   interp/runner.go:752-818  BinaryCmd Pipe/PipeAll: newPipe, wg.Go(pipeElem), r3.pipeElem, wg.Wait
\*   interp/runner.go:540-560  execStarted closes handed pipe ends once a program inherits them
\*   interp/handler.go:175-222 DefaultExecHandler cmd.Wait / CommandContext cancel
\* Crush: internal/shell/process_unix.go:104-185 waitGroup (AfterFunc terminateGroups).
\* Abstracted: pipe contents (a stage may block writing until the reader exits
\* or reads; modelled as "left may only exit after right exits or reads"),
\* exit codes and pipefail; signal escalation is one TermGroup step.
VARIABLES st, cancelled, runDone
Stages == {"L", "R"}
vars == <<st, cancelled, runDone>>
Init == st = [s \in Stages |-> "idle"] /\ cancelled = FALSE /\ runDone = FALSE
Start(s) == st[s] = "idle" /\ st' = [st EXCEPT ![s] = "running"] /\ UNCHANGED <<cancelled, runDone>>
\* the left stage writing a full pipe can exit only via EPIPE once R is gone, or normally
Exit(s) == st[s] = "running" /\ st' = [st EXCEPT ![s] = "exited"] /\ UNCHANGED <<cancelled, runDone>>
Cancel == ~cancelled /\ ~runDone /\ cancelled' = TRUE /\ UNCHANGED <<st, runDone>>
TermGroup(s) == cancelled /\ st[s] = "running" /\ st' = [st EXCEPT ![s] = "exited"] /\ UNCHANGED <<cancelled, runDone>>
\* handler returned (cmd.Wait) -> pipeElem returns
Return(s) == st[s] = "exited" /\ st' = [st EXCEPT ![s] = "returned"] /\ UNCHANGED <<cancelled, runDone>>
\* a cancelled stage that never started returns at once (r.stop(ctx))
Skip(s) == cancelled /\ st[s] = "idle" /\ st' = [st EXCEPT ![s] = "returned"] /\ UNCHANGED <<cancelled, runDone>>
\* r3.pipeElem returned and wg.Wait returned
RunReturn == ~runDone /\ \A s \in Stages : st[s] = "returned" /\ runDone' = TRUE /\ UNCHANGED <<st, cancelled>>
Next == (\E s \in Stages : Start(s) \/ Exit(s) \/ TermGroup(s) \/ Return(s) \/ Skip(s))
        \/ Cancel \/ RunReturn \/ (runDone /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ \A s \in Stages : WF_vars(Start(s)) /\ WF_vars(Return(s)) /\ WF_vars(TermGroup(s))
        /\ WF_vars(RunReturn)
NoChildAfterReturn == runDone => \A s \in Stages : st[s] = "returned"
CancelTerminates == cancelled ~> runDone
====
