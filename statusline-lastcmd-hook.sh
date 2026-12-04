#!/usr/bin/env bash
# statusline 3
# UserPromptSubmit hook: records the exact local time the user submitted a
# prompt, per session. The status line's purple time segment shows this value
# (time of the LAST command, frozen until the next one) instead of a live clock.
# Prints nothing to stdout: UserPromptSubmit stdout would be injected as context.
#
# UserPromptSubmit fires for EVERY prompt Claude Code submits, not only for the
# ones the user types: background-task notifications, subagent hand-backs,
# scheduled wake-ups and other system prompts go through it too, and the hook
# input does not say who sent the prompt. The transcript does: the prompt's
# record (first line carrying its promptId) has "origin":{"kind":"human"} only
# for prompts written by the user. When the transcript cannot tell, prompts
# that open with a known machine-made tag are skipped.

input=$(cat)
now=$(date +%H:%M:%S)   # the submit time, whatever the checks below take

re='"session_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
[[ $input =~ $re ]] || exit 0
sid=${BASH_REMATCH[1]}
[ -n "$sid" ] || exit 0

# A key quoted inside the prompt text is JSON-escaped (\"agent_id\"), so these
# patterns only ever match the real top-level keys.

# prompt of a subagent (carries agent_id): never the user's
re='"agent_id"[[:space:]]*:[[:space:]]*"[^"]'
[[ $input =~ $re ]] && exit 0

# origin.kind of the prompt's transcript record. The hook is async, so waiting
# for the record (normally already there) delays nobody: up to ~3 s.
origin=""
pid=""; tp=""
re='"prompt_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
[[ $input =~ $re ]] && pid=${BASH_REMATCH[1]}
re='"transcript_path"[[:space:]]*:[[:space:]]*"([^"]*)"'
[[ $input =~ $re ]] && tp=$(printf '%s' "${BASH_REMATCH[1]}" | sed 's/\\\\/\\/g')
if [ -n "$pid" ] && [ -n "$tp" ] && [ -f "$tp" ]; then
  re='"origin"[[:space:]]*:[[:space:]]*[{][[:space:]]*"kind"[[:space:]]*:[[:space:]]*"([^"]*)"'
  tries=0
  while [ "$tries" -lt 15 ]; do
    line=$(grep -m1 -F "\"promptId\":\"$pid\"" "$tp" 2>/dev/null)
    if [ -n "$line" ]; then
      [[ $line =~ $re ]] && origin=${BASH_REMATCH[1]}
      break
    fi
    sleep 0.2
    tries=$((tries + 1))
  done
fi

case $origin in
  human) ;;   # written by the user (typed or queued): record it
  "")         # transcript silent: skip prompts opening with a machine-made tag
    re='"prompt"[[:space:]]*:[[:space:]]*"(\\[nrt]|[[:space:]])*<(task-notification|agent-message)[[:space:]>]'
    [[ $input =~ $re ]] && exit 0
    ;;
  *) exit 0 ;;   # task-notification, peer, scheduled, system, ...
esac

STATE_DIR="${HOME:-$USERPROFILE}/.claude/statusline-state"
mkdir -p "$STATE_DIR" 2>/dev/null

printf '%s\n' "$now" > "$STATE_DIR/$sid.lastcmd" 2>/dev/null
exit 0
