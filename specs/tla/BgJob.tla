---- MODULE BgJob ----
\* Models a background statement `cmd &` run by interp.Runner.Run with an
\* ExecHandler like Crush's groupExecHandler (own process group, terminate
\* group on ctx cancel), and a caller that reads its stdout buffer after Run.
\* Go files modelled (mvdan/sh v3.15.0):
\*   interp/runner.go:401-453   Background branch of stmt: r.bgJobs.Go, close(bg.done) after r2.Run
\*   interp/api.go:1333-1380    Runner.Run returns without joining bgJobs
\*   interp/api.go:1408-1419    WaitBackground = bgJobs.Wait
\*   interp/builtin.go:458-497  wait builtin (waitDone on bg.done / ctx)
\*   interp/jobs.go:55-63       waitDone
\*   interp/handler.go:175-222  DefaultExecHandler: cmd.Wait incl. stdout copy goroutine (os/exec)
\* Crush side (taigrr/crush v0.95.48): internal/shell/process_unix.go:104-185
\*   (groupExecHandler, waitGroup), internal/shell/run.go:55-86 (Run, no WaitBackground),
\*   internal/backend/agent.go:542-556 and internal/hooks/runner.go:203-225 (read buffers after Run).
\* Abstracted: one job, one leader process, one optional grandchild in the same
\* group; os/exec's stdout copier for a non-*os.File writer is one goroutine
\* that ends when the leader exits (WaitDelay collapsed to "may end then");
\* the foreground part of the script is a single step.
CONSTANT WaitBg   \* TRUE: caller calls WaitBackground before reading output
VARIABLES main, job, leader, grand, copier, cancelled
vars == <<main, job, leader, grand, copier, cancelled>>

Init == main = "run" /\ job = "none" /\ leader = "none" /\ grand = "none"
        /\ copier = "idle" /\ cancelled = FALSE

SpawnJob == main = "run" /\ main' = "fg" /\ job' = "running"
            /\ UNCHANGED <<leader, grand, copier, cancelled>>
\* handler: cmd.Start; leader may fork a grandchild (e.g. nohup x &)
JobStart == job = "running" /\ job' = "handler" /\ leader' = "alive" /\ copier' = "copying"
            /\ grand' \in {"none", "alive"} /\ UNCHANGED <<main, cancelled>>
LeaderExit == leader = "alive" /\ leader' = "exited" /\ UNCHANGED <<main, job, grand, copier, cancelled>>
GrandExit == grand = "alive" /\ grand' = "dead" /\ UNCHANGED <<main, job, leader, copier, cancelled>>
\* cmd.Wait: copier finishes at EOF or after WaitDelay once the leader exited
CopierDone == copier = "copying" /\ leader = "exited" /\ copier' = "done"
              /\ UNCHANGED <<main, job, leader, grand, cancelled>>
Cancel == ~cancelled /\ cancelled' = TRUE /\ UNCHANGED <<main, job, leader, grand, copier>>
\* AfterFunc(ctx, terminateGroups)
TermGroup == cancelled /\ job = "handler" /\ (leader = "alive" \/ grand = "alive")
             /\ leader' = (IF leader = "alive" THEN "exited" ELSE leader)
             /\ grand' = (IF grand = "alive" THEN "dead" ELSE grand)
             /\ UNCHANGED <<main, job, copier, cancelled>>
\* handler returns after cmd.Wait; r2.Run returns; close(bg.done); bgJobs.Done
JobDone == job = "handler" /\ copier = "done" /\ job' = "done"
           /\ grand' = (IF cancelled /\ grand = "alive" THEN "dead" ELSE grand)
           /\ UNCHANGED <<main, leader, copier, cancelled>>
RunReturn == main = "fg" /\ main' = (IF WaitBg THEN "waitbg" ELSE "returned")
             /\ UNCHANGED <<job, leader, grand, copier, cancelled>>
WaitBackground == main = "waitbg" /\ job \in {"done"} /\ main' = "returned"
                  /\ UNCHANGED <<job, leader, grand, copier, cancelled>>
\* caller reads stdout.String()
Read == main = "returned" /\ main' = "read" /\ UNCHANGED <<job, leader, grand, copier, cancelled>>

Next == SpawnJob \/ JobStart \/ LeaderExit \/ GrandExit \/ CopierDone \/ Cancel
        \/ TermGroup \/ JobDone \/ RunReturn \/ WaitBackground \/ Read
        \/ (main = "read" /\ job = "done" /\ grand # "alive" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(SpawnJob) /\ WF_vars(JobStart) /\ WF_vars(LeaderExit)
        /\ WF_vars(GrandExit) /\ WF_vars(CopierDone) /\ WF_vars(JobDone)
        /\ WF_vars(RunReturn) /\ WF_vars(WaitBackground) /\ WF_vars(Read)

\* Crush (agent.go, hooks/runner.go comment) assumes nothing writes the
\* buffers once Run has returned and they are read.
NoWriteAfterRead == main = "read" => copier # "copying"
\* interp: a job is reported done only once its handler returned
DoneAfterLeader == job = "done" => leader = "exited"
\* Crush waitGroup comment: on cancel, the group is gone before the command is reported done
CancelledDoneGroupGone == [][JobDone /\ cancelled => grand' # "alive"]_vars
Terminates == <>(main = "read" /\ job = "done")
====
