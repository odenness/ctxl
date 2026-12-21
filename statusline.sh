#!/usr/bin/env bash
# ctxl — context-window meter for the Claude Code status line.
# Reads the status line JSON on stdin and prints e.g.  ctx [████░░░░░░] 42% 84k/200k
# Docs for the input fields: https://code.claude.com/docs/en/statusline

export LC_ALL=en_US.UTF-8   # so ${#var} counts characters, not bytes

INPUT=$(cat)

if ! command -v jq >/dev/null 2>&1; then
  printf 'ctx: jq not installed\n'
  exit 0
fi

CTXL_DIR="${CTXL_HOME:-$HOME/.claude/ctxl}"

# A null or zeroed current_usage means we are waiting for the first response
# after compaction. Only use the combined count if the breakdown is absent.
# Include CR in IFS for native Windows jq.
IFS=$' \t\r' read -r USED TOTAL HINT_1M SESSION MODEL < <(jq -r '
  def tokens: (tonumber? // 0) | floor;
  def prompt:
    if has("current_usage") then
      .current_usage | [.input_tokens, .cache_creation_input_tokens, .cache_read_input_tokens]
      | map(tokens) | add
    else .total_input_tokens | tokens end;
  def key: if type == "string" and length > 0 then @uri else "-" end;
  (.context_window | prompt) as $used |
  (.context_window.context_window_size | tokens) as $size |
  [
    $used, $size,
    (($size == 200000 and $used > $size) or
     ([.model.id, .model.display_name] | any(strings | test("\\b1m\\b"; "i")))),
    (.session_id | key),
    (.model.id // .model.display_name | key)
  ] | @tsv' <<<"$INPUT" 2>/dev/null)

# Some 1M sessions report 200k again once compaction shrinks the prompt.
# Remember only the model that confirmed 1M in this session, never its usage.
if [[ ${CTXL_WINDOW_SIZE:-} =~ ^[1-9][0-9]*$ ]]; then
  TOTAL=$CTXL_WINDOW_SIZE
elif [[ ${CLAUDE_CODE_DISABLE_1M_CONTEXT:-} != 1 && ${CLAUDE_CODE_DISABLE_1M_CONTEXT:-} != true ]]; then
  WINDOW_FILE=""
  LAST_MODEL=""
  if [[ -n $SESSION && $SESSION != - && -n $MODEL && $MODEL != - ]]; then
    WINDOW_FILE="$CTXL_DIR/window-$SESSION"
    if [[ -f $WINDOW_FILE && -r $WINDOW_FILE ]]; then LAST_MODEL=$(<"$WINDOW_FILE"); fi
  fi
  if [[ $TOTAL == 200000 || $TOTAL == 0 ]] &&
     [[ $HINT_1M == true || ( -n $LAST_MODEL && $LAST_MODEL == "$MODEL" ) ]]; then
    TOTAL=1000000
  fi
  if [[ $TOTAL == 1000000 && -n $WINDOW_FILE && $LAST_MODEL != "$MODEL" ]]; then
    { mkdir -p "$CTXL_DIR" && printf '%s\n' "$MODEL" > "$WINDOW_FILE"; } 2>/dev/null
  fi
fi

RESET=$'\033[0m'

if ! [[ $USED =~ ^[1-9][0-9]*$ && $TOTAL =~ ^[1-9][0-9]*$ ]]; then
  LEFT='ctx: --'; LEFT_COLORED=$LEFT
else
  # Claude Code used_percentage can be relative to an earlier auto-compact
  # threshold. Keep the bar, colours and percentage on the displayed window.
  read -r PCT_INT USED_LABEL LIMIT < <(awk -v used="$USED" -v total="$TOTAL" '
    function label(n) { return n == 1000000 ? "1M" : sprintf("%.0fk", n/1000) }
    BEGIN {
      pct = used >= total ? 100 : int(100 * used / total + 0.5)
      print pct, label(used), label(total)
    }')

  FILLED=$(( PCT_INT / 10 ))
  EMPTY=$(( 10 - FILLED ))
  BAR=""
  for (( i=0; i<FILLED; i++ )); do BAR="${BAR}█"; done
  for (( i=0; i<EMPTY;  i++ )); do BAR="${BAR}░"; done

  if   [ "$PCT_INT" -ge 80 ]; then COLOR=$'\033[1;31m'; LABEL="⚠ ctx"
  elif [ "$PCT_INT" -ge 60 ]; then COLOR=$'\033[1;33m'; LABEL="ctx"
  else                             COLOR=$'\033[1;32m'; LABEL="ctx"
  fi

  LEFT="${LABEL} [${BAR}] ${PCT_INT}% ${USED_LABEL}/${LIMIT}"
  LEFT_COLORED="${COLOR}${LEFT}${RESET}"
fi

# ── Right side: 5-hour session usage as a filling circle ─────────────────────
# rate_limits only exists for claude.ai Pro/Max/Ultra and only after the first response.
IFS=$' \t\r' read -r S_PCT S_RESET < <(jq -r '[
    .rate_limits.five_hour.used_percentage // "-",
    .rate_limits.five_hour.resets_at // "-"
  ] | map(tostring) | join(" ")' <<<"$INPUT" 2>/dev/null)

RIGHT=""; RIGHT_COLORED=""

# ── Optional session cost in £ (toggle with: ctxl cost) ──────────────────────
if [ -e "$CTXL_DIR/show-cost" ]; then
  RATE_FILE="$CTXL_DIR/gbp-rate"
  RATE=$(cat "$RATE_FILE" 2>/dev/null || true)
  [[ "$RATE" =~ ^[0-9]*\.?[0-9]+$ ]] || RATE=0.77
  # Refresh the cached rate at most once a day, in the background so we never block.
  if [ ! -e "$RATE_FILE" ] || [ -n "$(find "$RATE_FILE" -mtime +0 2>/dev/null)" ]; then
    touch "$RATE_FILE.tmp" 2>/dev/null
    ( curl -sfL --max-time 5 'https://api.frankfurter.dev/v1/latest?from=USD&to=GBP' \
        | jq -r '.rates.GBP // empty' > "$RATE_FILE.tmp" \
      && [ -s "$RATE_FILE.tmp" ] && mv "$RATE_FILE.tmp" "$RATE_FILE" || touch "$RATE_FILE" ) \
      >/dev/null 2>&1 &
  fi
  USD=$(jq -r '.cost.total_cost_usd // 0' <<<"$INPUT" 2>/dev/null)
  GBP=$(awk -v u="${USD:-0}" -v r="$RATE" 'BEGIN { printf "£%.2f", u*r }')
  RIGHT="$GBP"
  RIGHT_COLORED=$'\033[1;35m'"${GBP}${RESET}"
fi
if [ -n "$S_PCT" ] && [ "$S_PCT" != "-" ]; then
  S_INT=$(printf '%.0f' "$S_PCT")
  if   [ "$S_INT" -ge 100 ]; then CIRCLE="●"
  elif [ "$S_INT" -ge 75 ];  then CIRCLE="◕"
  elif [ "$S_INT" -ge 50 ];  then CIRCLE="◑"
  elif [ "$S_INT" -ge 25 ];  then CIRCLE="◔"
  else                            CIRCLE="○"
  fi
  if   [ "$S_INT" -ge 80 ]; then S_COLOR=$'\033[1;31m'
  elif [ "$S_INT" -ge 60 ]; then S_COLOR=$'\033[1;33m'
  else                           S_COLOR=$'\033[1;36m'
  fi

  S_TEXT="${CIRCLE} ${S_INT}%"
  if [ -n "$S_RESET" ] && [ "$S_RESET" != "-" ]; then
    LEFT_S=$(( ${S_RESET%.*} - $(date +%s) ))
    if [ "$LEFT_S" -gt 0 ]; then
      S_TEXT="${S_TEXT} ↻$(( LEFT_S / 3600 ))h$(printf '%02d' $(( LEFT_S % 3600 / 60 )))m"
    fi
  fi
  if [ -n "$RIGHT" ]; then RIGHT="${RIGHT}  "; RIGHT_COLORED="${RIGHT_COLORED}  "; fi
  RIGHT="${RIGHT}${S_TEXT}"
  RIGHT_COLORED="${RIGHT_COLORED}${S_COLOR}${S_TEXT}${RESET}"
fi

# Pad between the two halves so the circle sits at the right edge.
# Claude Code passes the width in COLUMNS; keep 4 columns spare or the line gets truncated.
WIDTH=$(( ${COLUMNS:-0} - 4 ))
GAP=$(( WIDTH - ${#LEFT} - ${#RIGHT} ))
if [ -z "$RIGHT" ]; then
  printf '%s\n' "$LEFT_COLORED"
elif [ "$GAP" -ge 2 ]; then
  printf '%s%*s%s\n' "$LEFT_COLORED" "$GAP" "" "$RIGHT_COLORED"
else
  printf '%s  %s\n' "$LEFT_COLORED" "$RIGHT_COLORED"   # too narrow / unknown width: just follow on
fi
