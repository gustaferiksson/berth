#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

RUNS="${RUNS:-3}"
OUT="${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/berth-perf.XXXXXX")}"
APP="${APP:-$PWD/.build-perf/Build/Products/Release/Berth.app/Contents/MacOS/Berth}"
ONLY="${ONLY:-}"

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

if [[ "${1:-}" == report ]]; then
  report "$2"
  exit 0
fi

[[ -n "${SKIP_BUILD:-}" ]] || PERF=1 ./build.sh

FIXTURE="-snapshotConversation YES -conversationEnabled YES -reviewEnabled YES -languageServersEnabled NO -codexEnabled YES -antigravityEnabled YES -snapshotConversationHeavy 400 -snapshotBusySidebar YES -snapshotBusySessions 970 -snapshotBusyRepos 20 -snapshotBusyHarnesses YES -snapshotPerf YES -snapshotPerfSetup openTabs -snapshotPerfTabs 10 -snapshotPerfRounds 3 -snapshotConversationWidth 1800 -snapshotConversationHeight 1100"
QUIET="-snapshotConversationStatus idle"
WORKING="-snapshotPerfStreaming 8"
SCENARIOS=(
  "quiet-idle|$QUIET|idle"
  "quiet|$QUIET|launcher,flip,select,recent,sidebar,panel,scroll"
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
TABS="-snapshotReview $TABS_REPO -reviewEnabled YES -languageServersEnabled NO -snapshotReviewPullRequest work/export -snapshotReviewIssue YES -snapshotReviewScope pullRequests -snapshotDocumentTabs YES -snapshotTasksFirst YES -groupingMode tasks -conversationEnabled YES -snapshotReviewWidth 2200 -snapshotPerf YES -snapshotPerfRounds 3 -snapshotPerfSteps tabs"

for run in $(seq "$RUNS"); do
  for scenario in "${SCENARIOS[@]}"; do
    IFS='|' read -r name flags steps <<< "$scenario"
    [[ -z "$ONLY" || ",$ONLY," == *",$name,"* ]] || continue
    home="$(mktemp -d "$OUT/home.XXXXXX")"
    mkdir -p "$home/.claude"
    log="$OUT/$name-$run.log"
    # shellcheck disable=SC2086
    env -i PATH=/usr/bin:/bin CFFIXED_USER_HOME="$home" "$APP" -snapshot "$OUT/$name-$run.png" $FIXTURE $flags -snapshotPerfSteps "$steps" > "$log" 2>&1 || echo "run $run $name failed, see $log" >&2
    grep '^perf row ' "$log" | sed 's/^perf row //' | jq -c --arg scenario "$name" --argjson run "$run" '. + {scenario: $scenario, run: $run}' >> "$OUT/rows.jsonl" || true
  done

  [[ -z "$ONLY" || ",$ONLY," == *",document-tabs,"* ]] || continue
  home="$(mktemp -d "$OUT/home.XXXXXX")"
  mkdir -p "$home/.claude"
  log="$OUT/document-tabs-$run.log"
  # shellcheck disable=SC2086
  env -i PATH=/usr/bin:/bin CFFIXED_USER_HOME="$home" "$APP" -snapshot "$OUT/document-tabs-$run.png" $TABS > "$log" 2>&1 || echo "run $run document-tabs failed, see $log" >&2
  grep '^perf row ' "$log" | sed 's/^perf row //' | jq -c --arg scenario document-tabs --argjson run "$run" '. + {scenario: $scenario, run: $run}' >> "$OUT/rows.jsonl" || true
done

report "$OUT/rows.jsonl" | tee "$OUT/report.md"
echo "rows and logs in $OUT" >&2
