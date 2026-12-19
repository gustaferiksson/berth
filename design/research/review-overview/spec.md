# Review panel: task overview

Signed off 2026-12-18 in the mock (`mock.html`, code `prs=nest order=issues scope=tabs! repo=cards! rows=stat!`). Renders: `final-dark.png`, `final-light.png` (overview), `final-drilled-dark.png` (drilled in). Columns are content cases: issue with many PRs over 4 repos, issue with one PR, PR with no issue, branch with no PR, uncommitted only.

## Overview (root level, only when the session belongs to a task or issue)

- Header row: "Overview" title, the existing list tools trailing.
- Issue card first: issue glyph, state chip (Open, Completed), number and session count, then the title. Its pull requests nest inside the same card under a hairline: PR state octicon, title, second line `#n · repo · review state` (repo only when the task spans several repositories), added and removed lines trailing. Open PRs first; older merged and closed ones fold into one "10 merged, 1 closed" row.
- Other issues of the task: a section "Other issues" with a count, each issue a smaller card with its PRs nested the same way.
- Repositories section last: one rounded list card, a row per repository (folder symbol, name, `head → base` mono, added and removed lines, chevron). Clicking a row drills in; clicking a PR row drills into that PR.

## Drilled in (and the only level when there is no task)

- A back row "Overview" (only when an overview exists), then a path bar: repository, branch.
- PR strip: PR glyph and title, then `#n`, state chip, review state, added and removed lines. Branch without PR: "No pull request" with a Create button and "2 commits ahead of main". Uncommitted only: no strip.
- Tabs (the existing Changes, PRs, Commits, Files, Edited with counts) are the scope switch.
- File rows: status letter, name, dimmed folder, added and removed lines trailing.
