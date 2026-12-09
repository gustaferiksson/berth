agent=$1; claude=$2; codex=$3; agy=$4; fixture=$5
now_iso() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }
now_ms() { echo $(( $(date +%s) * 1000 )); }
uuid() { uuidgen | tr 'A-Z' 'a-z'; }
reply() { printf 'Fixture %s reply to: %s' "$agent" "$1"; }
delay() { case "$1" in *SLOW*) echo 6;; *) echo 2;; esac; }
started=$(( $(now_ms) + 2000 ))
sid=$(uuid)

if [ "$agent" = claude ]; then
  sid=$BERTH_SESSION_ID
  slug=$(printf '%s' "$PWD" | sed 's/[^A-Za-z0-9]/-/g')
  mkdir -p "$claude/sessions" "$claude/projects/$slug"
  tx="$claude/projects/$slug/$sid.jsonl"
  status() { printf '{"pid":%s,"sessionId":"%s","cwd":"%s","status":"%s","statusUpdatedAt":%s,"startedAt":%s%s}' "$$" "$sid" "$PWD" "$1" "$(now_ms)" "$started" "$2" > "$claude/sessions/.tmp$$"; mv "$claude/sessions/.tmp$$" "$claude/sessions/$$.json"; }
  record() { printf '{"type":"%s","uuid":"%s","timestamp":"%s","cwd":"%s","sessionId":"%s","message":%s}\n' "$1" "$(uuid)" "$(now_iso)" "$PWD" "$sid" "$2" >> "$tx"; }
  status idle
  turn() {
    status busy
    record user "{\"role\":\"user\",\"content\":\"$1\"}"
    case "$1" in *ASK*)
      record assistant '{"id":"msg_ask","role":"assistant","content":[{"type":"tool_use","id":"toolu_ask","name":"Bash","input":{"command":"ls","description":"List files"}}]}'
      status waiting ',"waitingFor":"permission prompt"'
      while [ ! -e "$fixture/approve" ]; do sleep 0.2; done
      record user '{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_ask","content":"ok"}]}'
      status busy;;
    esac
    sleep "$(delay "$1")"
    record assistant "{\"id\":\"msg_$(uuid)\",\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"$(reply "$1")\"}]}"
    status idle
  }
elif [ "$agent" = codex ]; then
  mkdir -p "$codex/sessions/2026/12/09"
  f="$codex/sessions/2026/12/09/rollout-2026-12-09T10-00-00-$sid.jsonl"
  rec() { printf '{"timestamp":"%s","type":"%s","payload":%s}\n' "$(now_iso)" "$1" "$2" >> "$f"; }
  title() { printf '\033]0;%s\007' "$1"; }
  rec session_meta "{\"id\":\"$sid\",\"cwd\":\"$PWD\",\"timestamp\":\"$(date -u -v+2S +%Y-%m-%dT%H:%M:%S.000Z)\",\"originator\":\"codex-tui\",\"thread_source\":\"user\"}"
  rec turn_context "{\"cwd\":\"$PWD\",\"model\":\"gpt-test\"}"
  title Ready
  turn() {
    title Working
    rec event_msg '{"type":"task_started"}'
    rec event_msg "{\"type\":\"user_message\",\"message\":\"$1\"}"
    sleep "$(delay "$1")"
    rec event_msg "{\"type\":\"agent_message\",\"phase\":\"final\",\"message\":\"$(reply "$1")\"}"
    rec event_msg '{"type":"task_complete"}'
    title Ready
  }
else
  logs="$agy/brain/$sid/.system_generated/logs"
  mkdir -p "$logs" "$agy/conversations"
  : > "$agy/conversations/$sid.db"
  step=0
  turn() {
    printf '{"display":"%s","timestamp":%s,"workspace":"%s","conversationId":"%s"}\n' "$1" "$started" "$PWD" "$sid" >> "$agy/history.jsonl"
    printf '{"step_index":%s,"type":"USER_INPUT","content":"<USER_REQUEST>\\n%s\\n</USER_REQUEST>"}\n' "$step" "$1" >> "$logs/transcript_full.jsonl"
    step=$((step + 1))
    sleep "$(delay "$1")"
    printf '{"step_index":%s,"type":"PLANNER_RESPONSE","status":"DONE","content":"%s"}\n' "$step" "$(reply "$1")" >> "$logs/transcript_full.jsonl"
    step=$((step + 1))
  }
  [ -n "$BERTH_PROMPT" ] && turn "$BERTH_PROMPT"
fi
while IFS= read -r line; do [ -n "$line" ] && turn "$line"; done
