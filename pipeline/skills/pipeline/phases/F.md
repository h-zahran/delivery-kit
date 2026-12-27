**F — analyze, auto-fix loop.** Run `/speckit-analyze`. Fan the fixes
out across agents grouped by target artefact (never two agents on one
file), capped by `maxParallelAgents`, at most `maxAnalyzeIters`
iterations. A round that finds no CRITICAL or HIGH finding is the last:
fix its findings, then end the loop. A later round checks only the
findings still open and the text the last fixes changed, never a fresh
full pass. A cap breach is a conditional stop. Log each iteration in
`analyze_changelog`.
<!-- end -->
