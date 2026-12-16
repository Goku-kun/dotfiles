#!/bin/zsh -f
# tests.zsh: end-to-end tests for bin/tmux-pick (rows, previews, copy-mode jumps, both actions, the popup and its keys).
# It runs two tmux servers of its own: the picker's (a tmux wrapper first on PATH adds -L tp-test-<pid> -f /dev/null)
# and a "host" one whose panes run `tmux attach`, so the picker's server has real clients and keys sent to a host pane
# reach it like typing in a terminal. TMUX is unset and kitten is a stub: your tmux server and kitty are never touched.
# usage: zsh -f tests/tmux-pick/tests.zsh
setopt no_unset pipe_fail no_equals
BIN=${0:A:h:h:h}/bin CONF=${0:A:h:h:h}/tmux-conf/.tmux.conf.local
PICK=$BIN/tmux-pick REAL_TMUX=$(whence -p tmux) SOCK=tp-test-$$ HOST=tp-host-$$ SP= HP= pass=0 fail=0
[[ -x $PICK && -x $BIN/wt && -n $REAL_TMUX ]] || { print -ru2 -- "need $PICK, $BIN/wt and tmux"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/tp-test.XXXXXX") || exit 1; T=${T:A}
cleanup() {
  $REAL_TMUX -L $HOST kill-server 2>/dev/null; $REAL_TMUX -L $SOCK kill-server 2>/dev/null
  [[ -n $SP ]] && rm -f -- $SP; [[ -n $HP ]] && rm -f -- $HP; rm -rf -- $T
}
trap cleanup EXIT; trap 'exit 130' INT TERM

ok()    { if [[ "$2" == "$3" ]]; then print -r -- "PASS  $1"; (( ++pass )); else print -r -- "FAIL  $1: got [$2] want [$3]"; (( ++fail )); fi; }
has()   { if [[ "$2" == *"$3"* ]]; then print -r -- "PASS  $1"; (( ++pass )); else print -r -- "FAIL  $1: [$3] not in [$2]"; (( ++fail )); fi; }
hasnt() { if [[ "$2" != *"$3"* ]]; then print -r -- "PASS  $1"; (( ++pass )); else print -r -- "FAIL  $1: [$3] in [$2]"; (( ++fail )); fi; }
tm()  { $T/bin/tmux "$@"; }
th()  { $REAL_TMUX -L $HOST -f /dev/null "$@"; }
p()   { "$PICK" "$@"; }
until_ok() { local i; for i in {1..100}; do eval "$1" && return 0; sleep 0.1; done; return 1; }
screen()  { th capture-pane -p -t "=$1:"; }                 # what the terminal of host session $1 shows
keys()    { th send-keys -t "=$1:" "${@:2}"; }              # typed into that terminal
row()     { p list content | grep -m1 -E -- "$1"; }         # first content row matching a regex
srow()    { p list sessions --client $C1 | awk -F'\t' -v re="$1" '$4 ~ re { print; exit }'; }   # first sessions row by label
wrow()    { p list content | awk -F'\t' '$5 ~ /^W+$/ && length($5) == 450 { print; exit }'; }  # the 450-W wrapped line
popup_open() { [[ $(screen c1) == *' tmux-pick '* ]]; }
session_of() { tm list-clients -F '#{client_name} #{session_name}' | awk -v c="$1" '$1 == c { print $2 }'; }
window_of()  { tm display -p -t "=$1:" '#{window_name}'; }  # a session's current window
copyline()   { tm display -p -t "$1" '#{pane_in_mode}|#{copy_cursor_line}'; }
pane()    { tm display -p -t "$1" '#{pane_id}'; }
field()   { print -r -- "$2" | cut -f$1; }
klog()    { cat $T/kitty.log 2>/dev/null; }
calls()   { grep -c -- " $1" $T/kitty.log 2>/dev/null; }
status_line() { screen $1 | tail -n 1; }
quiet()   { tm send-keys -X -t "$1" cancel 2>/dev/null; true; }   # leave copy mode
cpid()    { tm list-clients -F '#{client_name} #{client_pid}' | awk -v c="$1" '$1 == c { print $2 }'; }

unset TMUX TMUX_PANE KITTY_LISTEN_ON KITTY_WINDOW_ID KITTY_PID WT_KITTY WT_KITTY_SOCKET FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE \
  FZF_DEFAULT_COMMAND TMUX_PICK_HISTORY TMUX_PICK_ENTER TMUX_PICK_WT TMUX_PICK_CLIENT TMUX_PICK_TTY TMUX_PICK_WIDTH TMUX_PICK_HEIGHT
mkdir -p $T/{bin,home}
export HOME=$T/home XDG_CONFIG_HOME=$T/home/.config SHELL=$T/bin/testsh BASH_SILENCE_DEPRECATION_WARNING=1
export PATH=$T/bin:$BIN:$PATH WT_KITTY_TIMEOUT=5 WT_KITTY_SOCKET=unix:$T/kitty.sock   # the stub kitten can be slow on a busy machine

# --- stubs -------------------------------------------------------------------------------------------
print -rl -- '#!/bin/sh' "exec $REAL_TMUX -L $SOCK -f /dev/null \"\$@\"" > $T/bin/tmux
print -rl -- '#!/bin/sh' '[ $# -eq 0 ] && exec /bin/bash --noprofile --norc -i' 'exec /bin/bash --noprofile --norc "$@"' > $T/bin/testsh
print -rl -- '#!/bin/sh' 'echo "$0 $*" >> @T@/real-kitty-called; exit 1' > $T/bin/kitty
cat > $T/bin/kitten <<'EOF'
#!/bin/bash
# stub kitten (as in tests/wt): logs argv; addresses in kitty-live answer. kitty-tabs has a "<window id> <pid>" line per tab;
# launch runs the tab's command (tmux attach) in a throwaway session, so the tab has a real tmux client, and records its pid;
# ls reports each window with that pid and its children as foreground processes
D=@T@
printf '%s\n' "$*" >> "$D/kitty.log"
[ "${1-}" = @ ] && [ "${2-}" = --to ] || { echo "stub kitten: unexpected call: $*" >&2; exit 2; }
to=$3; shift 3
grep -qxF -- "$to" "$D/kitty-live" 2>/dev/null || { echo "Error: connecting to $to: connection refused" >&2; exit 1; }
case ${1-} in
  ls) sep= ; printf '[{"id": 1, "tabs": ['
      while read -r id pid; do
        fg="{\"pid\": $pid}"; for c in $(pgrep -P "$pid" 2>/dev/null); do fg="$fg, {\"pid\": $c}"; done
        printf '%s{"id": %d, "windows": [{"id": %d, "pid": %d, "foreground_processes": [%s]}]}' "$sep" "$id" "$id" "$pid" "$fg"; sep=', '
      done < <(cat "$D/kitty-tabs" 2>/dev/null)
      printf ']}]\n' ;;
  focus-window) [ "${2-}" = --match ] && [[ ${3-} =~ ^id:[0-9]+$ ]] || { echo "stub kitten: focus-window wants --match id:<n>: $*" >&2; exit 2; }
      awk -v i="${3#id:}" '$1 == i { f = 1 } END { exit !f }' "$D/kitty-tabs" 2>/dev/null && exit 0
      echo "Error: No matching windows for expression: ${3-}" >&2; exit 1 ;;
  launch) shift
      while [ $# -gt 0 ]; do case $1 in --cwd|--tab-title|--env|--var) shift 2 ;; --*) shift ;; *) break ;; esac; done
      id=$(( $(cat "$D/kitty-tabs" 2>/dev/null | wc -l) + 1 ))
      "$D/bin/tmux" new-session -d -s "kitty-tab-$id" env -u TMUX -u TMUX_PANE TERM=xterm-256color "$@"
      pid=$("$D/bin/tmux" display -p -t "=kitty-tab-$id:" '#{pane_pid}')
      printf '%s %s\n' "$id" "$pid" >> "$D/kitty-tabs"
      for _ in $(seq 50); do "$D/bin/tmux" list-clients -F '#{client_pid}' | grep -qxF -- "$pid" && break; sleep 0.1; done
      echo "$id" ;;
  *) exit 2 ;;
