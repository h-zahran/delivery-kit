**C — clarify, looped.** Invoke `/speckit-clarify`. The tool asks one
question at a time, best-effort marked `**Question:**`. THE HUMAN
ANSWERS EVERY QUESTION — never answer one yourself, never skip one. This
is the gate that needs knowledge only the owner has; `--auto` never
collapses it. Loop until the tool has no questions or `maxClarifyPasses`
is reached; a cap breach is a conditional stop: show what is still
unclear and ask whether to proceed anyway.
<!-- end -->
