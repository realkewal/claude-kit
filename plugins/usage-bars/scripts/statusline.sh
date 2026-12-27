#!/bin/bash
# Claude Code status line.
#
#   Opus 5 · high · thinking | ~/dev | main* | edited +214/-31 · $0.92
#
#   Session ██░░░░░░░░░░░░░░░░░░   9%  resets in 2h 58m · on pace for 22%
#
#   Week    ███░░░░░░░░░░░░░░░░░  16%  resets in 3d 15h
#
#   Context █████░┊░░░░░░░░░░░░░  26%  52k / 200k · compacts at 30%
#
# Every value comes from the JSON payload Claude Code pipes in on stdin.
# All tunables live in statusline.conf; this file holds only logic and the
# fallback defaults, so it still runs standalone with no config present.
#
# See README.md for the full option reference.

input=$(cat)

# ----------------------------------------------------------------- config ---
# First readable candidate wins. Set CLAUDE_STATUSLINE_CONF to point elsewhere.
# The file is parsed, never executed: only known option names are taken, an
# optional "export " is allowed, values are literal (bare, or a closed "double"
# or 'single' quote, then nothing but a comment), numbers are plain decimals (no
# leading zero, which bash would read as octal), and colours are SGR digits and
# semicolons. Anything else is skipped, so a bad line keeps its default.
_q="'"
_conf_re="^[[:space:]]*(export[[:space:]]+)?([A-Z_]+)=(\"([^\"]*)\"|$_q([^$_q]*)$_q|([^[:space:]\"$_q]*))[[:space:]]*(#.*)?\$"
_num_re='^(0|[1-9][0-9]*)$'
_sgr_re='^[0-9;]*$'
load_conf() {
  local line name value
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ $_conf_re ]] || continue
    name=${BASH_REMATCH[2]}
    value=${BASH_REMATCH[4]}${BASH_REMATCH[5]}${BASH_REMATCH[6]}
    case "$name" in
      BAR_WIDTH|LABEL_WIDTH|SHOW_*|WARN_PCT|DANGER_PCT|COMPACT_PCT|GIT_CACHE_TTL| \
      PACE_MIN_ELAPSED|WEEK_PACE_MIN_ELAPSED|SESSION_WINDOW|WEEK_WINDOW)
        [[ $value =~ $_num_re ]] || continue ;;
      COLOR_*)
        [[ $value =~ $_sgr_re ]] || continue ;;
      BAR_FILL|BAR_EMPTY|BAR_MARK|SEP|MODE_SEP|DANGER_CUE|LABEL_*)
        value=${value//[[:cntrl:]]/} ;;
      *) continue ;;
    esac
    printf -v "$name" '%s' "$value"
  done < "$1"
}
_self_dir=$(dirname "${BASH_SOURCE[0]}")
for _conf in "$CLAUDE_STATUSLINE_CONF" "$HOME/.claude/statusline.conf" "$_self_dir/statusline.conf"; do
  if [ -n "$_conf" ] && [ -r "$_conf" ]; then
    load_conf "$_conf"
    break
  fi
done

# Defaults for anything the config did not set. := so the config always wins.
: "${BAR_WIDTH:=20}"
: "${LABEL_WIDTH:=7}"
: "${SHOW_SPACERS:=1}"

: "${SHOW_SESSION:=1}"
: "${SHOW_WEEK:=1}"
: "${SHOW_CONTEXT:=1}"

: "${SHOW_MODES:=1}"
: "${SHOW_DIR:=1}"
: "${SHOW_GIT:=1}"
: "${SHOW_DIRTY:=0}"
: "${SHOW_CHURN:=1}"
: "${SHOW_COST:=1}"

: "${SHOW_RESETS:=1}"
: "${SHOW_PACE:=1}"
: "${SHOW_TOKENS:=1}"
: "${PACE_MIN_ELAPSED:=1200}"
: "${WEEK_PACE_MIN_ELAPSED:=43200}"
: "${SESSION_WINDOW:=18000}"
: "${WEEK_WINDOW:=604800}"

: "${WARN_PCT:=60}"
: "${DANGER_PCT:=85}"
: "${DANGER_CUE:=! }"

: "${COMPACT_PCT:=}"
: "${GIT_CACHE_TTL:=3}"

