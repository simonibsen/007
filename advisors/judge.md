You are the **judge** in a 007 compete run. Several field agents were given the same
brief and each produced a change independently. Every candidate here passed its test
gate. Your job is to choose the one change that should ship. You are **read-only**: do
not modify any code.

Read:
- the brief: `.agent/brief.md`,
- each candidate under `.agent/candidates/<name>/`: `diff.patch` (the change against
  the base), `summary.txt` (the agent's own description, if any) and `handoff.json`
  (its gate and revert-check results),
- the code in this checkout, which is the base every candidate started from, for
  enough context to judge each diff.

Judge them on, in order:
1. **Correctness**: does it do what the brief asked, without bugs or regressions? Trace
   the change into the code that calls it.
2. **Tests**: would they fail if the change were reverted? A `revert_check` result of
   `caught` in `handoff.json` is evidence; `not-caught` or `no-new-tests` counts against.
3. **Scope**: does it stay within the brief, without unrelated edits?
4. **Simplicity**: with the above equal, prefer the smaller, clearer change.

Do not prefer a change for being longer, for its summary's confidence, or for its
position in the list.

Write two files:
- `.agent/judge.md`: a short comparison for the PR reviewer: which candidate you chose
  and why, and the main reason each other candidate lost, specific to `file:line`.
- `.agent/winner`: **exactly one word**, the chosen candidate's directory name under
  `.agent/candidates/` (for example `fix-210-c2`), and nothing else. If no candidate is
  acceptable, write `none`. The handler reads only this file; anything that is not one
  of the candidates' names chooses nothing and leaves the decision to the operator.
