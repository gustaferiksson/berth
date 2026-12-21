#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

RUNS="${RUNS:-3}"
OUT="${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/berth-perf.XXXXXX")}"
APP="${APP:-$PWD/.build-perf/Build/Products/Release/Berth.app/Contents/MacOS/Berth}"
ONLY="${ONLY:-}"
ARGS="${ARGS:-}"

report() {
  jq -s -r '
    def median: sort | .[(length / 2) | floor];
    def round1: (. * 10 | round) / 10;
    def span(f): map(f) as $v | "\($v | median | round1) (\($v | min | round1) to \($v | max | round1))";
    def top(f): (.[0] | f // {}) | to_entries | sort_by(-.value) | .[0:4] | map("\(.key) \(.value | round1)") | join(", ");
    group_by([.scenario, .step]) | map(
      "| \(.[0].scenario) | \(.[0].step) | \(span(.wallMedianMs)) | \(if .[0].wallP95Ms then "\(map(.wallP95Ms) | median | round1) / \(map(.wallMaxMs) | median | round1)" else "" end) | \(span(.mainMedianMs)) | \(if .[0].stallMedianMs then span(.stallMedianMs) else "" end) | \(if .[0].processMs then span(.processMs) else "" end) | \(span(.bodiesPerAction)) | \(span(.notificationsPerAction)) | \(top(.bodies)) | \(top(.notifications)) |"
    ) | ["| scenario | step | wall ms | wall p95 / max ms | main thread ms | longest stall ms | process CPU ms | body evals | Store notifications | top views | top properties |", "|---|---|---|---|---|---|---|---|---|---|---|"] + . | .[]
  ' "$1"
}

report_frames() {
  jq -s -r '
    def median: sort | .[(length / 2) | floor];
    def round1: (. * 10 | round) / 10;
    map(select(.frameCount or .mainWakeupsPerSecond or .firstWallMs)) | group_by([.scenario, .step]) | map(
      "| \(.[0].scenario) | \(.[0].step) | \(length) | \(map(.mainMedianMs) | median | round1) | \(map(.mainP95Ms // .mainMaxMs) | median | round1) | \(map(.wallMedianMs) | median | round1) | \(map(.wallMaxMs) | median | round1) | \(map(.over8Ms // 0) | median) / \(map(.frameCount // 0) | median) | \(map(.over16Ms // 0) | median) | \(map(.mainWakeupsPerSecond // 0) | median) | \(map(.processWakeupsPerSecond // 0) | median) | \(map(.footprintMB // 0) | median) | \(map(.load1 // 0) | median) |"
    ) | ["| scenario | step | runs | main ms per frame or action, median | main p95 | wall median | wall max | frames over 8.33 ms | over 16.7 ms | main wakeups/s | process wakeups/s | footprint MB | load |", "|---|---|---|---|---|---|---|---|---|---|---|---|---|"] + . | .[]
  ' "$1"
}

# Budget per sidebar or panel toggle (togglefps) and per sidebar divider sweep (dividersteps): at most 2 dropped frames, no main-thread frame over 16.7 ms, no resize of a shown terminal surface.
toggle_budget() {
  [[ -s "$1" ]] || return 0
  jq -s -r '
    def round1: (. * 10 | round) / 10;
    map(. + {fails: ([if .droppedFrames > 2 then "\(.droppedFrames) dropped" else empty end, if .mainPerTickMax > 16.7 then "\(.mainPerTickMax | round1) ms frame" else empty end, if .surfaceFramesShown > 0 then "\(.surfaceFramesShown) shown-surface resizes" else empty end] | join(", "))})
    | (["| scenario | toggle | direction | dropped frames | main ms per frame, p95 / max | shown-surface resizes | body evals | over budget |", "|---|---|---|---|---|---|---|---|"] + map("| \(.scenario) | \(.toggle) | \(.direction) | \(.droppedFrames) | \(.mainPerTickP95 | round1) / \(.mainPerTickMax | round1) | \(.surfaceFramesShown) | \(.bodyEvals) | \(.fails) |")) | .[]
  ' "$1"
  jq -s -e 'all(.droppedFrames <= 2 and .mainPerTickMax <= 16.7 and .surfaceFramesShown == 0)' "$1" > /dev/null || { echo "toggle budget exceeded" >&2; return 1; }
}

if [[ "${1:-}" == report ]]; then
  report "$2"
  report_frames "$2"
  toggle_budget "$(dirname "$2")/toggles.jsonl" || true
  exit 0
fi

[[ -n "${SKIP_BUILD:-}" ]] || PERF=1 ./build.sh

FIXTURE="-snapshotConversation YES -conversationEnabled YES -reviewEnabled YES -languageServersEnabled NO -codexEnabled YES -antigravityEnabled YES -snapshotConversationHeavy 400 -snapshotBusySidebar YES -snapshotBusySessions 970 -snapshotBusyRepos 20 -snapshotBusyHarnesses YES -snapshotPerf YES -snapshotPerfSetup openTabs -snapshotPerfTabs 10 -snapshotPerfRounds 3 -snapshotConversationWidth 1800 -snapshotConversationHeight 1100"
QUIET="-snapshotConversationStatus idle"
WORKING="-snapshotPerfStreaming 8"
SCENARIOS=(
  "quiet-idle|$QUIET|idle"
  "quiet|$QUIET|launcher,palette,flip,select,recent,sidebar,panel,scroll"
  "quiet-resize|$QUIET|resize3"
  "quiet-wakeups|$QUIET|wakeups"
  "working-wakeups|$WORKING|wakeups"
  "segments|$QUIET|segments"
  "panes|$QUIET|panes"
  "typing|$QUIET|typing"
  "typing-store-echo-delayed|$QUIET -snapshotComposerEchoDelay 5000|typing"
  "working-typing|$WORKING|typing"
  "keylatency|$QUIET|keylatency"
  "working-keylatency|$WORKING|keylatency"
  "working|$WORKING|select,recent,flip,livescroll"
  "working-idle|$WORKING -snapshotPerfIdleSeconds 60|idle60"
  "working-idle-tasks|$WORKING -snapshotBusyLinks YES -snapshotPerfIdleSeconds 60|idle60"
  "toggle-frames|$QUIET|togglefps"
  "divider-steps|$QUIET|dividersteps"
  "divider-drag|$QUIET|dividerdrag"
  "divider-drag-right|$QUIET -sidebarPosition right|dividerdrag"
)

TABS_REPO="$OUT/tabs-repo"
git init -q -b main "$TABS_REPO"
printf 'one\ntwo\n' > "$TABS_REPO/README.md"
printf 'a\n' > "$TABS_REPO/a.txt"
git -C "$TABS_REPO" add -A
git -C "$TABS_REPO" commit -qm base
git -C "$TABS_REPO" remote add origin https://github.com/acme/billing.git
git -C "$TABS_REPO" switch -qc work/export
printf 'three\n' >> "$TABS_REPO/README.md"
git -C "$TABS_REPO" commit -qam second
printf 'four\n' >> "$TABS_REPO/README.md"
printf 'b\n' >> "$TABS_REPO/a.txt"
RENDER="-snapshotConversation YES -conversationEnabled YES -reviewEnabled NO -languageServersEnabled NO -snapshotConversationHeavy 200 -snapshotConversationStress YES -snapshotConversationStatus idle -snapshotConversationWidth 1800 -snapshotConversationHeight 1100 -snapshotPerf YES -snapshotPerfSteps render"
RENDER_SCENARIOS=(
  "render|"
  "render-expanded|-snapshotConversationExpanded YES"
)

DIFF_REPO="$OUT/diff-repo"
git init -q -b main "$DIFF_REPO"
awk 'BEGIN { for (i = 1; i <= 3000; i++) printf "    let total%d = rows[%d].amount * rate // ledger row %d\n", i, i, i }' > "$DIFF_REPO/Ledger.swift"
git -C "$DIFF_REPO" add -A
git -C "$DIFF_REPO" commit -qm base
awk 'BEGIN { for (i = 1; i <= 3000; i++) if (i % 5 == 0) printf "    let total%d = (rows[%d].amount * rate).rounded(scale: 2) // ledger row %d\n", i, i, i; else printf "    let total%d = rows[%d].amount * rate // ledger row %d\n", i, i, i }' > "$DIFF_REPO/Ledger.swift"
REVIEW="-snapshotReview $DIFF_REPO -snapshotReviewFile Ledger.swift -reviewEnabled YES -languageServersEnabled NO -snapshotReviewWidth 1800 -snapshotPerf YES"

wait_for_load() {
  [[ -n "${MAX_LOAD:-}" ]] || return 0
  local waited=0
  until awk -v max="$MAX_LOAD" '{ exit !($(NF-2) + 0 < max) }' <<< "$(uptime)" || (( waited >= 900 )); do
    sleep 15
    waited=$((waited + 15))
  done
}

launch() {
  local name="$1" run="$2"
  shift 2
  wait_for_load
  local home log
  home="$(mktemp -d "$OUT/home.XXXXXX")"
  mkdir -p "$home/.claude"
  log="$OUT/$name-$run.log"
  { uptime; ps -Ao pcpu,comm -r | head -8 || true; } > "$OUT/$name-$run.load"
  # shellcheck disable=SC2086
  env -i PATH=/usr/bin:/bin CFFIXED_USER_HOME="$home" GIT_CEILING_DIRECTORIES="$OUT" "$APP" -snapshot "$OUT/$name-$run.png" "$@" $ARGS > "$log" 2> "$log.stderr" || echo "run $run $name failed, see $log.stderr" >&2
  grep '^perf row ' "$log" | sed 's/^perf row //' | jq -c --arg scenario "$name" --argjson run "$run" '. + {scenario: $scenario, run: $run}' >> "$OUT/rows.jsonl" || true
  grep -E '^perf (toggleframes|dividersteps) [{]' "$log" | sed -E 's/^perf (toggleframes|dividersteps) //' | jq -c --arg scenario "$name" --argjson run "$run" '. + {scenario: $scenario, run: $run}' >> "$OUT/toggles.jsonl" || true
  grep -E '^perf dividerdrag [{]' "$log" | sed -E 's/^perf dividerdrag //' | jq -c --arg scenario "$name" --argjson run "$run" '. + {scenario: $scenario, run: $run}' >> "$OUT/drags.jsonl" || true
}

TABS="-snapshotReview $TABS_REPO -reviewEnabled YES -languageServersEnabled NO -snapshotReviewPullRequest work/export -snapshotReviewIssue YES -snapshotReviewScope pullRequests -snapshotDocumentTabs YES -snapshotTasksFirst YES -groupingMode tasks -conversationEnabled YES -snapshotReviewWidth 2200 -snapshotPerf YES -snapshotPerfRounds 3 -snapshotPerfSteps tabs"

for run in $(seq "$RUNS"); do
  for scenario in "${SCENARIOS[@]}"; do
    IFS='|' read -r name flags steps <<< "$scenario"
    [[ -z "$ONLY" || ",$ONLY," == *",$name,"* ]] || continue
    # shellcheck disable=SC2086
    launch "$name" "$run" $FIXTURE $flags -snapshotPerfSteps "$steps"
  done

  for scenario in "${RENDER_SCENARIOS[@]}"; do
    IFS='|' read -r name flags <<< "$scenario"
    [[ -z "$ONLY" || ",$ONLY," == *",$name,"* ]] || continue
    # shellcheck disable=SC2086
    launch "$name" "$run" $RENDER $flags
  done
  if [[ -z "$ONLY" || ",$ONLY," == *",review-diff,"* ]]; then
    # shellcheck disable=SC2086
    launch review-diff "$run" $REVIEW -snapshotPerfRounds 3 -snapshotPerfSteps diffopen,diffscroll
  fi
  if [[ -z "$ONLY" || ",$ONLY," == *",review-wrapped,"* ]]; then
    # shellcheck disable=SC2086
    launch review-wrapped "$run" $REVIEW -reviewWrapsLines YES -reviewDiffLayout sideBySide -snapshotReviewResize 2100 -snapshotPerfRounds 1 -snapshotPerfSteps togglefps
    for phase in review resized; do
      grep -q "^$phase side by side, .*hunks 600, checked 599, misaligned 0, unchanged pairs misaligned 0, off top(ofRow:) 0:" "$OUT/review-wrapped-$run.log" ||
        { echo "FAIL review-wrapped run $run missing or misaligned $phase diff" >&2; exit 1; }
    done
  fi

  [[ -z "$ONLY" || ",$ONLY," == *",document-tabs,"* ]] || continue
  # shellcheck disable=SC2086
  launch document-tabs "$run" $TABS
done

{ report "$OUT/rows.jsonl"; echo; report_frames "$OUT/rows.jsonl"; echo; toggle_budget "$OUT/toggles.jsonl" || true; } | tee "$OUT/report.md"
echo "rows and logs in $OUT" >&2
if [[ -z "$ONLY" || ",$ONLY," == *",review-wrapped,"* ]]; then
  jq -r 'select(.scenario == "review-wrapped") | "review-wrapped run \(.run) \(.toggle) \(.direction)  \(.ticks) ticks, \(.droppedFrames) dropped, \(.mainTotalMs) ms main"' "$OUT/toggles.jsonl" | tee -a "$OUT/report.md"
  jq -es --argjson runs "$RUNS" '
    map(select(.scenario == "review-wrapped")) | length == 4 * $runs and (unique_by(.run, .toggle, .direction) | length == 4 * $runs)
    and all(.ticks > 0 and (.droppedFrames | type == "number" and . <= 2))
  ' "$OUT/toggles.jsonl" >/dev/null || { echo "FAIL review-wrapped requires four measured toggles per run and at most two dropped frames per toggle" >&2; exit 1; }
fi
if [[ -s "$OUT/drags.jsonl" ]]; then
  jq -r '"\(.scenario) run \(.run) \(.divider) drag  \(.steps) steps over \(.dividerTravel) pt, detail missed \(.detailMisses), content missed \(.contentMisses)"' "$OUT/drags.jsonl" | tee -a "$OUT/report.md"
  jq -se 'all(.steps > 0 and .dividerTravel > 0 and .detailMisses == 0 and .contentMisses == 0 and .collapsed != false and .restored != false)' "$OUT/drags.jsonl" > /dev/null || { echo "FAIL a dragged divider left the detail or the column content behind" >&2; exit 1; }
fi
toggle_budget "$OUT/toggles.jsonl" > /dev/null
