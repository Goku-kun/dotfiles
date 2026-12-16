#!/bin/zsh -f
# tests.zsh: end-to-end tests for bin/wt (session layout, kickoff prompts, kitty tabs, fallbacks).
# wt runs on a throwaway repo (bare origin, `git config wt.root`) against its own tmux server: a tmux
# wrapper first on PATH adds -L wt-test-<pid> -f /dev/null, and TMUX is unset. kitten, gh, nvim and the
# agent commands are stubs, so it never touches your tmux server, your kitty, or a real claude.
# usage: zsh -f tests/wt/tests.zsh   (WT_BIN=<path> tests another copy of wt)
setopt no_unset pipe_fail no_equals   # no_equals: tmux "-t =name" targets
zmodload zsh/datetime
WT=${WT_BIN:-${0:A:h:h:h}/bin/wt} TPL=${WT_TEST_TEMPLATES:-${0:A:h:h:h}/claude/wt-kickoff}
REAL_TMUX=$(whence -p tmux) SOCK=wt-test-$$ LIVE_TMP=/tmp/kitty-wttest-$$ SP= pass=0 fail=0
[[ -x $WT && -n $REAL_TMUX ]] || { print -ru2 -- "need $WT and tmux"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/wt-test.XXXXXX") || exit 1; T=${T:A}
cleanup() { $REAL_TMUX -L $SOCK kill-server 2>/dev/null; [[ -n $SP ]] && rm -f -- $SP; rm -f -- $LIVE_TMP; rm -rf -- $T; }
trap cleanup EXIT; trap 'exit 130' INT TERM

ok()  { if [[ "$2" == "$3" ]]; then print -r -- "PASS  $1"; (( ++pass )); else print -r -- "FAIL  $1: got [$2] want [$3]"; (( ++fail )); fi; }
has() { if [[ "$2" == *"$3"* ]]; then print -r -- "PASS  $1"; (( ++pass )); else print -r -- "FAIL  $1: [$3] not in [$2]"; (( ++fail )); fi; }
w()   { OUT=$(cd $T/repo && "$WT" "$@" 2>&1); }   # run wt from the primary; output in OUT
tm()  { $T/bin/tmux "$@"; }
windows() { tm list-windows -t "=$1" -F '#{window_name}' | paste -sd' ' -; }
active()  { tm display -p -t "=$1:" '#{window_name}'; }
current() { tm display -p -t "=$1:$2" '#{pane_current_command}'; }
typed()   { tm capture-pane -p -J -t "=${1}:claude" | tr -d '\n'; }
klog()    { cat $T/kitty.log 2>/dev/null; }
kwin()    { local p; p=$(tm list-clients -t "=$1" -F '#{client_pid}' | head -n 1); awk -v p="$p" '$2 == p { print $1; exit }' $T/kitty-tabs; }   # stub tab of a session
calls()   { grep -c -- " $1" $T/kitty.log 2>/dev/null; }
until_ok() { local i; for i in {1..100}; do eval "$1" && return 0; sleep 0.1; done; return 1; }
render() { local t=$(<$1) kv; shift; for kv in "$@"; do t=${t//"{{${kv%%=*}}}"/${kv#*=}}; done; print -r -- $t; }
gitdir() { git -C $1 rev-parse --absolute-git-dir; }

unset TMUX TMUX_PANE KITTY_LISTEN_ON KITTY_WINDOW_ID KITTY_PID WT_AGENT WT_KITTY WT_KITTY_SOCKET WT_KICKOFF_DIR WT_ROOT_BASE WT_AGENT_CMD
for v in ${${(f)"$(env)"}%%=*}; do [[ $v == CLAUDE* ]] && unset $v; done
mkdir -p $T/{bin,home,agent,repo}
export HOME=$T/home XDG_CONFIG_HOME=$T/home/.config GIT_CONFIG_NOSYSTEM=1 SHELL=$T/bin/testsh BASH_SILENCE_DEPRECATION_WARNING=1
export GIT_AUTHOR_NAME=wt-test GIT_AUTHOR_EMAIL=wt-test@localhost GIT_COMMITTER_NAME=wt-test GIT_COMMITTER_EMAIL=wt-test@localhost
export PATH=$T/bin:$PATH WT_KITTY_TIMEOUT=5 WT_KITTY_SOCKET=unix:$T/kitty.sock   # the stub kitten can be slow on a busy machine

# --- stubs -------------------------------------------------------------------------------------------
print -rl -- '#!/bin/sh' "exec $REAL_TMUX -L $SOCK -f /dev/null \"\$@\"" > $T/bin/tmux
print -rl -- '#!/bin/sh' 'exec /bin/bash --noprofile --norc -i' > $T/bin/testsh
print -rl -- '#!/bin/sh' 'exec sleep 600' > $T/bin/nvim
print -rl -- '#!/bin/sh' 'echo "$0 $*" >> @T@/real-kitty-called; exit 1' > $T/bin/kitty
cat > $T/bin/kitten <<'EOF'
#!/bin/bash
# stub kitten: logs argv; addresses in kitty-live answer, kitty-hang ones hang. kitty-tabs has a "<window id> <pid>" line per
# tab. launch runs the tab's command (tmux attach) in a throwaway tmux session, so the tab has a real tmux client, and records
# that pid; ls reports it as the window's pid with its child processes as foreground ones (like a tmux attach typed into a shell)
D=@T@
printf '%s\n' "$*" >> "$D/kitty.log"
[ "${1-}" = @ ] && [ "${2-}" = --to ] || { echo "stub kitten: unexpected call: $*" >&2; exit 2; }
to=$3; shift 3
if grep -qxF -- "$to" "$D/kitty-hang" 2>/dev/null; then exec sleep 30; fi
grep -qxF -- "$to" "$D/kitty-live" 2>/dev/null || { echo "Error: connecting to $to: connection refused" >&2; exit 1; }
case ${1-} in
  ls) sep= ; printf '[{"id": 1, "is_focused": true, "tabs": ['
      while read -r id pid; do
        fg="{\"pid\": $pid}"; for c in $(pgrep -P "$pid" 2>/dev/null); do fg="$fg, {\"pid\": $c}"; done
        printf '%s{"id": %d, "title": "t%d", "windows": [{"id": %d, "pid": %d, "foreground_processes": [%s]}]}' "$sep" "$id" "$id" "$id" "$pid" "$fg"; sep=', '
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
cat > $T/bin/gh <<'EOF'
#!/bin/bash
D=@T@
printf '%s\n' "$*" >> "$D/gh.log"
case "${1-} ${2-} ${3-}" in
  "pr view 42"|"pr view https://github.com/acme/repo/pull/42")
    json='{"number": 42, "headRefName": "feature/ABC-77-pr-branch", "title": "ABC-88: Fix the thing", "url": "https://github.com/acme/repo/pull/42"}' ;;
  "pr view 43")
    json='{"number": 43, "headRefName": "feature/ABC-1234-utf8-bom", "title": "Support UTF-8 BOM in CSV export (ABC-1234)", "url": "https://github.com/acme/repo/pull/43"}' ;;
  *) echo "no pull requests found" >&2; exit 1 ;;