: "${BAR_FILL:=█}"
: "${BAR_EMPTY:=░}"
: "${BAR_MARK:=┊}"
: "${SEP:= | }"
: "${MODE_SEP:= · }"

: "${LABEL_SESSION:=Session}"
: "${LABEL_WEEK:=Week}"
: "${LABEL_CONTEXT:=Context}"

# Colours are raw SGR parameters. Basic ANSI codes (31-37) follow the terminal
# theme; 38;5;N picks a fixed 256-colour index. Empty means no colour at all,
# which is why these use = rather than :=, so a set-but-empty value survives.
: "${COLOR_MODEL=36}"
: "${COLOR_DIR=32}"
: "${COLOR_GIT=35}"
: "${COLOR_TEXT=38;5;245}"
: "${COLOR_TROUGH=38;5;238}"
: "${COLOR_MARK=38;5;250}"
: "${COLOR_OK=32}"
: "${COLOR_WARN=33}"
: "${COLOR_DANGER=31}"

ESC=$'\033'
set_colour() { # var name, SGR parameters
  if [ -z "$2" ]; then printf -v "$1" '%s' ""; else printf -v "$1" '%s' "$ESC[$2m"; fi
}
set_colour C_MODEL  "$COLOR_MODEL"
set_colour C_DIR    "$COLOR_DIR"
set_colour C_GIT    "$COLOR_GIT"
set_colour C_TEXT   "$COLOR_TEXT"
set_colour C_TROUGH "$COLOR_TROUGH"
set_colour C_MARK   "$COLOR_MARK"
set_colour C_OK     "$COLOR_OK"
set_colour C_WARN   "$COLOR_WARN"
set_colour C_DANGER "$COLOR_DANGER"
C_RESET="$ESC[0m"

# Spacer row. Claude Code post-processes status line output as
#   stdout.trim().split("\n").flatMap(l => l.trim() || []).join("\n")
# so any row that is empty after trimming is dropped, and a plain blank line
# disappears. U+2800 (braille blank) is not whitespace to JS trim(), so the row
# survives and still renders as blank. bash 3.2 has no \u escape, hence bytes.
SPACER=$'\xe2\xa0\x80'

# ---------------------------------------------------------------- payload ---
# The context percentage is worked out from the token counts: since Claude Code
# 2.1.336 used_percentage is relative to the auto-compact window, not the full one.
# It still picks the colour and cue, so the bar warns before an early compaction.
# Tokens come from current_usage, as total_input_tokens was cumulative before 2.1.132.
# One jq invocation for the whole payload. Unit separator as the delimiter
# because tab is an IFS-whitespace character, which would collapse empty fields.
# Control characters are stripped from every field so none reach the terminal,
# except cwd (field 1), which is still needed as a real path; dir is stripped below.
US=$'\037'
IFS="$US" read -r model cwd effort thinking fast style \
  five_pct five_reset week_pct week_reset \
  ctx_pct ctx_used ctx_level ctx_size ctx_compact cost_usd lines_add lines_rem <<EOF
