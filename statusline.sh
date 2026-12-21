#!/usr/bin/env bash
# Claude Code status line
#
#   󰧑 my-project   dev●  Opus 5 high   86K/200K  󰓅 33% 2h47m
#
# Groups are separated by weight and colour rather than drawn rules: a dim glyph
# followed by a bold value, twice the gap between groups. A divider glyph is one
# more mark competing for attention in a line that is only read peripherally.
#
# Values are deliberately unpadded. Padding them to a fixed width put a second
# space between every icon and its number, and a gap inside a pair reads worse
# than the tail of the line moving one column when a value crosses 10% or 100%.
#
# Glyphs are \u escapes, not pasted characters: these codepoints live in the
# Private Use Area and do not survive every copy, paste and editor round trip.
# CC_STATUSLINE_ICONS=0 falls back to text labels.
#
# Speed is a correctness concern, not a nicety. Claude Code re-renders on every
# message and tool call, debounces at 300ms, and *cancels an in-flight script*
# when the next update lands -- so a slow script does not render late, it never
# renders at all and the line sits there stale. Budget is single-digit ms, which
# rules out a subprocess per field: stdin is read by a builtin, all JSON comes
# from one jq call, the branch is parsed out of .git/HEAD rather than asked of
# git, and the worktree-scanning dirty check is cached.

if [[ ${CC_STATUSLINE_ICONS:-1} == 1 ]]; then
  I_GIT=$'\uF418'            # oct-git-branch
  I_CTX_LOW=$'\U000F1632'   # md-database-outline: hollow, room left
  I_CTX_HIGH=$'\U000F01BC'  # md-database: filled. Same height, so no jump.
  # An 8-step pie that fills as the limit is consumed. md-circle-slice is the only
  # escalating family in this font whose members are all the same height (1200
  # units): md-speedometer runs 1044/1142/1044 and md-gauge 1200/1204/1720, so the
  # icon would visibly grow and shrink as the number crossed a threshold.
  CTX_SLICES=($'\U000F0A9E' $'\U000F0A9F' $'\U000F0AA0' $'\U000F0AA1' \
              $'\U000F0AA2' $'\U000F0AA3' $'\U000F0AA4' $'\U000F0AA5')
  # cod-warning. md-car-speed-limiter sat small in a mono cell and had no gap
  # before the number, so the segment read as a crushed prefix. Override with
  # CC_STATUSLINE_WEEK_ICON.
  I_WEEK=${CC_STATUSLINE_WEEK_ICON:-$'\uEA6C'}
  I_DIRTY=$'●'               # uncommitted changes in the worktree
else
  I_GIT='git'; I_CTX_LOW='ctx'; I_CTX_HIGH='ctx'; CTX_SLICES=(5h 5h 5h 5h 5h 5h 5h 5h)
  I_WEEK='!7d'; I_DIRTY='*'
fi

IFS= read -r -d '' input

