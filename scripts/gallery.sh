#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:?usage: scripts/gallery.sh <output folder>}"
JOBS="${JOBS:-6}"
TIMEOUT="${TIMEOUT:-120}"
WIDTH=1200
NARROW=900
HEIGHT=750
APP="$PWD/.build/Build/Products/Debug/Berth.app/Contents/MacOS/Berth"

[[ -n "${SKIP_BUILD:-}" ]] || CONFIGURATION=Debug ./build.sh

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
rm -rf "$OUT/raw" "$OUT/logs"
mkdir -p "$OUT/raw" "$OUT/logs"
FIX="$(mktemp -d /private/tmp/berth-gallery.XXXXXX)"
trap 'rm -rf "$FIX"' EXIT

REPO="$FIX/billing"
git init -q -b main "$REPO"
printf 'one\ntwo\nthree\nfour\nfive\nsix\n' > "$REPO/README.md"
for n in $(seq -w 1 11); do printf 'entry %s\n' "$n" > "$REPO/ledger-$n.txt"; done
git -C "$REPO" add -A
git -C "$REPO" commit -qm base
git -C "$REPO" remote add origin https://github.com/acme/billing.git
git -C "$REPO" switch -qc work/export
printf 'seven\n' >> "$REPO/README.md"
git -C "$REPO" commit -qam "Add the export step"
printf 'eight\n' >> "$REPO/README.md"
for n in $(seq -w 1 11); do printf 'adjusted %s\n' "$n" >> "$REPO/ledger-$n.txt"; done
magick -size 96x64 xc:'#3d6db5' "$FIX/diagram.png"
LONG_DRAFT="$(for n in $(seq 40); do printf 'Line %s of a long draft that keeps going\n' "$n"; done)"
TWELVE="README.md$(for n in $(seq -w 1 11); do printf '|ledger-%s.txt' "$n"; done)"

COMMON="-AppleInterfaceStyle Dark -languageServersEnabled NO -snapshotAudit YES -sidebarPosition left -reviewTerminalBelow NO ${ARGS:-}"
CONV="-snapshotConversation YES -conversationEnabled YES -reviewEnabled NO"
TASKS="-snapshotTasksFirst YES -groupingMode tasks -conversationEnabled YES -conversationDefaultView conversation"
REVIEW="-snapshotReview $REPO -reviewEnabled YES"
PROJECTS="-snapshotConversation YES -snapshotConversationStatus idle $TASKS -reviewEnabled YES -localProjectsEnabled YES -snapshotSegment projects"
PR="-snapshotReviewPullRequest work/export -snapshotReviewIssue YES -snapshotReviewScope pullRequests"

