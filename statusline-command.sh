#!/usr/bin/env bash
# statusline 1
# Claude Code status line: model [effort] | tok:N ctx:% | 5h/7d rate limits + resets | last-command time
# (+ update notifications: "v<N> installed" for 30 s after an update, "↑v<N>" when one is available)
# One file for every OS: Git Bash on Windows (statusLine commands on Windows are
# executed via Git Bash), bash on Linux and macOS.
#
# Single-pass awk variant: renders byte-for-byte the same output as the original
# grep/sed/awk pipeline version, but parses the JSON payload in ONE awk process
# instead of ~30 external commands. Each MSYS process costs ~12-16 ms on Windows,
# so the pipeline version needs ~830 ms per render while this one needs ~60 ms.
# No jq anywhere: jq is not bundled with Git for Windows.
#
# Portability: the awk program is plain POSIX awk, so it runs on gawk (Git for
# Windows), mawk (Debian/Ubuntu/Mint) and the BWK awk shipped with macOS alike.
# The clock work for the reset times is done by bash instead, because BWK awk
# has no systime()/strftime(). The bash side is bash 3.2 compatible (macOS
# /bin/bash) and needs no external process on bash >= 5.

# mawk formats numbers with the locale's decimal separator: pin it, or an
# Italian locale renders "10.8k" as "10,8k". Harmless for gawk and BWK awk.
export LC_NUMERIC=C

STATE_DIR="${HOME:-$USERPROFILE}/.claude/statusline-state"
[ -d "$STATE_DIR" ] || mkdir -p "$STATE_DIR" 2>/dev/null
find "$STATE_DIR" -type f -mtime +2 -delete 2>/dev/null

# Whole payload into $input with a builtin (no cat process). read returns 1 at
# end of input, which is expected here.
IFS= read -r -d '' input

# ---- reset times of the rate-limit windows ---------------------------------
# rate_limits.<window>.resets_at is an epoch in seconds. It is looked up inside
# the window's block only ([^}]*): other objects of the payload (e.g.
# prompt_cache) carry their own *_at epoch keys.
reset_5h=""
reset_7d=""
now=${EPOCHSECONDS:-$(date +%s)}   # EPOCHSECONDS: bash >= 5.0

# fmt_epoch VAR FORMAT EPOCH: local-time strftime of EPOCH into variable VAR.
# printf builtin on bash >= 4.2 (no process); on bash 3.2 (macOS /bin/bash)
# GNU date, else BSD date (printf -v itself exists since bash 3.1).
if [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 2 ]; }; then
  fmt_epoch() { printf -v "$1" "%($2)T" "$3"; }
else
  fmt_epoch() {
    local out
    out=$(date -d "@$3" "+$2" 2>/dev/null || date -r "$3" "+$2" 2>/dev/null)
    printf -v "$1" '%s' "$out"
  }
fi

# fmt_left VAR SECONDS: countdown of SECONDS rounded up to the minute into
# variable VAR: "2h07m", or just "45m" under an hour; "0m" once passed
fmt_left() {
  local mins=0
  if [ "$2" -gt 0 ]; then mins=$(( ($2 + 59) / 60 )); fi
  if [ "$mins" -ge 60 ]; then
    printf -v "$1" '%dh%02dm' $(( mins / 60 )) $(( mins % 60 ))
  else
    printf -v "$1" '%dm' "$mins"
  fi
}

# 5h: always the countdown
re='"five_hour"[[:space:]]*:[[:space:]]*[{][^}]*"resets_at"[[:space:]]*:[[:space:]]*([1-9][0-9]*)'
if [[ $input =~ $re ]]; then
  reset_at=${BASH_REMATCH[1]}
  fmt_left reset_5h $(( reset_at - now ))
fi

