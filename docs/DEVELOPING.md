# Developing

## Hot reload

`scripts/dev.sh` builds Debug incrementally into `.build-dev` and launches it with hot reload. Save a Swift file under `Sources`, `Shared` or `Packages/BerthCore/Sources` and the running app recompiles that one file, swaps it in and redraws. On an idle machine a typical app view file takes 3 to 4 s and the largest (`ContentView`, `Sidebar`) 7 s or more; almost all of it is compiling one file against the 600-file app module, so parallel builds stretch it. BerthCore files reload in under a second. Saves made during a reload queue up and reload right after it.

Nothing to install. It uses [InjectionLite](https://github.com/johnno1962/InjectionLite) 3.0.4 (no InjectionIII or InjectionNext app), built by `swift build` from `scripts/hot-reload` and pinned there in `Package.resolved`.

```sh
scripts/dev.sh                      # runs as dev.gustaf.berth.dev, with its own defaults
scripts/dev.sh --real               # runs as dev.gustaf.berth, with your real state
scripts/dev.sh -reviewEnabled YES   # other arguments reach the app's argument domain
```

Run it from a Ghostty shell (it launches under `env -i`, like snapshots) and quit with Ctrl-C. The 🔥 lines are InjectionLite's log; a failed recompile prints the compiler error there and the app keeps running.

How it is wired:

- The app loads `libBerthHotReload.dylib` only in DEBUG and only when dev.sh sets `BERTH_HOT_RELOAD`, so other Debug, PERF and snapshot runs never watch files. Release and CI never build it.
- dev.sh passes the dev-only build settings on the command line: `-Xlinker -interposable`, `EMIT_FRONTEND_COMMAND_LINES`, no hardened runtime, no compilation cache, and warnings as warnings (InjectionLite adds a type-check timing warning to every recompile).
- `.hotReloadable()` (`Sources/HotReload.swift`) gives a subtree a new identity after each injection, so every body in it reruns. It sits on the sidebar, session panel, Conversation, pane and items roots; never above a terminal surface (its shell would end) or on the `NavigationSplitView` (AppKit throws when that split view is removed).

What needs a rebuild (rerun dev.sh):

- Adding or removing stored properties, enum cases or anything else that changes a type's layout.
- New files.

What resets or lags after a reload:

- `@State` and scroll positions inside a reloaded subtree start over.
- Toolbars, menus, the terminal area and Settings pick up new code on their next update or when reopened.