NAMES=() TILES=() RESPONDERS=() WIDTHS=() FLAGS=() DRIVES=()
screen() {
  NAMES+=("$1") TILES+=("$2") RESPONDERS+=("$3") WIDTHS+=("$4") FLAGS+=("$5") DRIVES+=("${6:-}")
}
screen composer-empty .conversation.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus idle" "createpr|focusprobe:create-pull-request|focusterminal|focusprobe:hidden-terminal"
screen composer-long-draft .gallery.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus idle" "paste:$LONG_DRAFT|composerscroll:0|composerprobe:long|snap:gallery"
screen composer-attachment .gallery.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus idle" "type:Compare the export with |dropfile:$FIX/diagram.png|composerprobe:attachment|snap:gallery"
screen composer-shell .conversation.png ComposerTextView $WIDTH "$CONV -snapshotConversationShellCompletions YES"
screen composer-marked .gallery.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus idle" "type:Rename the ledger to |mark:にほんご|composerprobe:marked|snap:gallery"
screen conversation-working .conversation.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus busy" "blankprobe:working"
screen conversation-approval .gallery.png "" $WIDTH "$CONV -snapshotConversationStatus idle -snapshotConversationPending bash" "type:Then rerun the export tests|focusterminal|status:waiting/permission prompt|wait:1500|focusprobe:approval|snap:gallery"
screen conversation-questions .conversation.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus waiting -snapshotConversationPending questions" "toggleview|focusprobe:questions-after-terminal"
screen conversation-plan .gallery.png "" $WIDTH "$CONV -snapshotConversationStatus busy -snapshotConversationPending plan" "type:Keep the CSV header order|focusterminal|status:waiting/permission prompt|wait:1500|focusprobe:plan|snap:gallery"
screen conversation-slash .conversation.png ComposerTextView $WIDTH "$CONV -snapshotConversationSlashCommands YES"
screen conversation-codex .conversation.png ComposerTextView $WIDTH "$CONV -codexEnabled YES -snapshotConversationAgent codex -snapshotConversationStatus idle"
screen conversation-delegates .conversation.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus idle -groupingMode tasks -snapshotConversationDelegates YES"
screen conversation-tool-images .conversation.png ComposerTextView $WIDTH "$CONV -snapshotConversationStatus idle -snapshotConversationToolImages YES"
screen conversation-narrow .conversation.png ComposerTextView $NARROW "$CONV -snapshotConversationStatus idle"
screen sessions-task "" ComposerTextView $WIDTH "$TASKS -reviewEnabled NO"
screen sessions-busy "" VisibleDropTerminalView $WIDTH "-snapshotBusySidebar YES -snapshotSelectSession busy-web-needs"
screen terminals "" "" $WIDTH "$TASKS -reviewEnabled NO -snapshotSegment terminals"
screen projects .conversation.png ComposerTextView $WIDTH "$PROJECTS -snapshotProjectQuestion YES"
screen project-light .conversation.png ComposerTextView $WIDTH "$PROJECTS -AppleInterfaceStyle Light"
screen project-changes .conversation.png ComposerTextView $WIDTH "$PROJECTS -snapshotProjectEmpty YES -showsReviewPanel YES"
screen project-other-mac "" "" $WIDTH "$TASKS -reviewEnabled YES -localProjectsEnabled YES -snapshotSegment projects -snapshotMachineProject open"
screen project-new "" LauncherQueryTextField $WIDTH "$TASKS -reviewEnabled NO -codexEnabled YES -localProjectsEnabled YES -snapshotSegment projects -snapshotNewProject repos"
screen session-move "" "" 440 "$TASKS -reviewEnabled NO -snapshotMoveSession YES"
screen issues "" "" $WIDTH "$TASKS -reviewEnabled NO -snapshotSegment issues -snapshotSegmentOpen YES -snapshotSegmentBackdrop YES"
screen prs "" "" $WIDTH "$TASKS -reviewEnabled NO -snapshotSegment prs -snapshotSegmentOpen YES -snapshotSegmentBackdrop YES"
screen pr-page "" VisibleDropTerminalView $WIDTH "$REVIEW $PR -snapshotReviewPullRequestDetails YES"
screen review-changes "" VisibleDropTerminalView $WIDTH "$REVIEW"
screen review-pull-requests "" VisibleDropTerminalView $WIDTH "$REVIEW $PR"
screen review-overview .stack.png "" $WIDTH "-snapshotTasksReview YES -snapshotTasksReviewLinkedRepos YES -snapshotReviewSections three -reviewEnabled YES"
screen review-tabs-6 .tabs.png "" $WIDTH "$REVIEW $PR $TASKS -snapshotDocumentTabs YES"
screen review-tabs-12 .open.png VisibleDropTerminalView $WIDTH "$REVIEW -snapshotDocumentTabsOpen $TWELVE"
screen launcher "" LauncherQueryTextField $WIDTH "$TASKS -reviewEnabled NO -snapshotLauncher billing"
screen launcher-cmd-n .conversation.png "" $WIDTH "$CONV -snapshotLauncherFocus YES"
screen palette "" "" $WIDTH "-snapshotPalette review"
screen usage "" "" $WIDTH "$TASKS -reviewEnabled NO -showsPlanUsage YES -snapshotPlanUsage YES -codexEnabled YES -snapshotCodexUsage YES -antigravityEnabled YES -snapshotAntigravityUsage YES"
screen terminal-shell "" VisibleDropTerminalView $WIDTH "-snapshotShell YES"
screen separate-window .both.png "" $WIDTH "$CONV -snapshotConversationStatus idle -snapshotSeparateWindow YES"
screen settings-general "" "" $WIDTH "-settingsTab general"

