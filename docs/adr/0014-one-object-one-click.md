# 0014 One object, one click

## Context

The same PR, issue, commit or session did a different thing on every surface. A PR pill opened GitHub in the sidebar, a read-only diff in Review and a session in the launcher. Cmd-click left the app on some rows, a hover-only menu hid the other actions, and a setting (`githubLinksOpenInBerth`) forked every link between the Browser pane and the system browser. The flow overhaul research (design/research/2026-12-10-flow-overhaul.md, C4) lists 18 such cases.

## Decision

`Store.reveal(RevealTarget)` (`StoreReveal.swift`) is the one path for anything that points at an object: `.pullRequest`, `.issue`, `.commit`, `.session` and `.agent` (a child session). Every sidebar and Review row, pill, chip, link and launcher hit calls it, and a plain click always does the same thing: open the object inside Berth.

- Pull request or issue with a Review session: a page tab beside the session's document tabs (`ItemPageView`, native, docs/adr/0013 for the tab bar). Opening it again focuses the existing tab.
- Pull request or issue with Review off or no session: the centre shows it (`ItemsCentre`), and a pull request with a local checkout starts or resumes a session instead (`Store.openPullRequest`).
- Commit: its read-only diff tab. Session: `Store.activate`. Child agent: a side tab with its Conversation, falling back to `activate` when no tab can be shown.
- Links in Conversation, the Browser pane and anywhere an `openURL` action runs go through `Store.openLink`, which turns a parsable GitHub PR or issue URL into a reveal and leaves every other URL to `LinkDestination` (github.com pages Berth cannot parse still open in the Browser pane, the rest in the system browser).

Everything else is a menu item with the same labels on every surface (`RevealMenu`): Open, Open on GitHub, Copy Link, plus surface-specific extras such as Start Session or Show Diff in Review. The menu button is always visible and hit-testable; it is never hover-gated. Hover cards stay read-only previews. Cmd-click no longer leaves the app.

## Rejected alternatives

- Keep `githubLinksOpenInBerth`: one setting that changes what every link does is the inconsistency, not a fix for it. Open on GitHub is a menu item.
- A different default per surface (diff in Review, session in the launcher): this was the problem. Surface-specific actions are extras in the shared menu.
- Reveal opening only a session tab, never a centre page: a PR or issue with no session would have nowhere to show, and the research decided to show the page with a Start Session action.

## Known limits

- Reveal for a PR or issue needs `gh` signed in to load the page; without it the page shows an unavailable state with Try Again, and Open on GitHub stays in the menu.
- The tab bar and the mode switcher are still separate navigation levels. The single tab strip from the research (layer 3) is not built, so docs/adr/0010 and 0011 still describe live behaviour.