# The context percentage from stdin is authoritative: Claude Code reports the real
# window, including 1M for extended-context models. Deriving it instead from the
# model id plus a reverse read of the transcript was both slower and wrong -- an
# unrecognised id fell back to 200k and pinned a 36%-full 1M session at 100%.
# One value per line and mapfile, not @tsv and `IFS=$'\t' read`: tab is IFS
# whitespace, so read collapses a run of tabs into one delimiter and an absent
# field -- no effort, a null used_percentage -- shifts every later field left. That
# is how the five-hour slot ended up rendering resets_at as "1787083800%".
# Newlines inside a value are flattened in jq, because one would split it into
# two lines and shift every later field -- and the numeric ones reach (( )),
# where bash evaluates array subscripts, so a smuggled a[$(cmd)] would run.
mapfile -t F < <(
  jq -r '
   ((.workspace.current_dir // .cwd // ""),
    (.model.display_name // ""),
    (.effort.level // ""),
    (.context_window.used_percentage // ""),
    (.context_window.total_input_tokens // 0),
    (.context_window.context_window_size // 0),
    (.context_window.current_usage
       | if . then (.input_tokens // 0) + (.cache_creation_input_tokens // 0)
                 + (.cache_read_input_tokens // 0)
         else "" end),
    (.rate_limits.five_hour.used_percentage // ""),
    (.rate_limits.five_hour.resets_at // ""),
    (.rate_limits.seven_day.used_percentage // ""),
    (.rate_limits.seven_day.resets_at // ""))
   | tostring | gsub("[\\r\\n]"; " ")
  ' <<< "$input"
)
cwd=${F[0]} model=${F[1]} effort=${F[2]}
ctx_pct=${F[3]} ctx_in=${F[4]} ctx_max=${F[5]} ctx_used=${F[6]}
five_pct=${F[7]} five_reset=${F[8]} seven_pct=${F[9]} seven_reset=${F[10]}
# Belt and braces: nothing that is not digits reaches arithmetic.
[[ $ctx_in =~ ^[0-9]+$ ]] || ctx_in=0
[[ $ctx_max =~ ^[0-9]+$ ]] || ctx_max=0

# Caches live in a directory only this user can write. A fixed name in a shared
# /tmp (TMPDIR is unset on most Linux) let anyone plant a symlink there and have
# the next render write through it.
cache="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline"
[[ -d $cache ]] || mkdir -p -m 700 "$cache" 2>/dev/null

bold=$'\033[1m'
teal=$'\033[38;2;122;168;159m'
rose=$'\033[38;2;228;104;118m'
amber=$'\033[38;2;230;195;132m'
red=$'\033[38;2;228;104;118m'
fg=$'\033[38;2;214;217;223m'
dim=$'\033[38;2;104;108;116m'
faint=$'\033[38;2;74;78;86m'
# Countdowns sit one step below faint: next to a bold number the same grey
# reads lighter than it does beside the model name, so they need less to match.
fainter=$'\033[38;2;58;61;68m'
reset=$'\033[0m'

# Every number on this line is a percentage, so anything outside 0..100 is a
# corrupt read, not a reading: a truncated limits cache once shifted the fields by
# one and printed the reset timestamp as "1787083800%".
pct_ok() { [[ $1 =~ ^[0-9]{1,3}$ ]] && (( $1 <= 100 )); }

# Colour is spent only once a number deserves attention. A calm session should read
# as calm; colour used to decorate the healthy state has nothing left to say when
# something is actually wrong. Assigns to a global because `x=$(tone …)` forks a
# subshell per call, and a fork is most of this script's budget.
# Thresholds are per metric, because the two numbers mean different things: filling
# the context window is the thing that actually degrades a session, so it escalates
# early, while the five-hour limit is only worth reacting to near the top.
tone() {
  local pct=$1 warn=${2:-50} crit=${3:-80}
  if   (( pct >= crit )); then R_tone=$red
  elif (( pct >= warn )); then R_tone=$amber
  else                         R_tone=$fg
  fi
  local idx=$(( (pct * 8 + 99) / 100 ))       # 1..8, rounded up so 1% is not empty
  (( idx < 1 )) && idx=1
  (( idx > 8 )) && idx=8
  R_gauge=${CTX_SLICES[idx-1]}
}

# 1234 -> 1.2K, 240000 -> 240K, 1000000 -> 1M, 1500000 -> 1.5M. One decimal
# only below 10 of a unit, where it carries information; dropped when it is .0.
# Global result for the same no-fork reason as tone().
tok() {
  local n=$1 unit='' div=1
  if   (( n >= 1000000 )); then unit=M div=1000000
  elif (( n >= 1000 ));    then unit=K div=1000
  else R_tok=$n; return
  fi
  local tenths=$(( (n * 10 + div / 2) / div ))
  if (( tenths < 100 && tenths % 10 )); then
    R_tok="$(( tenths / 10 )).$(( tenths % 10 ))$unit"
  else
    R_tok="$(( (tenths + 5) / 10 ))$unit"
  fi
}

# Time until an epoch timestamp: 3d4h, 2h47m or 12m. Fails once it has passed.
# Days only appear for the weekly window; the five-hour one never reaches them.
left_until() {
  local left=$(( $1 - now ))
  (( left > 0 )) || return 1
  if   (( left >= 86400 )); then
    R_left="$(( left / 86400 ))d$(( (left % 86400) / 3600 ))h"
  elif (( left >= 3600 )); then
    printf -v R_left '%dh%02dm' $(( left / 3600 )) $(( (left % 3600) / 60 ))
  else
    R_left="$(( left / 60 ))m"
  fi
}

sep="  "
out="${bold}${teal}${cwd##*/}${reset}"

# --- branch read straight out of .git, because git symbolic-ref costs ~16ms ----
# Walks up like git does: the status line's cwd is often a subdirectory of the
# repo, where .git does not exist, and checking only $cwd drops the segment.
gitdir=''
probe=$cwd
while [[ -n $probe && $probe != / ]]; do
  if [[ -d $probe/.git ]]; then
    gitdir="$probe/.git"; break
  elif [[ -f $probe/.git ]]; then         # worktree or submodule: a gitdir pointer
    read -r _ gitdir < "$probe/.git"
    [[ $gitdir != /* ]] && gitdir="$probe/$gitdir"
    break
  fi
  probe=${probe%/*}
done

if [[ -n $gitdir && -r $gitdir/HEAD ]]; then
  read -r head < "$gitdir/HEAD"
  if [[ $head == ref:* ]]; then branch="${head##*/}"; else branch="${head:0:7}"; fi

  # The dirty check is the one unavoidable worktree scan (~18ms in a large repo),
  # so it is cached for a few seconds. A marker that is a moment stale beats a
  # status line that gets cancelled before it paints.
  now=${EPOCHSECONDS:-$(date +%s)}
  stamp="$cache/dirty${cwd//\//_}"
  cached_at=0 cached=''
  [[ -r $stamp ]] && read -r cached_at cached < "$stamp"
  [[ $cached_at =~ ^[0-9]+$ ]] || cached_at=0
  if (( now - cached_at >= 3 )); then
    if git -C "$cwd" diff --quiet --ignore-submodules 2>/dev/null \
       && git -C "$cwd" diff --cached --quiet --ignore-submodules 2>/dev/null; then
      cached=clean
    else
      cached=dirty
    fi
    printf '%s %s\n' "$now" "$cached" > "$stamp" 2>/dev/null
  fi

  out+="${sep}${dim}${I_GIT}${reset} ${bold}${rose}${branch}${reset}"
  [[ $cached == dirty ]] && out+=" ${amber}${I_DIRTY}${reset}"
fi

# --- model: the lightest thing on the line ------------------------------------
# It changes once a session, so it must not compete with numbers that change
# constantly; "(1M context)" is redundant beside a percentage of that window.
if [[ -n $model ]]; then
  display="${model% (*}"
  [[ -n $effort ]] && display+=" $effort"
  out+="${sep}${faint}${display}${reset}"
fi

# --- context ------------------------------------------------------------------
# used_percentage can be null early in a session; the token counts come from the
# same API response, so fall back to those.
if [[ -z $ctx_pct && $ctx_max =~ ^[0-9]+$ ]] && (( ctx_max > 0 )); then
  [[ $ctx_used =~ ^[0-9]+$ ]] && ctx_in=$ctx_used
  ctx_pct=$(( ctx_in * 100 / ctx_max ))
fi
if [[ $ctx_pct =~ ^[0-9] ]] && pct_ok "${ctx_pct%%.*}"; then
  ctx_int=${ctx_pct%%.*}
  tone "$ctx_int" 25 50
  # The jar fills at the same point the colour first warns, so glyph and colour
  # never disagree about which side of a threshold you are on.
  ctx_icon=$I_CTX_LOW; (( ctx_int >= 25 )) && ctx_icon=$I_CTX_HIGH
  # Tokens against the window (240K/256K) rather than a bare percentage: 20%
  # of 1M and 20% of 200K are very different amounts of room left. The used
  # figure comes from current_usage -- total_input_tokens is a running sum over
  # the whole session, not what is in the window now -- and falls back to the
  # percentage of the window. CC_STATUSLINE_CTX=pct restores the percentage.
  if [[ ${CC_STATUSLINE_CTX:-tokens} != pct && $ctx_max =~ ^[0-9]+$ ]] && (( ctx_max > 0 )); then
    [[ $ctx_used =~ ^[0-9]+$ ]] || ctx_used=$(( ctx_max * ctx_int / 100 ))
    tok "$ctx_used"; used_txt=$R_tok
    tok "$ctx_max";  max_txt=$R_tok
    out+="${sep}${R_tone}${ctx_icon}${reset} ${bold}${R_tone}${used_txt}${reset}${dim}/${max_txt}${reset}"
  else
    out+="${sep}${R_tone}${ctx_icon}${reset} ${bold}${R_tone}${ctx_int}%${reset}"
  fi
fi

# --- five hour limit, with time until it resets --------------------------------
# rate_limits only appears after the first API response of a session, so a freshly
# opened window has none and the segment used to vanish entirely -- which reads as
# "no usage" rather than "not known yet". The window is account-wide and clock-based,
# so the previous session's figure is still meaningful: it is cached and shown faint
# and unbolded until live data replaces it.
limits="$cache/limits"
now=${EPOCHSECONDS:-$(date +%s)}
stale=0
if [[ $five_pct =~ ^[0-9] ]]; then
  # Written through a temp file and renamed: `> $limits` truncates first, so a
  # script cancelled between the open and the write leaves an empty cache behind,
  # and the next session reads the field after the one it thinks it is reading.
  # rename(2) is atomic, so a reader sees either the old line or the whole new one.
  tmp="$limits.$$"
  printf '%s %s %s %s\n' "${five_pct%%.*}" "${five_reset:-0}" "${seven_pct%%.*}" "${seven_reset:-0}" > "$tmp" 2>/dev/null \
    && mv -f "$tmp" "$limits" 2>/dev/null || rm -f "$tmp" 2>/dev/null
elif [[ -r $limits ]]; then
  read -r cached_five cached_reset cached_seven cached_seven_reset < "$limits"
  # Only trust it while the window it describes has not already rolled over, and
  # only if it still looks like a percentage.
  if pct_ok "$cached_five" && [[ $cached_reset =~ ^[0-9]+$ ]] && (( cached_reset > now )); then
    five_pct=$cached_five five_reset=$cached_reset stale=1
    if [[ -z $seven_pct ]] && pct_ok "$cached_seven"; then
      seven_pct=$cached_seven seven_reset=$cached_seven_reset
    fi
  fi
fi

if [[ $five_pct =~ ^[0-9] ]] && pct_ok "${five_pct%%.*}"; then
  five_int=${five_pct%%.*}
  tone "$five_int"
  if (( stale )); then
    out+="${sep}${faint}${R_gauge} ${five_int}%${reset}"
  else
    out+="${sep}${R_tone}${R_gauge}${reset} ${bold}${R_tone}${five_int}%${reset}"
  fi
  # Claude Code now parks an exhausted window and resumes when it reopens.
  # A leftover countdown on top of that timer is the same fact twice, and
  # refreshInterval: 1 existed only to keep this number moving -- which
  # repainted the whole line every second while the session sat idle.
  if [[ $five_reset =~ ^[0-9]+$ ]] && (( five_int < 100 )); then
    left_until "$five_reset" && out+=" ${fainter}${R_left}${reset}"
  fi
else
  # Never seen a figure on this machine: hold the slot so the line does not
  # reflow the moment the first response lands.
  tone 0
  out+="${sep}${faint}${R_gauge} --%${reset}"
fi

# --- weekly limit: absent until it is worth knowing ---------------------------
# At 42% the weekly window is not information, it is a number to learn to ignore
# -- and a segment that is always there costs width on every render. It appears
# in the last tenth, where it changes what you would do next.
WEEK_AT=${CC_STATUSLINE_WEEK_AT:-90}
if [[ $seven_pct =~ ^[0-9] ]] && pct_ok "${seven_pct%%.*}"; then
  seven_int=${seven_pct%%.*}
  if (( seven_int >= WEEK_AT )); then
    tone "$seven_int" "$WEEK_AT" 95
    out+="${sep}${R_tone}${I_WEEK}${reset} ${bold}${R_tone}${seven_int}%${reset}"
    # Same rule as the five-hour countdown: nothing to wait for while usable,
    # but once it is this close, when it resets is what decides how to pace.
    [[ $seven_reset =~ ^[0-9]+$ ]] && left_until "$seven_reset" \
      && out+=" ${fainter}${R_left}${reset}"
  fi
fi

printf '%s' "$out"