run() {
  local i=$1 name="${NAMES[$1]}" width="${WIDTHS[$1]}" home tmp
  home="$(mktemp -d "$FIX/home.XXXXXX")"
  tmp="$(mktemp -d "$FIX/tmp.XXXXXX")"
  mkdir -p "$home/.claude"
  local output=(-snapshot "$OUT/raw/$name.png")
  [[ "$name" == settings-* ]] && output=(-settingsSnapshot "$OUT/raw/$name.png")
  local extra=()
  [[ -n "${DRIVES[$i]}" ]] && extra+=(-snapshotConversationDrive "${DRIVES[$i]}")
  [[ -n "${RESPONDERS[$i]}" ]] && extra+=(-snapshotExpectResponder "${RESPONDERS[$i]}")
  local start=$SECONDS status=0
  # shellcheck disable=SC2086
  env -i PATH=/usr/bin:/bin CFFIXED_USER_HOME="$home" CODEX_HOME="$home/.codex" TMPDIR="$tmp/" /usr/bin/perl -e 'alarm shift; exec @ARGV' "$TIMEOUT" "$APP" "${output[@]}" $COMMON \
    -snapshotWindowWidth "$width" -snapshotWindowHeight $HEIGHT -snapshotConversationWidth "$width" -snapshotConversationHeight $HEIGHT \
    ${FLAGS[$i]} ${extra[@]+"${extra[@]}"} > "$OUT/logs/$name.log" 2>&1 || status=$?
  echo "gallery exit $status in $((SECONDS - start)) s" >> "$OUT/logs/$name.log"
}

STARTED=$SECONDS
for i in "${!NAMES[@]}"; do
  while (( $(jobs -rp | wc -l) >= JOBS )); do sleep 0.2; done
  run "$i" &
done
wait

FAILED=0
SHEET=()
for i in "${!NAMES[@]}"; do
  name="${NAMES[$i]}" log="$OUT/logs/${NAMES[$i]}.log" tile="$OUT/raw/${NAMES[$i]}.png${TILES[$i]}"
  reasons="$(grep -wE 'FAIL' "$log" | head -5 || true)"
  reasons+=$'\n'"$(grep -E 'Unable to simultaneously satisfy constraints|ambiguous layout' "$log" | head -2 || true)"
  grep -q '^gallery exit 0 ' "$log" || reasons+=$'\n'"$(tail -1 "$log")"
  if [[ -f "$tile" ]]; then
    cp "$tile" "$OUT/$name.png"
    shown="$(sips -g pixelWidth "$tile" | awk '/pixelWidth/ { print $2 }')"
    scale="$(grep -m1 -oE 'capture scale [0-9.]+' "$log" | awk '{ print $3 }' || true)"
    [[ "$name" == settings-* ]] || awk -v px="$shown" -v scale="${scale:-0}" -v pt="${WIDTHS[$i]}" 'BEGIN { exit !(scale > 0 && px / scale > pt - 1 && px / scale < pt + 1) }' || reasons+=$'\n'"tile is $shown px at capture scale ${scale:-unknown}, expected ${WIDTHS[$i]} pt"
  else
    magick -size 2400x1500 xc:'#3a1c1c' "$OUT/$name.png"
    reasons+=$'\n'"no tile at $tile"
  fi
  reasons="$(sed '/^$/d' <<< "$reasons")"
  if [[ -n "$reasons" ]]; then
    FAILED=1
    echo "FAIL $name"
    sed 's/^/  /' <<< "$reasons"
    SHEET+=(-label "FAIL $name" "$OUT/$name.png")
  else
    echo "PASS $name"
    SHEET+=(-label "$name" "$OUT/$name.png")
  fi
done

montage -font /System/Library/Fonts/Helvetica.ttc -background '#1b1b1d' -fill '#e6e6e6' -pointsize 26 -tile 5x -geometry 720x460+16+16 "${SHEET[@]}" "$OUT/contact-sheet.png"
echo "contact sheet $OUT/contact-sheet.png, ${#NAMES[@]} screens in $((SECONDS - STARTED)) s, logs in $OUT/logs" >&2
exit "$FAILED"