esac
EOF
sed -i '' "s#@T@#$T#g" $T/bin/*; chmod +x $T/bin/*
print -r -- $WT_KITTY_SOCKET > $T/kitty-live
print -r -- "testing $PICK"

# --- sessions and clients: gamma (oldest, detached), beta, alpha; c2 attaches to beta, then c1 to alpha ------
tm new-session -d -s gamma -n g1 -c $T; sleep 1.1
tm new-session -d -s beta -n b1 -c $T; tm new-window -d -t =beta -n b2 -c $T; tm split-window -d -t =beta:b2 -c $T; sleep 1.1
tm new-session -d -s alpha -n one -c $T; tm new-window -d -t =alpha -n two -c $T
SP=$(tm display -p -t =alpha: '#{socket_path}')
ok "tests run on their own tmux server" "${SP:t}" $SOCK
attach() { th new-session -d -s $1 -x 200 -y 50 "env -u TMUX -u TMUX_PANE TERM=xterm-256color $T/bin/tmux attach -t =$2"; }
attach c2 beta; until_ok "[[ -n \$(tm list-clients -t =beta -F x) ]]"; sleep 1.1
attach c1 alpha; until_ok "[[ -n \$(tm list-clients -t =alpha -F x) ]]"
C1=$(th display -p -t =c1: '#{pane_tty}') C2=$(th display -p -t =c2: '#{pane_tty}') HP=$(th display -p -t =c1: '#{socket_path}')
ok "two real clients" "$(session_of $C1)|$(session_of $C2)" "alpha|beta"
SA=$(tm display -p -t =alpha: '#{session_id}') SB=$(tm display -p -t =beta: '#{session_id}') SG=$(tm display -p -t =gamma: '#{session_id}')
P1=$(pane =alpha:one) P2A=$(pane =beta:b2.0) P2B=$(pane =beta:b2.1) PG=$(pane =gamma:g1)

# --- list sessions -------------------------------------------------------------------------------------
want="+ beta  (2 windows, attached)
    * beta:0 b1  (bash)
      beta:1 b2  (bash)  [2 panes]
  gamma  (1 window)
    * gamma:0 g1  (bash)
* alpha  (2 windows, here)
    * alpha:0 one  (bash)
      alpha:1 two  (bash)"
ok "sessions: most recent first, this client's last, each with its windows" "$(p list sessions --client $C1 | cut -f4)" "$want"
ok "sessions: from c2, alpha leads and beta is last" "$(p list sessions --client $C2 | awk -F'\t' '$1 == "S" { printf "%s|", $4 }')" \
  "+ alpha  (2 windows, attached)|  gamma  (1 window)|* beta  (2 windows, here)|"
ok "sessions: without a client, plain recency" "$(p list sessions | awk -F'\t' '$1 == "S" { printf "%s ", $2 }')" "$SA $SB $SG "
ok "sessions: rows are kind, target, empty line field" "$(p list sessions --client $C1 | sed -n '1p;3p' | cut -f1-3)" "S	$SB	
W	$SB:$(tm display -p -t =beta:b2 '#{window_id}')	"

# --- pane contents -------------------------------------------------------------------------------------
tm send-keys -t $P1 "printf 'needle-%s-one\\n' unique; seq -f 'hist-%g' 1 300; printf 'tab\\there\\n'; printf 'W%.0s' \$(seq 1 450); echo; echo done-one" Enter
tm send-keys -t $P2B "printf 'needle-%s-split\\n' unique" Enter
tm send-keys -t $PG "printf 'needle-%s-gamma\\n' unique" Enter
until_ok "tm capture-pane -p -t $P1 | grep -q '^done-one'" && until_ok "tm capture-pane -p -t $PG | grep -q '^needle-unique-gamma'"
R1=$(row $'\tneedle-unique-one$')
ok "content: row is C, pane target, line, location, text" "$(field 1,2,4,5 $R1)" "C	$SA:$(tm display -p -t $P1 '#{window_id}').$P1	alpha:0.0	needle-unique-one"
ok "content: the line is counted from the top of the history" "$(field 3 $R1)" \
  "$(tm capture-pane -p -S - -t $P1 | grep -n -m1 '^needle-unique-one$' | cut -d: -f1 | awk '{ print $1 - 1 }')"
ok "content: newest first" "$(p list content | grep -n -E $'\thist-(299|300)$' | cut -f5 | paste -sd' ' -)" "hist-300 hist-299"
ok "content: a wrapped line is one row" "$(p list content | awk -F'\t' '$5 ~ /^W+$/ { print length($5) }')" 450
ok "content: tabs are kept in the text" "$(row $'\ttab\there$' | cut -f5-)" $'tab\there'
ok "content: blank lines are dropped" "$(p list content | awk -F'\t' '$5 !~ /[^ ]/' | wc -l | tr -d ' ')" 0
ok "content: every pane is listed" "$(p list content | cut -f2 | sed 's/.*\.//' | sort -u | paste -sd' ' -)" \
  "$(tm list-panes -a -F '#{pane_id}' | sort -u | paste -sd' ' -)"
ok "content: the pane running the picker (TMUX_PANE) is left out" "$(TMUX_PANE=$P1 p list content | grep -c "\\.$P1	")" 0
ok "content: so is the pane on the picker's tty" "$(TMUX_PICK_TTY=$(tm display -p -t $P1 '#{pane_tty}') p list content | grep -c "\\.$P1	")" 0
ok "content: the whole history by default (5000 lines)" "$(row $'\thist-1$' | cut -f5)" hist-1
ok "content: TMUX_PICK_HISTORY caps the history lines per pane" \
  "$(TMUX_PICK_HISTORY=100 p list content | grep -c $'\thist-1$')|$(TMUX_PICK_HISTORY=100 p list content | grep -c $'\thist-300$')" "0|1"
mkdir -p $T/flaky   # a tmux whose chained capture of several panes fails halfway, like when a pane closes meanwhile
print -rl -- '#!/bin/sh' 'n=0; for a in "$@"; do [ "$a" = capture-pane ] && n=$((n + 1)); done' \
  "[ \$n -gt 1 ] && { printf '\\037\$9:@9.%%9\\t0\\tjunk:0.0\\n0 - partial-junk\\n'; exit 1; }" "exec $T/bin/tmux \"\$@\"" > $T/flaky/tmux
chmod +x $T/flaky/tmux
ok "the flaky tmux fails with partial output" "$($T/flaky/tmux capture-pane -p \; capture-pane -p | grep -c partial-junk; print $pipestatus[1])" "1
1"
ok "content: a chained capture that fails is redone pane by pane, nothing of it shown" \
  "$(PATH=$T/flaky:$PATH p list content | cksum)|$(PATH=$T/flaky:$PATH p list content | grep -c partial-junk)" "$(p list content | cksum)|0"
ok "content: TMUX_PICK_HISTORY=0 searches only the screen" "$(TMUX_PICK_HISTORY=0 p list content | grep -c -E $'\thist-(1|200)$')" 0

# --- mode switch and header -------------------------------------------------------------------------------
M=$(FZF_PROMPT='sessions> ' p mode)
has "mode: from sessions to content" "$M" "change-prompt(content> )+change-header["
has "mode: reloads the content rows" "$M" "+reload:'$PICK' list content"
ok "mode: content header has the keys and the copy-mode note" "${${M#*change-header\[}%%\]*}" "enter: switch here · ctrl-t: kitty tab
ctrl-s: sessions · ctrl-r: refresh
opens in copy mode on the line (q leaves it)
full-screen apps (claude, nvim): screen only"
has "mode: the cap note when it applies" "$(FZF_PROMPT='sessions> ' TMUX_PICK_HISTORY=100 p mode)" $'screen only\nhistory capped at 100 lines per pane (TMUX_PICK_HISTORY)]'
has "mode: back to sessions" "$(FZF_PROMPT='content> ' p mode)" $'change-prompt(sessions> )+change-header[enter: switch here · ctrl-t: kitty tab\nctrl-s: search pane content · ctrl-r: refresh]'
has "mode same: reloads the current mode" "$(FZF_PROMPT='content> ' p mode same)" "reload:'$PICK' list content"
has "TMUX_PICK_ENTER=tab: header swaps the keys" "$(FZF_PROMPT='content> ' TMUX_PICK_ENTER=tab p mode)" "enter: kitty tab · ctrl-t: switch here"

# --- preview ----------------------------------------------------------------------------------------------
E=$'\e'
PV=$(FZF_PREVIEW_LINES=7 p preview "$(row $'\thist-150$')")
ok "preview (content): header names the pane" "${PV%%$'\n'*}" "${E}[1malpha:0.0 one · bash${E}[0m"
ok "preview (content): the hit and two lines either side, only the hit marked" "$(print -r -- $PV | sed 1d | sed "s/$E\\[[0-9;]*m//g")" "  hist-148
  hist-149
▶ hist-150
  hist-151
  hist-152"
ok "preview (content): every line resets colours" "$(print -r -- $PV | grep -vc $'\e\\[0m$')" 0
ok "preview (content): at the top of the history, the lines below it" "$(FZF_PREVIEW_LINES=7 p preview $R1 | sed 1d | sed "s/$E\\[[0-9;]*m//g" | tail -n 3)" "▶ needle-unique-one
  hist-1
  hist-2"
ok "preview (content): every row of a wrapped hit is marked" "$(FZF_PREVIEW_LINES=8 p preview "$(wrow)" | grep -c '▶')" 3
PV=$(FZF_PREVIEW_LINES=5 p preview "$(srow ' alpha:0 one ')")
ok "preview (window): header names the window, command and path" "${PV%%$'\n'*}" "${E}[1malpha:0 one · bash · $T${E}[0m"
ok "preview (window): the last rows of its active pane down to the prompt, colours reset" \
  "$(print -r -- $PV | sed 1d | wc -l | tr -d ' ')|$(print -r -- $PV | tail -n 2)" "4|done-one${E}[0m
bash-3.2\$${E}[0m"
has "preview (session): its current window's active pane" "$(p preview "$(srow '^  gamma ')")" "${E}[1mgamma:0 g1 · bash · $T"
PV=$(FZF_PREVIEW_LINES=10 p preview "$(srow ' beta:1 b2 ')")
ok "preview (window with 2 panes): each pane under its own header, the active one first" \
  "$(print -r -- $PV | grep -F "${E}[1m" | sed "s/$E\\[[0-9;]*m//g" | cut -d' ' -f1 | paste -sd' ' -)" "beta:1.0 beta:1.1"
ok "preview (window with 2 panes): fits the preview" "$(( $(print -r -- $PV | wc -l) <= 10 ))" 1
ok "preview: a gone target says so" "$(p preview "$(print -r -- $'W\t$1:@999\t\t    gone:9 x')")" "Gone: gone:9 x (ctrl-r refreshes the list)"

# --- go here: switches this client only; window and pane targets; copy mode on the hit -----------------------
tm switch-client -c $C2 -t =alpha
p go here $C1 "$(srow ' beta:1 b2 ')"
ok "go here (window): this client switched to the window" "$(session_of $C1)|$(window_of beta)" "beta|b2"
ok "go here: the other client on that session stayed" "$(session_of $C2)" alpha
ok "go here (window): no copy mode" "$(copyline $P2A | cut -d'|' -f1)" 0
p go here $C1 "$(row $'\tneedle-unique-split$')"
ok "go here (content): the pane of the hit is selected" "$(tm display -p -t =beta:b2 '#{pane_id}')" $P2B
ok "go here (content): copy mode on the matched line" "$(copyline $P2B)" "1|needle-unique-split"
quiet $P2B
p go here $C1 $R1
ok "go here (content, top of the history): back to alpha, copy mode on the line" "$(session_of $C1)|$(copyline $P1)" "alpha|1|needle-unique-one"
quiet $P1
p go here $C1 "$(row $'\thist-150$')"
ok "go here (content, mid history): the line is centred" "$(copyline $P1)|$(tm display -p -t $P1 '#{copy_cursor_y}')" \
  "1|hist-150|$(( $(tm display -p -t $P1 '#{pane_height}') / 2 ))"
quiet $P1
p go here $C1 "$(wrow)"
ok "go here (wrapped line): cursor on its first row" "$(copyline $P1)" "1|$(printf 'W%.0s' {1..200})"
quiet $P1
p go here $C1 "$(row $'\ttab\there$')"
ok "go here (tabs): lands on the line" "$(copyline $P1)" $'1|tab\there'
quiet $P1

# history-limit trims the top while output arrives: positions shift, so the line is found by searching for it
tm new-window -d -t =gamma -n lim -c $T; PL=$(pane =gamma:lim); tm set -p -t $PL history-limit 50
tm send-keys -t $PL "seq -f 'lim-%g' 1 100" Enter; until_ok "tm capture-pane -p -t $PL | grep -q '^lim-100'"
RL90=$(row $'\tlim-90$') RL40=$(row $'\tlim-40$')
ok "content: lim-40 is in the history of the pane with history-limit 50" "$(tm display -p -t $PL '#{history_limit}')|$(field 5 $RL40)" "50|lim-40"
tm send-keys -t $PL "seq -f 'more-%g' 1 30" Enter; until_ok "tm capture-pane -p -t $PL | grep -q '^more-30'"
has "preview: says when the pane moved on" "$(FZF_PREVIEW_LINES=7 p preview $RL90)" "The pane has moved on since the list was made"
ok "content: trimming moved lim-90 away from its listed position" "$([[ $(field 3 $RL90) != $(field 3 "$(row $'\tlim-90$')") ]] && print moved)" moved
p go here $C1 $RL90
ok "go here (history trimmed since): found by searching" "$(session_of $C1)|$(copyline $PL)" "gamma|1|lim-90"
quiet $PL
tm send-keys -t $PL "seq -f 'flood-%g' 1 200" Enter; until_ok "tm capture-pane -p -t $PL | grep -q '^flood-200'"
p go here $C1 $RL40
ok "go here (line gone from the history): copy mode left" "$(copyline $PL | cut -d'|' -f1)" 0
until_ok "[[ \$(status_line c1) == *'tmux-pick: that line has left the history of gamma:1.0'* ]]"
has "go here (line gone): says so on this client" "$(status_line c1)" "tmux-pick: that line has left the history of gamma:1.0"
hasnt "go here (line gone): not on the other client" "$(status_line c2)" "tmux-pick:"
p go here $C1 "$(print -r -- $'S\t$999\t\t  ghost  (1 window)')"
ok "go here (gone session): stays put" "$(session_of $C1)" gamma

# the line's own text decides, not a line that starts with it or contains it (history trimmed since the list was made)
tm new-session -d -s eps -n trim -c $T; PT=$(pane =eps:trim); tm set -p -t $PT history-limit 100
tm send-keys -t $PT "seq -f 'pad-%g' 1 120; echo 'git push --force'; for i in \$(seq 20); do echo 'git push'; done; echo 'int x = 5;'; echo id-7; seq -f 'pad2-%g' 1 30" Enter
until_ok "tm capture-pane -p -t $PT | grep -q '^pad2-30'"
RF=$(row $'\tgit push --force$') R7=$(row $'\tid-7$') RX=$(row $'\tint x = 5;$')
tm send-keys -t $PT "seq -f 'pad3-%g' 1 12; echo id-77; echo 'int x = 5 + y;'" Enter; until_ok "tm capture-pane -p -t $PT | grep -q '^int x = 5 + y;'"
ok "trimming moved git push --force from its listed position" "$([[ $(field 3 $RF) != $(field 3 "$(row $'\tgit push --force$')") ]] && print moved)" moved
PV=$(FZF_PREVIEW_LINES=7 p preview $RF)
ok "preview (a line that only starts the text there): moved on, nothing marked" "${${PV#*$'\n'}%%$'\n'*}|$(print -r -- $PV | grep -c '▶')" \
  "The pane has moved on since the list was made (ctrl-r refreshes); enter searches for the line.|0"
ok "preview (moved on): fits the preview" "$(print -r -- $PV | wc -l | tr -d ' ')" 7
p go here $C1 $RF; ok "go here: git push --force, not the git push now at its position" "$(copyline $PT)" "1|git push --force"; quiet $PT
p go here $C1 $R7; ok "go here: id-7, not the newer id-77" "$(copyline $PT)" "1|id-7"; quiet $PT
p go here $C1 $RX; ok "go here: a line ending in ;, not the newer longer one" "$(copyline $PT)" "1|int x = 5;"; quiet $PT

# a pane already in copy mode shows a copy made when it entered it: the jump remakes it, so newer lines are found too
tm new-window -d -t =eps -n late -c $T; PLT=$(pane =eps:late)
tm send-keys -t $PLT "seq -f 'old-%g' 1 100; sleep 1.5; seq -f 'late-%g' 1 5" Enter; until_ok "tm capture-pane -p -t $PLT | grep -q '^old-100'"
tm copy-mode -t $PLT; tm send-keys -X -t $PLT page-up
until_ok "tm capture-pane -p -t $PLT | grep -q '^late-5'"
p go here $C1 "$(row $'\tlate-3$')"
ok "go here (pane already in copy mode, line printed after that): copy mode on the line" "$(copyline $PLT)" "1|late-3"
quiet $PLT

# --- go tab: kitty focus / launch / fallback via wt tab ------------------------------------------------------
tm switch-client -c $C1 -t =alpha; tm switch-client -c $C2 -t =beta; tm select-window -t =beta:b2
print -r -- "1 $(cpid $C2)" > $T/kitty-tabs; : > $T/kitty.log   # c2 plays the kitty tab showing beta
p go tab $C1 "$(srow ' beta:0 b1 ')"
ok "go tab (window, tab open): focuses the window whose tmux client shows the session" "$(klog | grep -v ' ls$')" "@ --to unix:$T/kitty.sock focus-window --match id:1"
ok "go tab: selects the window there, this client stays" "$(window_of beta)|$(session_of $C1)" "b1|alpha"
: > $T/kitty.log
p go tab $C1 "$(row $'\tneedle-unique-gamma$')"
ok "go tab (content, no tab yet): launches one on the session" "$(klog | grep ' launch ')" \
  "@ --to unix:$T/kitty.sock launch --type=tab --cwd $T --tab-title gamma --env TMUX= --env TMUX_PANE= $T/bin/tmux -S $SP attach-session -t =gamma:"
ok "go tab (content): the hit's window was selected first" "$(window_of gamma)" g1
ok "go tab (content): copy mode on the line" "$(copyline $PG)" "1|needle-unique-gamma"
ok "go tab: this client stayed" "$(session_of $C1)" alpha
quiet $PG
tm new-window -d -t =beta -n gone -c $T; PGN=$(pane =beta:gone); tm set -p -t $PGN history-limit 50
tm send-keys -t $PGN "echo vanishing-line; seq -f 'v-%g' 1 30" Enter; until_ok "tm capture-pane -p -t $PGN | grep -q '^v-30'"
RV=$(row $'\tvanishing-line$')
tm send-keys -t $PGN "seq -f 'w-%g' 1 200" Enter; until_ok "tm capture-pane -p -t $PGN | grep -q '^w-200'"
p go tab $C1 $RV
until_ok "[[ \$(status_line c2) == *'tmux-pick: that line has left the history'* ]]"
has "go tab (line gone): says so in the kitty tab it went to" "$(status_line c2)" "tmux-pick: that line has left the history of beta:2.0"
hasnt "go tab (line gone): not on this client" "$(status_line c1)" "history of beta:2.0"
tm new-session -d -s delta -n d1 -c $T; tm new-window -d -t =delta -n d2 -c $T; : > $T/kitty.log
mkdir -p $T/ps-none $T/ps-kitty   # what wt sees running: no kitty, or a kitty (without remote control: the socket is dead)
print -rl -- '#!/bin/sh' 'exit 0' > $T/ps-none/ps; print -rl -- '#!/bin/sh' 'echo /Applications/kitty.app/Contents/MacOS/kitty' > $T/ps-kitty/ps
chmod +x $T/ps-none/ps $T/ps-kitty/ps
PATH=$T/ps-none:$PATH WT_KITTY_SOCKET=unix:$T/dead p go tab $C1 "$(srow ' delta:1 d2 ')"
ok "go tab (no kitty socket): falls back to switching this client" "$(session_of $C1)|$(window_of delta)|$(session_of $C2)" "delta|d2|beta"
ok "go tab (no kitty socket): no focus/launch" "$(calls focus-window)|$(calls launch)" "0|0"
until_ok "[[ \$(status_line c1) == *'switched this client'* ]]"
ok "go tab (no kitty socket): says why on this client, briefly" "$(status_line c1 | sed 's/ *$//')" "tmux-pick: no kitty remote-control socket (see wt help); switched this client"
tm switch-client -c $C1 -t =alpha
PATH=$T/ps-kitty:$PATH WT_KITTY_SOCKET=unix:$T/dead p go tab $C1 "$(srow ' delta:1 d2 ')"
until_ok "[[ \$(status_line c1) == *'reopen kitty'* ]]"
ok "go tab (kitty without remote control): the hint first, well within the status line" "$(status_line c1 | sed 's/ *$//')" \
  "tmux-pick: kitty has no remote control yet (quit and reopen kitty once); switched this client"
ok "go tab (gone session): nothing happens" "$(p go tab $C1 "$(print -r -- $'S\t$999\t\t  ghost  (1 window)')"; session_of $C1)" delta
tm new-session -d -s ep.v2 -n e1 -c $T; tm new-window -d -t =ep.v2: -n e2 -c $T; : > $T/kitty.log   # tmux 3.7 keeps the dot
p go tab $C1 "$(srow ' ep.v2:1 e2 ')"
ok "go tab (a session named with a dot, no tab yet): launches one on it" "$(klog | grep ' launch ')" \
  "@ --to unix:$T/kitty.sock launch --type=tab --cwd $T --tab-title ep.v2 --env TMUX= --env TMUX_PANE= $T/bin/tmux -S $SP attach-session -t =ep.v2:"
until_ok "[[ -n \$(tm list-clients -t =ep.v2: -F x) ]]"
ok "go tab (dotted name): the tab's client is on the window, this client stays" "$(window_of ep.v2)|$(session_of $C1)" "e2|delta"
: > $T/kitty.log; p go tab $C1 "$(srow ' ep.v2:0 e1 ')"
ok "go tab (dotted name, tab open): focuses it, no second tab" "$(calls focus-window)|$(calls launch)|$(window_of ep.v2)" "1|0|e1"
PATH=$T/ps-none:$PATH WT_KITTY_SOCKET=unix:$T/dead p go tab $C1 "$(srow ' ep.v2:1 e2 ')"
ok "go tab (dotted name, no kitty socket): switches this client" "$(session_of $C1)|$(window_of ep.v2)" "ep.v2|e2"
tm switch-client -c $C1 -t =alpha; tm kill-session -t =ep.v2:

# --- the popup, through the real bindings in .tmux.conf.local ---------------------------------------------
grep -E '^bind .*tmux-pick popup' $CONF > $T/bindings.conf
ok "config: prefix S and M-s open the picker, each #!important" "$(awk '{ print $2, $3, $NF }' $T/bindings.conf | paste -sd'|' -)" "S run-shell #!important|-n M-s #!important"
tm source-file $T/bindings.conf
ok "bindings load" "$(tm list-keys | grep -cE '^bind-key +-T prefix +S +run-shell -b .*tmux-pick popup')|$(tm list-keys | grep -cE '^bind-key +-T root +M-s +run-shell -b .*tmux-pick popup')" "1|1"
tm switch-client -c $C1 -t =alpha:one; tm select-pane -t $P1
keys c1 M-s
until_ok "[[ \$(screen c1) == *'sessions> '* ]]"
has "M-s: popup on this client with the sessions list" "$(screen c1)" "sessions> "
hasnt "M-s: not on the other client" "$(screen c2)" "sessions> "
has "popup: header lists the keys" "$(screen c1)" "enter: switch here · ctrl-t: kitty tab"
has "popup: header, second line" "$(screen c1)" "ctrl-s: search pane content · ctrl-r: refresh"
keys c1 -l "'gamma:0"; until_ok "[[ \$(screen c1) == *'gamma:0 g1 · bash'* ]]"
has "popup: preview of the selected window" "$(screen c1)" "gamma:0 g1 · bash"
tm send-keys -t $PG 'echo live-preview-marker' Enter
until_ok "[[ \$(screen c1) == *live-preview-marker* ]]"
has "popup: the preview is live" "$(screen c1)" live-preview-marker
keys c1 C-u; keys c1 -l "'needle-unique-split"; keys c1 C-s
until_ok "[[ \$(screen c1) == *'content> '* ]]"
has "ctrl-s: content mode, query kept" "$(screen c1)" "content> 'needle-unique-split"
until_ok "[[ \$(screen c1) == *'opens in copy mode on the line'* ]]"
has "content mode: header changed" "$(screen c1)" "opens in copy mode on the line (q leaves it)"
until_ok "[[ \$(screen c1) == *'▶ needle-unique-split'* ]]"
has "content mode: one hit, previewed" "$(screen c1)" " 1/"
keys c1 C-u; keys c1 -l "'full-screen apps"
until_ok "[[ \$(screen c1) == *\"content> 'full-screen apps\"*' 0/'* ]]"
has "content mode: the popup itself is not searched" "$(screen c1)" " 0/"
keys c1 M-s; until_ok "[[ \$(screen c1) == *'sessions> '* ]]"
has "alt-s: back to sessions" "$(screen c1)" "sessions> 'full-screen apps"
keys c1 C-s; until_ok "[[ \$(screen c1) == *'content> '* ]]"
keys c1 C-u; keys c1 -l "'needle-unique-split"; until_ok "[[ \$(screen c1) == *'▶ needle-unique-split'* ]]"; sleep 0.3
keys c1 Enter
until_ok "! popup_open" && until_ok "[[ \$(session_of $C1) == beta ]]"
ok "enter (content): popup closed, this client on the hit's pane in copy mode" "$(session_of $C1)|$(tm display -p -t =beta:b2 '#{pane_id}')|$(copyline $P2B)" \
  "beta|$P2B|1|needle-unique-split"
quiet $P2B
tm switch-client -c $C1 -t =alpha
keys c1 C-b S; until_ok "[[ \$(screen c1) == *'sessions> '* ]]"
has "prefix S: opens the picker too" "$(screen c1)" "sessions> "
keys c1 -l "'beta:0"; until_ok "[[ \$(screen c1) == *'beta:0 b1 · bash'* ]]"; sleep 0.3; : > $T/kitty.log; keys c1 C-t
until_ok "! popup_open" && until_ok "[[ -n \$(calls focus-window) && \$(calls focus-window) -gt 0 ]]"
ok "ctrl-t: the kitty tab of the session is focused, this client stays" "$(calls focus-window)|$(session_of $C1)" "1|alpha"
tm set-environment -g TMUX_PICK_ENTER tab
keys c1 M-s; until_ok "[[ \$(screen c1) == *'sessions> '* ]]"
has "set-environment -g TMUX_PICK_ENTER tab reaches the popup" "$(screen c1)" "enter: kitty tab · ctrl-t: switch here"
keys c1 Escape; until_ok "! popup_open"; tm set-environment -gu TMUX_PICK_ENTER
keys c1 M-s; until_ok "[[ \$(screen c1) == *'sessions> '* ]]"; keys c1 Escape
until_ok "! popup_open"
ok "esc: closes the popup, nothing switched" "$(popup_open && print open || print closed)|$(session_of $C1)" "closed|alpha"

ok "real kitty never called" "$([[ -e $T/real-kitty-called ]] && print called || print never)" never
print -r -- "$pass passed, $fail failed"
(( fail == 0 && pass > 0 ))