esac
q=; while [ $# -gt 0 ]; do case $1 in -q|--jq) q=$2; shift ;; esac; shift; done
if [ -n "$q" ]; then printf '%s\n' "$json" | jq -r "$q"; else printf '%s\n' "$json"; fi
EOF
cat > $T/bin/agent-stub <<'EOF'
#!/usr/bin/perl
# stub agent: records its command name, argument count and first argument under agent/<cwd name>, then waits
use Cwd; use File::Basename;
my ($name) = getcwd() =~ m{([^/]+)$};
my $p = "@T@/agent/$name";
open my $f, '>', "$p.cmd" or die; print $f basename($0); close $f;
open $f, '>', "$p.argc" or die; print $f scalar(@ARGV); close $f;
open $f, '>', "$p.tmp" or die; print $f ($ARGV[0] // ''); close $f;
rename "$p.tmp", $p;
sleep 600;
EOF
cp $T/bin/agent-stub $T/bin/claude; cp $T/bin/agent-stub $T/bin/claude-work   # the default agent and a config file's
sed -i '' "s#@T@#$T#g" $T/bin/*; chmod +x $T/bin/*
print -r -- $WT_KITTY_SOCKET > $T/kitty-live

# --- repo: primary checkout + bare origin --------------------------------------------------------------
git init -q --bare $T/origin.git
git -C $T/repo init -q -b main
print hello > $T/repo/README.md
git -C $T/repo add -A && git -C $T/repo commit -qm init
git -C $T/repo remote add origin $T/origin.git
git -C $T/repo push -q -u origin main main:refs/heads/release/v1.0 main:refs/heads/feature/ABC-77-pr-branch \
  main:refs/heads/feature/ABC-1234-utf8-bom
git -C $T/repo remote set-head origin main >/dev/null
git -C $T/repo config wt.root $T/wt
print -r -- "testing $WT"

# --- wt new: layout, agent kickoff, kitty tab -----------------------------------------------------------
export WT_AGENT_CMD=$T/bin/agent-stub
S=feature-ABC-1234-kitty-tabs D=$T/wt/feature-ABC-1234-kitty-tabs
w new feature/ABC-1234-kitty-tabs; ok "new: exits 0" $? 0
SP=$(tm display -p '#{socket_path}')
ok "tests run on their own tmux server" "${SP:t}" $SOCK
ok "new: windows nvim, shell, claude in order" "$(windows $S)" "nvim shell claude"
ok "new: claude window is selected" "$(active $S)" claude
ok "new: wt's boot placeholder session is gone" "$(tm has-session -t =__wt_boot 2>/dev/null && print left || print gone)" gone
until_ok "[[ -e $T/agent/$S ]]"
G=$(gitdir $D)
want=$(render $TPL/new.md BRANCH=feature/ABC-1234-kitty-tabs BASE=origin/main WORKTREE=$D TICKET=ABC-1234)
ok "new: agent got the rendered new prompt as one argument" "$(<$T/agent/$S.argc)|$(<$T/agent/$S)" "1|$want"
has "new: prompt has the ticket key" "$(<$T/agent/$S)" $'\n- Ticket: ABC-1234\n'
has "new: prompt has branch and base" "$(<$T/agent/$S)" "- Branch: feature/ABC-1234-kitty-tabs (based on origin/main)"
ok "new: no placeholder left" "$(grep -c '{{' $G/wt-kickoff.md)" 0
ok "new: rendered prompt saved in the worktree's git dir" "$(<$G/wt-kickoff.md)" "$(<$T/agent/$S)"
has "new: agent command typed into the claude window" "$(typed $S)" "$T/bin/agent-stub \"\$(cat '$G/wt-kickoff.md')\""
ok "new: kitty: probe, launch tab (no client shows the session yet)" "$(klog)" "@ --to unix:$T/kitty.sock ls
@ --to unix:$T/kitty.sock launch --type=tab --cwd $D --tab-title ABC-1234 --env TMUX= --env TMUX_PANE= $T/bin/tmux -S $SP attach-session -t =$S:"
has "new: reports the tab" "$OUT" "opened kitty tab ABC-1234 (tmux session $S)"
ok "new: no attach/switch fallback" "${OUT//*session ready*/fallback}" "$OUT"

# --- wt go: focus the existing tab ---------------------------------------------------------------------
: > $T/kitty.log
w go feature/ABC-1234-kitty-tabs; ok "go: exits 0" $? 0
ok "go: focuses the window whose tmux client shows the session, launches nothing" "$(calls focus-window)|$(calls launch)|$(klog | tail -n 1)" \
  "1|0|@ --to unix:$T/kitty.sock focus-window --match id:$(kwin $S)"
has "go: reports the focus" "$OUT" "focused the kitty tab of tmux session $S"

# --- the tab's client switched to another session: untag that tab, open a new one --------------------------
tm new-session -d -s elsewhere -c $T
tm switch-client -c "$(tm list-clients -t =$S -F '#{client_name}' | head -n 1)" -t =elsewhere
: > $T/kitty.log
w go feature/ABC-1234-kitty-tabs; ok "switched tab: exits 0" $? 0
ok "switched tab: not focused (it shows another session now); a new tab is launched" "$(calls focus-window)|$(calls launch)" "0|1"
has "switched tab: reports the new tab" "$OUT" "opened kitty tab ABC-1234 (tmux session $S)"
: > $T/kitty.log
w tab elsewhere; ok "switched tab: is the tab of the session it switched to" "$?|$(klog | grep -v ' ls$')|${OUT##*$'\n'}" \
  "0|@ --to unix:$T/kitty.sock focus-window --match id:1|focused"
ktty() { tm display -p -t "=kitty-tab-$1:" '#{pane_tty}'; }   # the tmux client of stub tab <n>
tm switch-client -c $(ktty 1) -t =$S; tm switch-client -c $(ktty 2) -t =elsewhere; : > $T/kitty.log
w go feature/ABC-1234-kitty-tabs; ok "tabs that swapped sessions: go focuses the one showing it now" "$?|$(klog | grep -v ' ls$')" "0|@ --to unix:$T/kitty.sock focus-window --match id:1"
: > $T/kitty.log
w tab elsewhere; ok "tabs that swapped sessions: so does tab" "$?|$(klog | grep -v ' ls$')" "0|@ --to unix:$T/kitty.sock focus-window --match id:2"

# --- wt go from a client that already shows the session: nothing to do -------------------------------------
: > $T/kitty.log
TMUX=$SP,0,0 TMUX_PANE=$(tm display -p -t "=${S}:shell" '#{pane_id}') w go feature/ABC-1234-kitty-tabs
ok "go from the session already shown: exits 0, no kitty calls" "$?|$(klog)" "0|"
has "go from the session already shown: says so" "$OUT" "already in tmux session $S"

# --- wt new --no-agent, then wt kickoff -----------------------------------------------------------------
: > $T/kitty.log
S2=chore-plain-thing D2=$T/wt/chore-plain-thing
w new --no-agent chore/plain-thing origin/release/v1.0; ok "new --no-agent: exits 0" $? 0
ok "new --no-agent: windows nvim, shell, claude" "$(windows $S2)" "nvim shell claude"
ok "new --no-agent: claude window is selected" "$(active $S2)" claude
until_ok "[[ \$(current $S2 claude) == bash ]]"; sleep 1
ok "new --no-agent: claude window is an idle shell" "$(current $S2 claude)|$([[ -e $T/agent/$S2 ]] && print started || print none)" "bash|none"
ok "new --no-agent: base recorded for kickoff" "$(<$(gitdir $D2)/wt-base)" origin/release/v1.0
has "new --no-agent: tab titled with the worktree name (no ticket)" "$(klog)" "--tab-title chore-plain-thing --env TMUX= --env TMUX_PANE= $T/bin/tmux "
n=$(wc -l < $T/kitty.log | tr -d ' ')
w kickoff chore/plain-thing; ok "kickoff: exits 0" $? 0
until_ok "[[ -e $T/agent/$S2 ]]"
want=$(render $TPL/new.md BRANCH=chore/plain-thing BASE=origin/release/v1.0 WORKTREE=$D2 "TICKET=none found in the branch name")
ok "kickoff: agent got the new prompt (recorded base, no ticket)" "$(<$T/agent/$S2)" "$want"
ok "kickoff: never calls kitty" "$(wc -l < $T/kitty.log | tr -d ' ')" "$n"
w kickoff chore/plain-thing; ok "kickoff again: refuses" $? 1
has "kickoff again: says the window is busy" "$OUT" "the claude window of $S2 is already running"

# --- wt go on a worktree without a session or tab: nvim + shell, new tab; kickoff adds claude ----------
tm kill-session -t =$S2
rm -f $T/agent/$S2; : > $T/kitty.log
w go chore/plain-thing; ok "go (no session): exits 0" $? 0
ok "go (no session): windows nvim, shell; nvim selected" "$(windows $S2)|$(active $S2)" "nvim shell|nvim"
ok "go (no session): launches a tab" "$(klog | tail -n 1)" "@ --to unix:$T/kitty.sock launch --type=tab --cwd $D2 --tab-title chore-plain-thing --env TMUX= --env TMUX_PANE= $T/bin/tmux -S $SP attach-session -t =$S2:"
sleep 1; ok "go (no session): starts no agent" "$([[ -e $T/agent/$S2 ]] && print started || print none)" none
w kickoff chore/plain-thing; ok "kickoff (no claude window): exits 0" $? 0
ok "kickoff (no claude window): creates and selects it" "$(windows $S2)|$(active $S2)" "nvim shell claude|claude"
ok "kickoff (no claude window): agent starts" "$(until_ok "[[ -e $T/agent/$S2 ]]" && print started)" started

# --- fallbacks -------------------------------------------------------------------------------------------
: > $T/kitty.log
WT_KITTY_SOCKET=unix:$T/dead w go feature/ABC-1234-kitty-tabs; ok "no live socket: exits 0" $? 0
has "no live socket: falls back to attach instructions" "$OUT" "session ready: tmux attach -t $S"
ok "no live socket: only probes, no focus/launch" "$(calls focus-window)|$(calls launch)|$(grep -c ' ls$' $T/kitty.log)" "0|0|$(wc -l < $T/kitty.log | tr -d ' ')"
has "no live socket: probed WT_KITTY_SOCKET" "$(klog)" "@ --to unix:$T/dead ls"
: > $T/kitty.log
w go feature/ABC-1234-kitty-tabs --here; ok "--here: exits 0" $? 0
ok "--here: no kitty calls, attach fallback" "$(klog)|${OUT//*session ready: tmux attach -t $S*/fallback}" "|fallback"
WT_KITTY=0 w go feature/ABC-1234-kitty-tabs
ok "WT_KITTY=0: no kitty calls, attach fallback" "$(klog)|${OUT//*session ready: tmux attach -t $S*/fallback}" "|fallback"

# --- socket discovery: hung WT_KITTY_SOCKET and stale KITTY_LISTEN_ON are skipped, /tmp/kitty-* found ----
python3 -I -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' $LIVE_TMP
print -r -- unix:$T/hang > $T/kitty-hang; print -r -- unix:$LIVE_TMP > $T/kitty-live; : > $T/kitty.log
t0=$EPOCHREALTIME
WT_KITTY_TIMEOUT=3 WT_KITTY_SOCKET=unix:$T/hang KITTY_LISTEN_ON=$T/stale w go feature/ABC-1234-kitty-tabs; ok "discovery: exits 0" $? 0
ok "discovery: a hung socket costs only the timeout (3s, it hangs 30s)" "$(( EPOCHREALTIME - t0 < 10 ))" 1
ok "discovery: WT_KITTY_SOCKET, then KITTY_LISTEN_ON (bare path), then focus via the live socket" \
  "$(klog | grep -vE '^@ --to unix:/tmp/kitty-[^ ]+ ls$')" "@ --to unix:$T/hang ls
@ --to unix:$T/stale ls
@ --to unix:$LIVE_TMP focus-window --match id:$(kwin $S)"
ok "discovery: newest /tmp/kitty-* socket tried first" "$(klog | grep -m1 -F -- '--to unix:/tmp/kitty-')" "@ --to unix:$LIVE_TMP ls"
print -r -- $WT_KITTY_SOCKET > $T/kitty-live; : > $T/kitty-hang; rm -f -- $LIVE_TMP

# --- missing template: warn, keep the worktree and tab, no agent -----------------------------------------
: > $T/kitty.log
S4=feature-ABC-2-missing-tpl
WT_KICKOFF_DIR=$T/no-templates w new feature/ABC-2-missing-tpl; ok "missing template: exits 0" $? 0
has "missing template: warns" "$OUT" "warning: kickoff template $T/no-templates/new.md not found; no agent started in $S4"
ok "missing template: layout still created" "$(windows $S4)" "nvim shell claude"
has "missing template: tab still opened" "$(klog)" "--tab-title ABC-2 --env TMUX= --env TMUX_PANE= $T/bin/tmux "
sleep 1; ok "missing template: no agent" "$([[ -e $T/agent/$S4 ]] && print started || print none)" none

# --- WT_AGENT=0 --------------------------------------------------------------------------------------------
S5=chore-env-off
WT_AGENT=0 w new chore/env-off; ok "WT_AGENT=0: exits 0" $? 0
sleep 1; ok "WT_AGENT=0: layout, no agent" "$(windows $S5)|$([[ -e $T/agent/$S5 ]] && print started || print none)" "nvim shell claude|none"
tm send-keys -t "=${S5}:claude" 'sleep 1' Enter; until_ok "[[ \$(current $S5 claude) == sleep ]]"
w kickoff chore/env-off; ok "briefly busy claude window: kickoff waits for the shell" "$?|$(until_ok "[[ -e $T/agent/$S5 ]]" && print started)" "0|started"

# --- a same-named session of another directory: refused, nothing typed into it ----------------------------
S7=chore-clash D7=$T/wt/chore-clash
tm new-session -d -s $S7 -c $T/home
w new chore/clash; ok "foreign session: wt new fails" $? 1
has "foreign session: says where it is" "$OUT" "tmux session $S7 is in $T/home, not $D7"
sleep 1; ok "foreign session: nothing typed into it, no agent" "$(tm capture-pane -p -J -t "=${S7}:" | grep -c agent-stub)|$([[ -e $T/agent/$S7 ]] && print started || print none)" "0|none"
tm kill-session -t =$S7
tm new-session -d -s $S7 -c $D7 -n nvim; tm new-window -d -t =$S7 -n claude -c $T/home
w kickoff chore/clash; ok "claude window outside the worktree: kickoff refuses" $? 1
has "claude window outside the worktree: says where it is" "$OUT" "the claude window of $S7 is in $T/home, not $D7"

# --- a symlinked wt (e.g. ~/.local/bin/wt) still finds the templates next to the real script -------------
mkdir -p $T/link/bin; ln -s $WT $T/link/bin/wt
S6=chore-via-link
WT=$T/link/bin/wt w new chore/via-link; ok "symlinked wt: exits 0" $? 0
ok "symlinked wt: agent got the template" "$(until_ok "[[ -e $T/agent/$S6 ]]" && head -n 1 $T/agent/$S6)" "$(head -n 1 $TPL/new.md)"

# --- wt pr: review worktree, PR prompt, default agent command (claude) -------------------------------------
unset WT_AGENT_CMD; : > $T/kitty.log
S3=pr-42-feature-ABC-77-pr-branch D3=$T/wt/pr-42-feature-ABC-77-pr-branch
w pr https://github.com/acme/repo/pull/42; ok "pr: exits 0" $? 0
ok "pr: one gh call" "$(wc -l < $T/gh.log | tr -d ' ')" 1
ok "pr: detached worktree named by the PR number" "$(git -C $D3 symbolic-ref -q HEAD || print detached)" detached
ok "pr: windows nvim, shell, claude; claude selected" "$(windows $S3)|$(active $S3)" "nvim shell claude|claude"
until_ok "[[ -e $T/agent/$S3 ]]"
want=$(render $TPL/pr.md PR=42 PR_URL=https://github.com/acme/repo/pull/42 BRANCH=feature/ABC-77-pr-branch WORKTREE=$D3 TICKET=ABC-88)
ok "pr: default agent command claude got the PR prompt" "$(<$T/agent/$S3.cmd)|$(<$T/agent/$S3)" "claude|$want"
has "pr: ticket from the PR title first" "$(<$T/agent/$S3)" "- Ticket: ABC-88"
has "pr: typed with the default command" "$(typed $S3)" "claude \"\$(cat '$(gitdir $D3)/wt-kickoff.md')\""
has "pr: tab titled PR 42" "$(klog)" "--tab-title PR 42 --env TMUX= --env TMUX_PANE= $T/bin/tmux "
tm send-keys -t "=${S3}:claude" C-c; until_ok "[[ \$(current $S3 claude) == bash ]]"; rm -f $T/agent/$S3
w kickoff $S3; ok "kickoff on a pr worktree: exits 0" $? 0
until_ok "[[ -e $T/agent/$S3 ]]"
ok "kickoff on a pr worktree: uses the PR prompt again" "$(<$T/agent/$S3)" "$want"
S8=pr-43-feature-ABC-1234-utf8-bom
w pr 43; ok "pr 43: exits 0" $? 0
until_ok "[[ -e $T/agent/$S8 ]]"
has "pr: the key leading the branch beats UTF-8 in the title" "$(<$T/agent/$S8)" $'\n- Ticket: ABC-1234\n'

# --- config file: ${XDG_CONFIG_HOME:-~/.config}/wt/config; environment > config file > built-in default -------
CF=$T/home/.config/wt/config
mkdir -p $T/home/.config/wt/kickoff $T/xdg/wt $T/repo2
print -rl -- 'Local template: {{BRANCH}} from {{BASE}} in {{WORKTREE}}, ticket {{TICKET}}' > $T/home/.config/wt/kickoff/new.md
print -rl -- '# per-machine wt settings' 'WT_AGENT_CMD=claude-work' 'WT_KICKOFF_DIR=$HOME/.config/wt/kickoff' > $CF
S9=feature-ABC-500-config D9=$T/wt/feature-ABC-500-config
w new feature/ABC-500-config; ok "config: wt new exits 0" $? 0
until_ok "[[ -e $T/agent/$S9 ]]"
want=$(render $T/home/.config/wt/kickoff/new.md BRANCH=feature/ABC-500-config BASE=origin/main WORKTREE=$D9 TICKET=ABC-500)
ok "config: its agent command and kickoff dir are used" "$(<$T/agent/$S9.cmd)|$(<$T/agent/$S9)" "claude-work|$want"
has "config: typed with the config's command" "$(typed $S9)" "claude-work \"\$(cat '$(gitdir $D9)/wt-kickoff.md')\""
S10=chore-env-wins D10=$T/wt/chore-env-wins
WT_AGENT_CMD=$T/bin/agent-stub WT_KICKOFF_DIR=$TPL w new chore/env-wins; ok "config + environment: exits 0" $? 0
until_ok "[[ -e $T/agent/$S10 ]]"
want=$(render $TPL/new.md BRANCH=chore/env-wins BASE=origin/main WORKTREE=$D10 "TICKET=none found in the branch name")
ok "config + environment: the environment wins" "$(<$T/agent/$S10.cmd)|$(<$T/agent/$S10)" "agent-stub|$want"
git -C $T/repo2 init -q -b main
r2() { OUT=$(cd $T/repo2 && "$WT" root 2>&1); }   # wt root of a repo without wt.root: $WT_ROOT_BASE/repo2
print -r -- 'WT_ROOT_BASE=$HOME/from-config' >> $CF
r2; ok "config: WT_ROOT_BASE from the config file" "$?|$OUT" "0|$T/home/from-config/repo2"
WT_ROOT_BASE=$T/from-env r2; ok "config: WT_ROOT_BASE from the environment wins" "$?|$OUT" "0|$T/from-env/repo2"
WT_ROOT_BASE= r2; ok "config: an empty environment variable does not override the file" "$?|$OUT" "0|$T/home/from-config/repo2"
print -r -- 'WT_ROOT_BASE=/xdg-root' > $T/xdg/wt/config
XDG_CONFIG_HOME=$T/xdg r2; ok "config: \$XDG_CONFIG_HOME/wt/config is the one read" "$?|$OUT" "0|/xdg-root/repo2"
( unset XDG_CONFIG_HOME; r2; print -r -- "$?|$OUT" ) | read -r got; ok "config: ~/.config/wt/config without XDG_CONFIG_HOME" "$got" "0|$T/home/from-config/repo2"
XDG_CONFIG_HOME=$T/none r2; ok "config: no file, built-in default" "$?|$OUT" "0|$T/home/work/worktrees/repo2"
print -rl -- 'WT_ROOT_BASE=/xdg-root2' 'no-such-command-in-wt-config' 'echo "$NO_SUCH_VAR" >/dev/null' '[ -d /no/such/dir ] && WT_ROOT_BASE=/never' > $T/xdg/wt/config
XDG_CONFIG_HOME=$T/xdg r2; ok "config: failing commands in it do not stop wt" "$?|${OUT##*$'\n'}" "0|/xdg-root2/repo2"
for kw in declare 'typeset -x' 'declare -x' export; do
  print -r -- "$kw WT_ROOT_BASE=/kw-root" > $T/xdg/wt/config
  XDG_CONFIG_HOME=$T/xdg r2; ok "config: a \`$kw\` line sets the variable" "$?|$OUT" "0|/kw-root/repo2"
done
WT_ROOT_BASE=$T/from-env XDG_CONFIG_HOME=$T/xdg r2; ok "config: the environment wins over an \`export\` line" "$?|$OUT" "0|$T/from-env/repo2"
print -r -- 'if then' > $T/xdg/wt/config
XDG_CONFIG_HOME=$T/xdg r2; ok "config: a syntax error stops wt" "$?|${OUT##*$'\n'}" "1|wt: syntax error in $T/xdg/wt/config"
has "config: ... and bash says where" "$OUT" "$T/xdg/wt/config: line 1: syntax error"
rm -f -- $CF

# --- wt tab: any tmux session (not only a worktree's), a window or pane of it, --client ----------------------
client_s() { tm list-clients -F '#{client_name} #{session_name}' | awk -v c=$1 '$1 == c { print $2 }'; }
last()     { print -r -- ${OUT##*$'\n'}; }
tm new-session -d -s scratch -n first -c $T/home; tm new-window -d -t =scratch -n second -c $T/home
: > $T/kitty.log
w tab scratch =scratch:second; ok "tab: exits 0, prints opened" "$?|$(last)" "0|opened"
ok "tab (not a worktree): probe, launch a tab titled with the session name" "$(klog)" "@ --to unix:$T/kitty.sock ls
@ --to unix:$T/kitty.sock launch --type=tab --cwd $T/home --tab-title scratch --env TMUX= --env TMUX_PANE= $T/bin/tmux -S $SP attach-session -t =scratch:"
ok "tab: selects the window before the tab attaches" "$(active scratch)" second
: > $T/kitty.log
w tab scratch; ok "tab (tab open): focuses it" "$?|$(calls focus-window)|$(calls launch)|$(last)" "0|1|0|focused"
w tab "$(tm display -p -t =scratch: '#{session_id}')"; ok "tab: takes a session id too" "$?|$(last)" "0|focused"
tm split-window -d -t =scratch:first -c $T/home; PB=$(tm display -p -t =scratch:first.1 '#{pane_id}')
w tab scratch $PB; ok "tab: a pane target selects its window and pane" "$?|$(active scratch)|$(tm display -p -t =scratch:first '#{pane_id}')" "0|first|$PB"
tm new-session -d -s handy -c $T/home; tm new-session -d -s hand-term -c $T/home   # hand-term's shell plays a kitty tab's
print -r -- "$(( $(wc -l < $T/kitty-tabs) + 1 )) $(tm display -p -t =hand-term: '#{pane_pid}')" >> $T/kitty-tabs
tm send-keys -t =hand-term: "env -u TMUX $T/bin/tmux attach -t =handy" Enter; until_ok "[[ -n \$(tm list-clients -t =handy -F x) ]]"
: > $T/kitty.log
w tab handy; ok "tab attached by hand (tmux attach typed into its shell): focused, no new tab" "$?|$(calls focus-window)|$(calls launch)|$(last)" "0|1|0|focused"
SN='my "work" (1)'; tm new-session -d -s "$SN" -c $T/home; : > $T/kitty.log
w tab "$SN"; ok "tab, a session named with spaces, quotes and parens: opens a tab" "$?|$(last)|$(klog | tail -n 1)" \
  "0|opened|@ --to unix:$T/kitty.sock launch --type=tab --cwd $T/home --tab-title $SN --env TMUX= --env TMUX_PANE= $T/bin/tmux -S $SP attach-session -t =$SN:"
w tab "$SN"; ok "tab, that name again: focuses its tab, no second one" "$?|$(last)|$(calls launch)" "0|focused|1"
CA=$(tm list-clients -t =scratch -F '#{client_name}' | head -n 1); : > $T/kitty.log
w tab scratch --client $CA; ok "tab --client that already shows it: nothing to do" "$?|$(klog)|$(last)" "0||already"
tm new-session -d -s holder -c $T env -u TMUX -u TMUX_PANE TERM=xterm-256color $T/bin/tmux attach -t =scratch
until_ok "[[ \$(tm list-clients -t =scratch -F x | wc -l) -eq 2 ]]"
CB=$(tm list-clients -t =scratch -F '#{client_name}' | grep -vxF -- $CA)
WT_KITTY_SOCKET=unix:$T/dead w tab elsewhere --client $CB; ok "tab --client, no live socket: switches that client" "$?|$(last)" "0|here"
ok "tab --client, no live socket: the other client on the session stays" "$(client_s $CA)|$(client_s $CB)" "scratch|elsewhere"
WT_KITTY_SOCKET=unix:$T/dead w go feature/ABC-1234-kitty-tabs --client=$CA; ok "go --client=, no live socket: switches that client" "$?|$(client_s $CA)|$(client_s $CB)" "0|$S|elsewhere"
SD=api.v2; tm new-session -d -s $SD -n one -c $T/home; tm new-window -d -t =$SD: -n two -c $T/home; : > $T/kitty.log   # tmux 3.7 keeps the dot
w tab $SD =${SD}:two; ok "tab, a session named with a dot: opens a tab on it" "$?|$(last)|$(klog | tail -n 1)" \
  "0|opened|@ --to unix:$T/kitty.sock launch --type=tab --cwd $T/home --tab-title $SD --env TMUX= --env TMUX_PANE= $T/bin/tmux -S $SP attach-session -t =$SD:"
until_ok "[[ -n \$(tm list-clients -t =$SD: -F x) ]]"; ok "tab, dotted name: the tab's client attached, on the window" "$(tm list-clients -t =$SD: -F x | wc -l | tr -d ' ')|$(active $SD)" "1|two"
w tab $SD; ok "tab, dotted name again: focuses its tab, no second one" "$?|$(last)|$(calls launch)" "0|focused|1"
WT_KITTY_SOCKET=unix:$T/dead w tab $SD --client $CB; ok "tab --client, dotted name, no live socket: switches that client" "$?|$(last)|$(client_s $CB)" "0|here|$SD"
tm new-session -d -s a:b -c $T/home; SC=$(tm list-sessions -F '#{session_id} #{session_name}' | awk '$2 == "a:b" { print $1 }')
w tab $SC; ok "tab, a session named with a colon: refused, says why" "$?|$(last)" "1|wt: tmux session 'a:b' has a colon in its name, which no tmux target can name: rename it"
w tab nosuch; ok "tab: unknown session" "$?|$(last)" "1|wt: no tmux session 'nosuch'"
w tab scratch =elsewhere:; ok "tab: a target of another session" "$?|$(last)" "1|wt: '=elsewhere:' is not a window or pane of tmux session scratch"
w tab scratch --client; ok "tab: --client needs a value" "$?|$(last)" "1|wt: --client needs a tmux client name"
w tab; ok "tab without a session: usage error" "$?|${OUT//*usage: wt tab*/usage}" "1|usage"

# --- argument handling --------------------------------------------------------------------------------------
w go --no-agent $S; ok "go rejects --no-agent" "$?|${OUT//*unknown option*for wt go*/rejected}" "1|rejected"
w new; ok "new without a branch: usage error" "$?|${OUT//*usage: wt new*/usage}" "1|usage"
w help; has "help documents kickoff" "$OUT" "wt kickoff [name]"
has "help documents the config file" "$OUT" 'Config file: ${XDG_CONFIG_HOME:-~/.config}/wt/config'
has "help documents the default agent command" "$OUT" "(default: claude;"
has "help documents tab" "$OUT" "wt tab <session> [window|pane] [--here] [--client <name>]"

ok "real kitty never called" "$([[ -e $T/real-kitty-called ]] && print called || print never)" never
print -r -- "$pass passed, $fail failed"
(( fail == 0 && pass > 0 ))