# 7d: 24 hours or less to the reset (or already passed): the same countdown
# as 5h, "23h59m". Further away: local "reset DD/MM HH:MM" of the reset, or
# "reset tomorrow HH:MM" when it falls on the next local calendar day ("reset
# today HH:MM" only on a 25h DST day, the one day a reset more than 24 hours
# away can still fall on the current calendar day).
re='"seven_day"[[:space:]]*:[[:space:]]*[{][^}]*"resets_at"[[:space:]]*:[[:space:]]*([1-9][0-9]*)'
if [[ $input =~ $re ]]; then
  reset_at=${BASH_REMATCH[1]}
  left=$(( reset_at - now ))
  if [ "$left" -le 86400 ]; then
    fmt_left reset_7d "$left"
  else
    fmt_epoch reset_s '%Y%m%d %d/%m %H:%M' "$reset_at"   # "20261126 26/11 20:00"
    fmt_epoch now_s   '%Y%m%d %H%M%S' "$now"             # "20261126 143005"
    today=${now_s%% *}
    clock=${now_s#* }
    # Tomorrow's date is read at about noon today (local midnight + 12h, give
    # or take the hour of a DST change): "now + 24h" would stay on today or
    # skip a day across a 25h or 23h DST day. 10#: "08"/"09" are not octal.
    noon=$(( now - 10#${clock:0:2} * 3600 - 10#${clock:2:2} * 60 - 10#${clock:4:2} + 43200 ))
    fmt_epoch tomorrow '%Y%m%d' $(( noon + 86400 ))
    reset_day=${reset_s%% *}
    reset_7d="reset ${reset_s#* }"                      # "reset 26/11 20:00"
    if   [ "$reset_day" = "$today" ];    then reset_7d="reset today ${reset_s##* }"
    elif [ "$reset_day" = "$tomorrow" ]; then reset_7d="reset tomorrow ${reset_s##* }"
    fi
  fi
fi

exec awk -v state_dir="$STATE_DIR" -v reset_5h="$reset_5h" -v reset_7d="$reset_7d" -v now="$now" '
# ---- helpers ---------------------------------------------------------------

# purely numeric (int or float)? empty and null are not numeric, and neither is
# anything containing a character outside [0-9.] (so negatives are rejected too)
function is_num(v) {
  if (v == "" || v == "null") return 0
  if (v ~ /[^0-9.]/) return 0
  return 1
}

# first "key": "value" occurrence -> raw string value
function jstring(key,   re, s) {
  re = "\"" key "\"[[:space:]]*:[[:space:]]*\"[^\"]*\""
  if (!match(src, re)) return ""
  s = substr(src, RSTART, RLENGTH)
  sub(/^"[^"]*"[[:space:]]*:[[:space:]]*"/, "", s)
  sub(/"$/, "", s)
  return s
}

# first "key": <number|null> occurrence -> raw token
function jnumber(key,   re, s) {
  re = "\"" key "\"[[:space:]]*:[[:space:]]*(-?[0-9]+(\\.[0-9]+)?|null)"
  if (!match(src, re)) return ""
  s = substr(src, RSTART, RLENGTH)
  sub(/^"[^"]*"[[:space:]]*:[[:space:]]*/, "", s)
  return s
}

# "<block>": { "used_percentage": <n> } -> the used_percentage of that block
function rl_pct(block,   re, s) {
  re = "\"" block "\"[[:space:]]*:[[:space:]]*\\{[[:space:]]*\"used_percentage\"[[:space:]]*:[[:space:]]*(-?[0-9]+(\\.[0-9]+)?|null)"
  if (!match(src, re)) return ""
  s = substr(src, RSTART, RLENGTH)
  sub(/^.*"used_percentage"[[:space:]]*:[[:space:]]*/, "", s)
  return s
}

# collapse doubled backslashes (JSON-escaped Windows paths) into single ones
function unescape_backslashes(s,   out, i, c) {
  out = ""
  i = 1
  while (i <= length(s)) {
    c = substr(s, i, 1)
    if (c == "\\" && substr(s, i + 1, 1) == "\\") { out = out "\\"; i += 2 }
    else { out = out c; i += 1 }
  }
  return out
}

function humanize_tok(n) {
  if (n >= 1000000) return sprintf("%.1fM", n / 1000000)
  else if (n >= 1000) return sprintf("%.1fk", n / 1000)
  else return sprintf("%d", n)
}

# red_at: percentage from which the value turns red (one threshold for the
# context window, one for the rate limits); yellow always starts at 50
function color_for_pct(p, red_at) {
  if (!is_num(p)) return NEUTRAL
  if (p + 0 >= red_at) return PCT_RED
  else if (p + 0 >= 50) return PCT_YELLOW
  else return PCT_GREEN
}

# ---- collect the payload ---------------------------------------------------

{ if (NR == 1) src = $0; else src = src "\n" $0 }

END {
  # ---- colors -------------------------------------------------------------
  # Bright variants only (9x codes) and no dim (SGR 2) codes: this status line
  # must stay readable both on a plain black console AND on classic PowerShell
  # dark-blue background, where dark/standard blue and dim colors wash out.
  ESC         = sprintf("%c", 27)
  RESET       = ESC "[0m"
  NEUTRAL     = ""
  MODEL_COLOR = ESC "[96m"
  TOK_COLOR   = ESC "[97m"
  TIME_COLOR  = ESC "[95m"
  PCT_GREEN   = ESC "[92m"
  PCT_YELLOW  = ESC "[93m"
  PCT_RED     = ESC "[91m"

  # ---- color thresholds (red from N%; yellow from 50%) --------------------
  CTX_RED_AT  = 75
  RL_RED_AT   = 75

  # ---- segment 1: model name (+ effort level) ----------------------------
  model = jstring("display_name")

  # Scoped to the "effort" object (brace-scoped, like rl_pct) rather than a
  # bare lookup on "level", which would be too collision-prone.
  effort_level = ""
  re = "\"effort\"[[:space:]]*:[[:space:]]*\\{[[:space:]]*\"level\"[[:space:]]*:[[:space:]]*\"[a-z]+\""
  if (match(src, re)) {
    s = substr(src, RSTART, RLENGTH)
    sub(/^.*"level"[[:space:]]*:[[:space:]]*"/, "", s)
    sub(/"$/, "", s)
    effort_level = s
  }

  # ---- segment 2: context window usage -----------------------------------
  # context_window.used_percentage is disambiguated from the rate_limits
  # used_percentage fields by its unique sibling key "remaining_percentage".
  ctx_pct = ""
  re = "\"used_percentage\"[[:space:]]*:[[:space:]]*(-?[0-9]+(\\.[0-9]+)?|null)[[:space:]]*,[[:space:]]*\"remaining_percentage\""
  if (match(src, re)) {
    s = substr(src, RSTART, RLENGTH)
    sub(/^"used_percentage"[[:space:]]*:[[:space:]]*/, "", s)
    sub(/[[:space:]]*,.*$/, "", s)
    ctx_pct = s
  }

  # ---- segment 3: tokens used this session -------------------------------
  tok_total = ""

  in_ctx_tok  = jnumber("total_input_tokens")
  out_ctx_tok = jnumber("total_output_tokens")
  if (is_num(in_ctx_tok) && is_num(out_ctx_tok))
    tok_total = sprintf("%d", in_ctx_tok + out_ctx_tok)

  if (tok_total == "") {
    alt_tok = jnumber("total_tokens")
    if (is_num(alt_tok)) tok_total = sprintf("%d", alt_tok)
  }

  # fallback on the transcript JSONL when stdin carries no totals
  if (tok_total == "") {
    transcript_path = unescape_backslashes(jstring("transcript_path"))
    if (transcript_path != "") {
      last_usage_line = ""
      while ((getline ln < transcript_path) > 0)
        if (index(ln, "\"usage\"") > 0) last_usage_line = ln
      close(transcript_path)
      if (last_usage_line != "") {
        saved = src
        src = last_usage_line
        u_in = jnumber("input_tokens");                if (!is_num(u_in)) u_in = 0
        u_out = jnumber("output_tokens");              if (!is_num(u_out)) u_out = 0
        u_cr = jnumber("cache_read_input_tokens");     if (!is_num(u_cr)) u_cr = 0
        u_cc = jnumber("cache_creation_input_tokens"); if (!is_num(u_cc)) u_cc = 0
        src = saved
        tok_total = sprintf("%d", u_in + u_out + u_cr + u_cc)
      }
    }
  }

  # ---- segment 3b: rate-limit usage (mirrors what /usage reports) --------
  five_hour_pct = rl_pct("five_hour")
  seven_day_pct = rl_pct("seven_day")

  # ---- segment 4: time of last submitted prompt (frozen until the next) --
  # A UserPromptSubmit hook (managed outside this script) writes the local time
  # to state_dir/<session_id>.lastcmd the instant a prompt is submitted; we just
  # display whatever that file currently holds, never the live clock.
  session_id = jstring("session_id")

  last_cmd_time = "--:--:--"
  if (session_id != "") {
    lastcmd_file = state_dir "/" session_id ".lastcmd"
    raw_last_cmd = ""
    while ((getline ln < lastcmd_file) > 0) {
      gsub(/\r/, "", ln)
      raw_last_cmd = raw_last_cmd ln
    }
    close(lastcmd_file)
    sub(/^[[:space:]]+/, "", raw_last_cmd)
    sub(/[[:space:]]+$/, "", raw_last_cmd)
    if (raw_last_cmd != "") last_cmd_time = raw_last_cmd
  }

  # ---- assemble segments -------------------------------------------------
  name = (model != "") ? model : "Claude"
  if (effort_level != "") seg1 = MODEL_COLOR name " [" effort_level "]" RESET
  else                    seg1 = MODEL_COLOR name RESET

  # Combined token + context segment, rendered as "tok:<n> ctx:<p>%":
  #  - the token count is bright white (TOK_COLOR)
  #  - the ctx percentage keeps its green/yellow/red threshold color
  #  - the "tok:" / "ctx:" labels stay in the neutral separator color
  if (tok_total != "") tok_part = "tok:" TOK_COLOR humanize_tok(tok_total + 0) RESET
  else                 tok_part = "tok:--"

  if (is_num(ctx_pct)) ctx_part = "ctx:" color_for_pct(ctx_pct, CTX_RED_AT) sprintf("%.0f", ctx_pct + 0) "%" RESET
  else                 ctx_part = "ctx:--"

  seg_tokctx = tok_part " " ctx_part
  # "last cmd:" label in the neutral color, the time itself in magenta
  seg4 = "last cmd: " TIME_COLOR last_cmd_time RESET

  # Each window may be followed by its reset (computed by bash, see above), in
  # the neutral color: "5h:12% [2h17m] 7d:34% [reset 30/10 18:00]" (or
  # "[reset tomorrow 18:00]", or the countdown "[23h59m]" within 24 hours).
  # No resets_at in the payload -> no brackets, the rest is unchanged.
  seg_rl = ""
  if (is_num(five_hour_pct)) {
    seg_rl = "5h:" color_for_pct(five_hour_pct, RL_RED_AT) sprintf("%.0f", five_hour_pct + 0) "%" RESET
    if (reset_5h != "") seg_rl = seg_rl " [" reset_5h "]"
  }
  if (is_num(seven_day_pct)) {
    seven_part = "7d:" color_for_pct(seven_day_pct, RL_RED_AT) sprintf("%.0f", seven_day_pct + 0) "%" RESET
    if (reset_7d != "") seven_part = seven_part " [" reset_7d "]"
    if (seg_rl != "") seg_rl = seg_rl " " seven_part
    else              seg_rl = seven_part
  }

  SEP = " " NEUTRAL "|" RESET " "

  # ---- segment 5: update notifications (written by statusline-update.sh) --
  # update.installed holds "<version> <epoch>": "v<N> installed" in the
  # neutral color for 30 s after the update, then nothing. update.available
  # holds "<version> ...": "↑v<N>" in bright white until it is installed. No
  # file, or malformed content -> no segment: the line is the same as without
  # the updater.
  seg_upd = ""
  upd_file = state_dir "/update.installed"
  if ((getline ln < upd_file) > 0) {
    gsub(/\r/, "", ln)
    if (split(ln, f, " ") >= 2 && f[1] ~ /^[0-9]+$/ && f[2] ~ /^[0-9]+$/) {
      age = now - f[2]
      if (age >= 0 && age < 30) seg_upd = seg_upd SEP "v" f[1] " installed"
    }
  }
  close(upd_file)
  upd_file = state_dir "/update.available"
  if ((getline ln < upd_file) > 0) {
    gsub(/\r/, "", ln)
    if (split(ln, f, " ") >= 1 && f[1] ~ /^[0-9]+$/)
      seg_upd = seg_upd SEP TOK_COLOR "↑v" f[1] RESET
  }
  close(upd_file)

  line = seg1 SEP seg_tokctx
  if (seg_rl != "") line = line SEP seg_rl
  line = line SEP seg4 seg_upd

  printf "%s", line
}
' <<<"$input"