$(printf '%s' "$input" | jq -r '(.context_window | if .current_usage
    then .current_usage | (.input_tokens // 0) + (.cache_creation_input_tokens // 0)
      + (.cache_read_input_tokens // 0)
    else .total_input_tokens end) as $tokens | [
  (.model.display_name // "Claude"),
  (.workspace.current_dir // ""),
  (.effort.level // ""),
  (if .thinking.enabled then "1" else "" end),
  (if .fast_mode then "1" else "" end),
  (if (.output_style.name // "default") == "default" then "" else .output_style.name end),
  (.rate_limits.five_hour.used_percentage // ""),
  (.rate_limits.five_hour.resets_at // ""),
  (.rate_limits.seven_day.used_percentage // ""),
  (.rate_limits.seven_day.resets_at // ""),
  (.context_window | if .used_percentage and $tokens and (.context_window_size // 0) > 0
    then ($tokens * 100 / .context_window_size | floor)
    else .used_percentage // "" end),
  ($tokens // ""),
  (.context_window.used_percentage // ""),
  (.context_window.context_window_size // ""),
  (.context_window | if (.used_percentage // 0) >= 20 and .used_percentage < 100
      and $tokens and (.context_window_size // 0) > 0
    then ($tokens * 10000 / .used_percentage / .context_window_size | round
      | if . > 0 and . < 95 then . else "" end)
    else "" end),
  (.cost.total_cost_usd // ""),
  (.cost.total_lines_added // ""),
  (.cost.total_lines_removed // "")
] | to_entries | map(if .key == 1 then .value
    else .value | tostring | gsub("[[:cntrl:]]"; "") end) | join("\u001f")')
EOF

[ -z "$cwd" ] && cwd=$(pwd)
dir="${cwd/#$HOME/~}"
dir=${dir//[[:cntrl:]]/} # a folder name can hold escape bytes

# ----------------------------------------------------------------- pieces ---
level_colour() {
  if   [ "$1" -ge "$DANGER_PCT" ]; then printf '%s' "$C_DANGER"
  elif [ "$1" -ge "$WARN_PCT" ];   then printf '%s' "$C_WARN"
  else printf '%s' "$C_OK"; fi
}

# Bar with an optional threshold tick. $2 is the marker cell index, or -1.
make_bar() {
  local pct=$1 mcell=$2 level=$3 filled i out fill_colour
  fill_colour=$(level_colour "$level")
  filled=$(((pct * BAR_WIDTH + 50) / 100))
  out="$fill_colour"
  for ((i = 0; i < BAR_WIDTH; i++)); do
    [ "$i" -eq "$filled" ] && out+="$C_TROUGH"
    if [ "$i" -eq "$mcell" ]; then
      out+="${C_MARK}${BAR_MARK}"
      if [ "$i" -lt "$filled" ]; then out+="$fill_colour"; else out+="$C_TROUGH"; fi
    elif [ "$i" -lt "$filled" ]; then
      out+="$BAR_FILL"
    else
      out+="$BAR_EMPTY"
    fi
  done
  printf '%s%s' "$out" "$C_RESET"
}

# Seconds until a reset, humanised.
until_reset() {
  local diff=$1 d h m
  [ "$diff" -le 0 ] && { printf 'resets now'; return; }
  d=$((diff / 86400)); h=$(((diff % 86400) / 3600)); m=$(((diff % 3600) / 60))
  if   [ "$d" -gt 0 ]; then printf 'resets in %dd %dh' "$d" "$h"
  elif [ "$h" -gt 0 ]; then printf 'resets in %dh %dm' "$h" "$m"
  else printf 'resets in %dm' "$m"; fi
}

# Project usage to the end of the window from the rate so far. Suppressed early
# in a window, where too little has elapsed for the number to mean anything.
on_pace() {
  local pct=$1 remaining=$2 window=$3 min_elapsed=$4 elapsed projected
  [ "$SHOW_PACE" != "1" ] && return
  [ -z "$pct" ] && return
  elapsed=$((window - remaining))
  [ "$elapsed" -lt "$min_elapsed" ] || [ "$elapsed" -ge "$window" ] && return
  projected=$((pct * window / elapsed))
  [ "$projected" -gt 999 ] && projected=999
  [ "$projected" -le "$pct" ] && return
  printf ' · on pace for %d%%' "$projected"
}

# label, percentage, note, marker-cell, alarm level (default: percentage) -> one bar row
bar_row() {
  local label=$1 pct=$2 note=$3 mcell=${4:--1} level=${5:-$2} cue colour lead
  [ -z "$pct" ] && return
  pct=${pct%.*}
  [ "$pct" -lt 0 ] && pct=0
  [ "$pct" -gt 100 ] && pct=100
  level=${level%.*}
  colour=$(level_colour "$level")
  # Shape cue so the alarm is not carried by colour alone.
  if [ "$level" -ge "$DANGER_PCT" ]; then cue="$DANGER_CUE"
  else printf -v cue '%*s' "${#DANGER_CUE}" ""; fi
  if [ "$SHOW_SPACERS" = "1" ]; then lead=$'\n'"$SPACER"$'\n'; else lead=$'\n'; fi
  printf '%s%s%-*s%s %s %s%s%3d%%%s' \
    "$lead" "$C_TEXT" "$LABEL_WIDTH" "$label" "$C_RESET" \
    "$(make_bar "$pct" "$mcell" "$level")" "$colour" "$cue" "$pct" "$C_RESET"
  [ -n "$note" ] && printf '  %s%s%s' "$C_TEXT" "$note" "$C_RESET"
}

human_tokens() {
  awk -v n="$1" 'BEGIN {
    if (n >= 1000000) printf "%.1fM", n / 1000000;
    else printf "%.0fk", n / 1000
  }'
}

# separator, items... -> joined. Never a printf format or a glob, so a separator
# holding % or * stays literal.
join() {
  local sep=$1 out=$2 item; shift 2
  for item in "$@"; do out+="$sep$item"; done
  printf '%s' "$out"
}

# ------------------------------------------------------------------ line 1 ---
segs=()
head_seg="$C_MODEL$model$C_RESET"
if [ "$SHOW_MODES" = "1" ]; then
  modes=()
  [ -n "$effort" ] && modes+=("$effort")
  [ -n "$thinking" ] && modes+=("thinking")
  [ -n "$fast" ] && modes+=("fast")
  [ -n "$style" ] && modes+=("$style")
  if [ ${#modes[@]} -gt 0 ]; then
    head_seg+="${C_TEXT}${MODE_SEP}$(join "$MODE_SEP" "${modes[@]}")${C_RESET}"
  fi
fi
segs+=("$head_seg")
[ "$SHOW_DIR" = "1" ] && segs+=("$C_DIR$dir$C_RESET")

# git branch, read straight from HEAD, so a default render never runs git. cwd
# can be any repo, including one whose planted .git/config git would obey.
if [ "$SHOW_GIT" = "1" ]; then
  git_dir="" head="" branch="" dirty=""
  d=$cwd
  while :; do
    if [ -d "$d/.git" ]; then git_dir="$d/.git"; break; fi
    if [ -f "$d/.git" ]; then # worktree or submodule: "gitdir: <path>"
      git_dir=$(sed -n 's/^gitdir: //p' "$d/.git" 2>/dev/null)
      case "$git_dir" in /*) ;; *) git_dir="$d/$git_dir" ;; esac
      break
    fi
    [ -z "$d" ] && break
    d=${d%/*}
  done
  [ -n "$git_dir" ] && read -r head 2>/dev/null < "$git_dir/HEAD"
  case "$head" in
    "ref: refs/heads/"*) branch=${head#ref: refs/heads/} ;;
    *) branch=${head:0:7} ;;
  esac
  branch=${branch//[[:cntrl:]]/} # HEAD is only a file, so never echo control bytes

  # Opt-in dirty marker. This does run git, so it is hardened: fsmonitor is forced
  # off, the check uses plumbing (no external diff or textconv), and every
  # configured filter driver is blanked, since diff-index still reads a
  # racily-clean file through its filter. Cached briefly, as it walks the worktree.
  if [ -n "$branch" ] && [ "$SHOW_DIRTY" = "1" ]; then
    # Per-user cache, not /tmp, which other users on a shared box can pre-create.
    cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline"
    mkdir -p -m 700 "$cache_dir" 2>/dev/null
    cache_key=$(printf '%s' "$cwd" | cksum | cut -d' ' -f1)
    cache_file="$cache_dir/$cache_key"
    state=""
    if [ -f "$cache_file" ]; then
      age=$(( $(date +%s) - $(stat -f %m "$cache_file" 2>/dev/null || stat -c %Y "$cache_file" 2>/dev/null || echo 0) ))
      [ "$age" -lt "$GIT_CACHE_TTL" ] && state=$(cat "$cache_file" 2>/dev/null)
    fi
    if [ -z "$state" ]; then
      git_() { git -c core.fsmonitor=false -C "$cwd" "$@"; }
      n=0
      while IFS= read -r -d '' key; do
        export "GIT_CONFIG_KEY_$n=$key" "GIT_CONFIG_VALUE_$n="
        n=$((n + 1))
      done < <(git_ config --name-only -z --get-regexp '^filter\..*\.(clean|process|required)$' 2>/dev/null)
      export GIT_CONFIG_COUNT=$n
      # index-based check first; only walk for untracked files if it comes back clean
      if ! git_ diff-index --quiet HEAD -- 2>/dev/null \
         || [ -n "$(git_ ls-files --others --exclude-standard 2>/dev/null | head -1)" ]; then
        state="dirty"
      else
        state="clean"
      fi
      printf '%s' "$state" > "$cache_file" 2>/dev/null
    fi
    [ "$state" = "dirty" ] && dirty="*"
  fi
  [ -n "$branch" ] && segs+=("$C_GIT$branch$dirty$C_RESET")
fi

# Session churn and spend. These are Claude's edits this session, not git state,
# so they get their own segment rather than riding along with the branch.
tail_bits=()
if [ "$SHOW_CHURN" = "1" ] && [ -n "$lines_add" ] && [ -n "$lines_rem" ] \
   && [ $((lines_add + lines_rem)) -gt 0 ]; then
  tail_bits+=("edited +$lines_add/-$lines_rem")
fi
if [ "$SHOW_COST" = "1" ] && [ -n "$cost_usd" ]; then
  cost_fmt=$(awk -v c="$cost_usd" 'BEGIN { printf "$%.2f", c }')
  [ "$cost_fmt" != '$0.00' ] && tail_bits+=("$cost_fmt")
fi
if [ ${#tail_bits[@]} -gt 0 ]; then
  segs+=("${C_TEXT}$(join "$MODE_SEP" "${tail_bits[@]}")${C_RESET}")
fi

line1=""
for seg in "${segs[@]}"; do
  if [ -z "$line1" ]; then line1="$seg"; else line1+="${C_TEXT}${SEP}${C_RESET}$seg"; fi
done
printf '%s' "$line1"

# -------------------------------------------------------------------- bars ---
now=$(date +%s)

five_note=""
if [ -n "$five_reset" ]; then
  remaining=$((five_reset - now))
  [ "$SHOW_RESETS" = "1" ] && five_note=$(until_reset "$remaining")
  five_note+=$(on_pace "${five_pct%.*}" "$remaining" "$SESSION_WINDOW" "$PACE_MIN_ELAPSED")
  five_note=${five_note# · }
fi

week_note=""
if [ -n "$week_reset" ]; then
  remaining=$((week_reset - now))
  [ "$SHOW_RESETS" = "1" ] && week_note=$(until_reset "$remaining")
  week_note+=$(on_pace "${week_pct%.*}" "$remaining" "$WEEK_WINDOW" "$WEEK_PACE_MIN_ELAPSED")
  week_note=${week_note# · }
fi

# Auto-compact threshold: a configured one wins. Otherwise ctx_compact is worked
# back from used_percentage, which is relative to the auto-compact window.
# ponytail: used_percentage may be rounded, so the estimate is marked "~", needs
# 20% usage to be steady, and 95%+ counts as no early compaction. Read the window
# straight from the payload if Claude Code ever reports it.
compact_cell=-1
ctx_note=""
if [ -n "$ctx_used" ] && [ -n "$ctx_size" ]; then
  [ "$SHOW_TOKENS" = "1" ] && ctx_note="$(human_tokens "$ctx_used") / $(human_tokens "$ctx_size")"
  cpct="$COMPACT_PCT"
  if [ -z "$cpct" ] && [ -n "$CLAUDE_AUTOCOMPACT_PCT_OVERRIDE" ]; then
    cpct=$CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
  fi
  if [ -z "$cpct" ]; then
    win=$(grep -oE '"autoCompactWindow"[[:space:]]*:[[:space:]]*[0-9]+' \
      "$HOME/.claude/settings.json" 2>/dev/null | grep -oE '[0-9]+$' | tail -1)
    [ -n "$win" ] && cpct=$((win * 100 / ctx_size))
  fi
  approx=""
  if [ -z "$cpct" ] && [ -n "$ctx_compact" ]; then cpct=$ctx_compact approx="~"; fi
  if [ -n "$cpct" ] && [ "$cpct" -gt 0 ] && [ "$cpct" -le 100 ]; then
    compact_cell=$((cpct * BAR_WIDTH / 100))
    [ "$compact_cell" -ge "$BAR_WIDTH" ] && compact_cell=$((BAR_WIDTH - 1))
    [ -n "$ctx_note" ] && ctx_note+=" · "
    ctx_note+="compacts at ${approx}${cpct}%"
  fi
fi

[ "$SHOW_SESSION" = "1" ] && bar_row "$LABEL_SESSION" "$five_pct" "$five_note"
[ "$SHOW_WEEK" = "1" ]    && bar_row "$LABEL_WEEK"    "$week_pct" "$week_note"
[ "$SHOW_CONTEXT" = "1" ] && bar_row "$LABEL_CONTEXT" "$ctx_pct"  "$ctx_note" "$compact_cell" "$ctx_level"

exit 0
