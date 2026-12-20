#!/usr/bin/env bash
# Deletes build output of agent worktrees and removes finished worktrees, never uncommitted work or branches.
#   subagent  SubagentStop hook: cleans the stopping agent's worktree (reads the hook JSON on stdin)
#   sweep     SessionStart hook: removes clean worktrees idle for 6+ hours whose PR merged (detached and agent ones: whose HEAD is on origin/main or another branch),
#             unless a live session sits in them; cleans agent worktrees idle for 6+ hours, stray top-level files, LaunchServices entries of deleted builds, and an oversized CAS
set -u

repo="${CLAUDE_PROJECT_DIR:-$PWD}"
common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)" || exit 0
trees="$(dirname "$common").worktrees"
[[ -d "$trees" ]] || exit 0

cache_root="${BERTH_BUILD_CACHE:-$HOME/Library/Caches/dev.gustaf.berth.build}"
idle_minutes=360
cas_limit_kb="${BERTH_CAS_LIMIT_KB:-$((10 * 1024 * 1024))}"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

clean_tree() {
  local tree="$1"
  [[ ! -L "$tree" && -e "$tree/.git" ]] || return 0
  local attempt
  for attempt in 1 2 3; do
    rm -rf -- "$tree/.build" "$tree"/.build-* "$tree/dist" "$tree/Berth.xcodeproj" "$tree/Packages/BerthCore/.build" 2>/dev/null && return 0
    sleep 1
  done
}

finished() {
  local tree="$1" merged="$2" branch
  branch="$(git -C "$tree" symbolic-ref --quiet --short HEAD)"
  [[ -n "$branch" ]] && grep -qxF -- "$branch" <<<"$merged" && return 0
  [[ -z "$branch" || "$(basename "$tree")" == agent-* ]] || return 1
  git -C "$tree" merge-base --is-ancestor HEAD origin/main 2>/dev/null && return 0
  git -C "$tree" for-each-ref --contains HEAD --format='%(refname:short)' refs/heads | grep -qvxF -- "$branch"
}

remove_finished_trees() {
  local merged live tree gitdir status
  merged="$(cd "$repo" && gh pr list --state merged --limit 2000 --json headRefName --jq '.[].headRefName')" || return 0
  live="$(jq -r '.cwd // empty | . + "/"' "$HOME"/.claude/sessions/*.json 2>/dev/null)"

  for tree in "$trees"/*; do
    [[ ! -L "$tree" && -f "$tree/.git" ]] || continue
    gitdir="$(git -C "$tree" rev-parse --absolute-git-dir 2>/dev/null)" || continue
    [[ ! -e "$gitdir/locked" ]] || continue
    [[ -z "$(find "$tree" "$gitdir" -mmin -$idle_minutes -print -quit 2>/dev/null)" ]] || continue
    [[ $'\n'"$live" != *$'\n'"$tree/"* ]] || continue
    status="$(git -C "$tree" --no-optional-locks status --porcelain 2>/dev/null)" || continue
    [[ -z "$status" ]] || continue
    finished "$tree" "$merged" && git -C "$repo" worktree remove "$tree"
  done

  git -C "$repo" worktree prune
}

sweep() {
  local tree name
  remove_finished_trees

  for tree in "$trees"/agent-*; do
    name="$(basename "$tree")"
    [[ -z "$(find "$tree" "$common/worktrees/$name" -mmin -$idle_minutes -print -quit 2>/dev/null)" ]] && clean_tree "$tree"
  done

  find "$trees" -maxdepth 1 \( -type f -o -name 'drive-home-*' \) -mmin +$idle_minutes -exec rm -rf {} +

  "$lsregister" -dump | sed -nE "s|^path: +($trees/.*\.app) \(0x[0-9a-f]+\)$|\1|p" | while IFS= read -r app; do
    [[ -e "$app" ]] || "$lsregister" -u "$app"
  done

  [[ -d "$cache_root/CAS" ]] || return 0
  pgrep -x xcodebuild >/dev/null && return 0
  (( $(du -sk "$cache_root/CAS" | cut -f1) > cas_limit_kb )) && rm -rf "$cache_root/CAS"
  return 0
}

if [[ "${1:-}" == subagent ]]; then
  agent_id="$(jq -r '.agent_id // empty')"
  [[ "$agent_id" =~ ^[A-Za-z0-9]+$ ]] && clean_tree "$trees/agent-$agent_id"
  exit 0
fi

if [[ "${1:-}" == sweep ]]; then
  lock="$trees/.sweep.lock"
  if ! mkdir "$lock" 2>/dev/null; then
    [[ -n "$(find "$lock" -maxdepth 0 -mmin +30)" ]] || exit 0
    rm -rf "$lock"
    mkdir "$lock" 2>/dev/null || exit 0
  fi
  { sweep; rmdir "$lock"; } </dev/null >/dev/null 2>&1 &
  disown
  exit 0
fi

echo "usage: $0 subagent|sweep" >&2
exit 1
