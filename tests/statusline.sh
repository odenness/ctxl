#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
unset CTXL_WINDOW_SIZE CLAUDE_CODE_DISABLE_1M_CONTEXT
export COLUMNS=0
CTXL_HOME=$(mktemp -d)
export CTXL_HOME
trap 'rm -f "$CTXL_HOME"/{window-*,show-cost,gbp-rate,stderr}; rmdir "$CTXL_HOME"' EXIT

check() {
  local name=$1 expected=$2 input=$3 actual
  actual=$(bash statusline.sh <<<"$input" 2>"$CTXL_HOME/stderr")
  # Drop only ANSI colour sequences, keeping the bar, warning and spacing.
  actual=$(printf '%s' "$actual" | sed $'s/\033\\[[0-9;]*m//g')
  if [[ $actual != "$expected" || -s "$CTXL_HOME/stderr" ]]; then
    printf '%s\n  expected %s\n  got      %s\n' "$name" "$expected" "$actual" >&2
    cat "$CTXL_HOME/stderr" >&2
    exit 1
  fi
}

check '200k, combined input only' 'ctx [████░░░░░░] 42% 84k/200k' \
  '{"context_window":{"context_window_size":200000,"total_input_tokens":84000,"used_percentage":42}}'
check '1M, percentage based on a smaller auto-compact window' 'ctx [███░░░░░░░] 36% 360k/1M' \
  '{"context_window":{"context_window_size":1000000,"total_input_tokens":360000,"used_percentage":90}}'
check '1M model tag with incorrect size' 'ctx [█░░░░░░░░░] 16% 160k/1M' \
  '{"model":{"id":"opus[1m]"},"context_window":{"context_window_size":200000,"total_input_tokens":160000,"used_percentage":80}}'
check '1M display name with missing size' 'ctx [██░░░░░░░░] 20% 200k/1M' \
  '{"model":{"display_name":"Opus (1M context)"},"context_window":{"current_usage":{"input_tokens":200000}}}'
check 'prompt exceeds reported 200k' 'ctx [███░░░░░░░] 31% 310k/1M' \
  '{"context_window":{"context_window_size":200000,"used_percentage":100,"current_usage":{"input_tokens":10000,"cache_read_input_tokens":300000}}}'
check 'output alone takes total over 200k' '⚠ ctx [█████████░] 95% 190k/200k' \
  '{"exceeds_200k_tokens":true,"context_window":{"context_window_size":200000,"current_usage":{"input_tokens":190000,"output_tokens":12000}}}'

# Same session and model before, during and after auto-compaction.
check_session() {
  check "$1" "$2" '{"session_id":"abc","model":{"id":"opus"},"context_window":'"$3"'}'
}
check_session 'before compaction' '⚠ ctx [█████████░] 96% 960k/1M' \
  '{"context_window_size":1000000,"total_input_tokens":960000,"used_percentage":96}'
check_session 'null usage with stale totals' 'ctx: --' \
  '{"context_window_size":200000,"current_usage":null,"total_input_tokens":960000,"used_percentage":96}'
check_session 'zeroed usage after compact' 'ctx: --' \
  '{"context_window_size":200000,"used_percentage":0,
    "current_usage":{"input_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}'
check_session 'first fresh prompt including caches, excluding output' 'ctx [░░░░░░░░░░] 4% 40k/1M' \
  '{"context_window_size":200000,"total_input_tokens":960000,"used_percentage":96,
    "current_usage":{"input_tokens":5000,"cache_creation_input_tokens":10000,"cache_read_input_tokens":25000,"output_tokens":9000}}'
check_session 'next prompt with no percentage yet' 'ctx [█░░░░░░░░░] 13% 125k/1M' \
  '{"context_window_size":200000,"used_percentage":null,"current_usage":{"input_tokens":125000}}'
check_session 'custom size takes precedence' 'ctx [██░░░░░░░░] 25% 100k/400k' \
  '{"context_window_size":400000,"current_usage":{"input_tokens":100000}}'
check 'different session' 'ctx [██░░░░░░░░] 20% 40k/200k' \
  '{"session_id":"def","model":{"id":"opus"},"context_window":{"context_window_size":200000,"total_input_tokens":40000}}'
check 'different model' 'ctx [██░░░░░░░░] 20% 40k/200k' \
  '{"session_id":"abc","model":{"id":"sonnet"},"context_window":{"context_window_size":200000,"total_input_tokens":40000}}'

CTXL_WINDOW_SIZE=1000000 check 'explicit size for ambiguous sessions' 'ctx [░░░░░░░░░░] 4% 40k/1M' \
  '{"context_window":{"context_window_size":200000,"total_input_tokens":40000}}'
CLAUDE_CODE_DISABLE_1M_CONTEXT=1 check 'intentional 200k window' '⚠ ctx [████████░░] 80% 160k/200k' \
  '{"model":{"id":"opus[1m]"},"context_window":{"context_window_size":200000,"total_input_tokens":160000}}'
check 'unknown window' 'ctx: --' '{"context_window":{"total_input_tokens":42000}}'
check 'invalid window' 'ctx: --' '{"context_window":{"context_window_size":0,"total_input_tokens":42000}}'
check 'invalid JSON' 'ctx: --' '{'
check 'startup' 'ctx: --' '{"context_window":{"context_window_size":1000000,"total_input_tokens":0,"used_percentage":null}}'
check 'full 1M window' '⚠ ctx [██████████] 100% 1M/1M' \
  '{"context_window":{"context_window_size":1000000,"total_input_tokens":1000000}}'
check 'clamp over capacity' '⚠ ctx [██████████] 100% 1010k/1M' \
  '{"context_window":{"context_window_size":1000000,"total_input_tokens":1010000}}'

touch "$CTXL_HOME/show-cost"
printf '0.75\n' > "$CTXL_HOME/gbp-rate"
check 'right side survives compact' 'ctx: --  £1.50  ◔ 32%' \
  '{"context_window":{"current_usage":null},"cost":{"total_cost_usd":2},"rate_limits":{"five_hour":{"used_percentage":32}}}'
printf 'Status line tests passed\n'
