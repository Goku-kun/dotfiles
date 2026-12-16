#!/usr/bin/env -S python3 -I
"""tests.py: synthetic cases for bin/tmux-agent-sessions, focused on claude panes started by a wrapper.

Needs no tmux server: `ps`, `tmux list-panes` and argv lookups are faked, HOME is a scratch dir
with its own wrappers file, and a `tmux` stub first on PATH fails if anything still calls tmux.
The resurrect checks source the installed plugin's helpers with get_tmux_option stubbed, fed
from tmux-conf/.tmux.conf.local.
    tests/tmux-agent-sessions/tests.py                       # the dotfiles copy
    TMUX_AGENT_SESSIONS_BIN=<path> tests/.../tests.py        # another copy
"""

import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.realpath(__file__))
DOT = os.path.dirname(os.path.dirname(HERE))
BIN = os.environ.get("TMUX_AGENT_SESSIONS_BIN") or os.path.join(DOT, "bin", "tmux-agent-sessions")
CONF = os.path.join(DOT, "tmux-conf", ".tmux.conf.local")
REAL_HOME = os.path.expanduser("~")
RESURRECT = os.path.join(REAL_HOME, ".tmux", "plugins", "tmux-resurrect", "scripts")

SCRATCH = os.path.realpath(tempfile.mkdtemp(prefix="tmux-agent-sessions-test."))
os.environ["HOME"] = SCRATCH
os.environ.pop("XDG_CONFIG_HOME", None)
os.environ.pop("TMUX", None)
STUB = os.path.join(SCRATCH, "stub-bin")
os.makedirs(STUB)
with open(os.path.join(STUB, "tmux"), "w") as fh:
    fh.write("#!/bin/sh\necho 'tests.py: unexpected tmux call' >&2\nexit 1\n")
os.chmod(os.path.join(STUB, "tmux"), 0o755)
os.environ["PATH"] = STUB + os.pathsep + os.environ["PATH"]

sys.dont_write_bytecode = True  # else exec_module leaves bin/__pycache__/ next to the script
loader = importlib.machinery.SourceFileLoader("tmux_agent_sessions", BIN)
tas = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
sys.modules[loader.name] = tas
loader.exec_module(tas)

RESULTS = []


def ok(name, got, want):
    if got == want:
        RESULTS.append(f"PASS  {name}")
    else:
        RESULTS.append(f"FAIL  {name}: got [{got}] want [{want}]")


# --- the wrappers file ----------------------------------------------------------------

ok("wrappers file: ~/.config/tmux-agent-sessions/wrappers without XDG_CONFIG_HOME", tas.WRAPPERS_FILE,
   os.path.join(SCRATCH, ".config", "tmux-agent-sessions", "wrappers"))
ok("wrappers file: none yet, no wrappers", tas.load_wrappers(), [])
WS = os.path.join(SCRATCH, ".claude", "work", "settings.json")    # claude-work's --settings
ALT = os.path.join(SCRATCH, "alt settings.json")                  # claude-alt's, with a space
for path in (WS, ALT):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").close()
WS_LINK = os.path.join(SCRATCH, "ws-link.json")
os.symlink(WS, WS_LINK)
os.makedirs(os.path.dirname(tas.WRAPPERS_FILE))
with open(tas.WRAPPERS_FILE, "w") as fh:
    fh.write("# wrapper            settings file\n"
             "\n"
             "claude-work  ~/.claude/work/settings.json\n"
             f"claude-alt   {ALT}\n"
             "bad;name     ~/.claude/work/settings.json\n"
             "claude-rel   relative/settings.json\n"
             "claude-lonely\n")
ok("wrappers file: comments, blanks, bad names, relative paths and lone words skipped",
   tas.load_wrappers(), [("claude-work", WS), ("claude-alt", ALT)])
ok("wrappers file: a missing file is no wrappers", tas.load_wrappers(os.path.join(SCRATCH, "nope")), [])
EXTRA = os.path.join(SCRATCH, "wrappers-extra")
GONE = os.path.join(SCRATCH, "gone", "settings.json")
with open(EXTRA, "w") as fh:
    fh.write("claude-work  ~/.claude/work/settings.json   # work account\n"
             "  # indented comment\n"
             f"claude-gone  {GONE}\t# not there\n")
err = io.StringIO()
with contextlib.redirect_stderr(err):
    got = tas.load_wrappers(EXTRA)
ok("wrappers file: a trailing comment is not part of the settings path", got,
   [("claude-work", WS), ("claude-gone", GONE)])
ok("wrappers file: a settings file that does not exist is logged once, kept",
   [l.split("tmux-agent-sessions: ", 1)[1] for l in err.getvalue().splitlines()],
   [f"{EXTRA}:3: {GONE} does not exist (kept)"])
with contextlib.redirect_stderr(io.StringIO()) as err2:
    tas.load_wrappers(EXTRA)
ok("wrappers file: ... and not again in the same run", err2.getvalue(), "")

# --- a fake world: one tmux session "t", one window per case --------------------

REPO = os.path.join(SCRATCH, "repo")
OTHER_CWD = os.path.join(SCRATCH, "work dir")
os.makedirs(REPO)
os.makedirs(OTHER_CWD)
KICKOFF = "Gather all the requirements (ticket, docs, GitHub);\nthen start the work."
CD = f"cd {REPO} && "                       # the prefix every wrapper command gets

PANES, PROCS, UNEXPECTED = {}, {}, []


def sid(n):
    return f"00000000-0000-0000-0000-{n:012d}"


def add_case(win, argv, registered=True, transcript=True, cwd=REPO):
    """Pane t:<win>.1 with a zsh (pid win*10) running `argv` (pid win*10+1)."""
    shell, agent = win * 10, win * 10 + 1
    PANES[win] = (shell, REPO)
    PROCS[shell] = (1, ["-zsh"])
    PROCS[agent] = (shell, argv)
    if registered:
        with open(os.path.join(tas.CLAUDE_SESSIONS_DIR, f"{agent}.json"), "w") as fh:
            json.dump({"pid": agent, "sessionId": sid(win), "cwd": cwd, "kind": "interactive"}, fh)
    if registered and transcript:
        proj = os.path.join(tas.CLAUDE_PROJECTS_DIR, re.sub(r"[^A-Za-z0-9]", "-", cwd))
        os.makedirs(proj, exist_ok=True)
        open(os.path.join(proj, sid(win) + ".jsonl"), "w").close()


def fake_run(cmd, c_locale=False):
    if cmd[:2] == ["tmux", "list-panes"]:
        return "".join(f"t:{w}:1:@{w}:%{w}:{shell}:{path}\n" for w, (shell, path) in PANES.items())
    if cmd[0] == "ps":
        return "".join(f"{pid} {ppid} Mon Dec 15 10:00:00 2026 {' '.join(argv)}\n"
                       for pid, (ppid, argv) in PROCS.items())
    UNEXPECTED.append(cmd)
    return ""


tas.run = fake_run
tas.exact_argv = lambda pid: list(PROCS[pid][1]) if pid in PROCS else None
os.makedirs(tas.CLAUDE_SESSIONS_DIR)

UID = "abcdef01-2345-6789-abcd-ef0123456789"
CASES = {
    1: (["claude", "--settings", WS, "--model", "opus", KICKOFF], {},
        f"{CD}claude-work --resume {sid(1)} --model opus", "wrapper, absolute --settings, kickoff prompt dropped"),
    2: (["claude", "--settings=~/.claude/work/settings.json"], {},
        f"{CD}claude-work --resume {sid(2)}", "wrapper, --settings=~/... form"),
    3: (["claude", "--settings", "/x/personal.json", "--permission-mode", "plan"], {},
        f"claude --resume {sid(3)} --settings /x/personal.json --permission-mode plan",
        "plain claude keeps its own --settings"),
    4: (["claude"], {}, f"claude --resume {sid(4)}", "plain claude stays claude, no cd"),
    5: (["claude", "--settings", WS, "--settings", "/x/extra.json"], {},
        f"{CD}claude-work --resume {sid(5)} --settings /x/extra.json", "wrapper plus a second --settings"),
    6: (["claude", "--settings", WS], {"transcript": False}, f"{CD}claude-work",
        "wrapper, registered but no transcript: fresh wrapper"),
    7: (["claude", "--settings", WS, "-p", "summarise"], {"registered": False}, "",
        "wrapper one-shot -p is blanked"),
    8: (["claude", "--settings", WS, "mcp", "list"], {"registered": False}, "",
        "wrapper subcommand (claude-work mcp list) is blanked"),
    9: (["claude", "--settings", WS], {"cwd": OTHER_CWD},
        f"cd '{OTHER_CWD}' && claude-work --resume {sid(9)}", "wrapper, agent cwd differs: cd there"),
    10: (["claude", "--settings", WS, "--resume", UID], {"registered": False},
         f"{CD}claude-work --resume {UID}", "wrapper, unregistered --resume <id>"),
    11: (["claude", "--settings", WS, "--continue"], {"registered": False},
         f"{CD}claude-work --continue", "wrapper, unregistered --continue"),
    12: (["claude", "--settings", ".claude/work/settings.json"], {},
         f"claude --resume {sid(12)} --settings .claude/work/settings.json",
         "relative settings path is not the wrapper's"),
    13: (["claude", "--settings", WS_LINK], {},
         f"{CD}claude-work --resume {sid(13)}", "symlink to the wrapper's settings"),
    14: (["claude", "--settings", ALT, "--model", "sonnet"], {},
         f"{CD}claude-alt --resume {sid(14)} --model sonnet", "second wrapper, settings path with a space"),
    15: (["claude"], {"cwd": OTHER_CWD},
         f"cd '{OTHER_CWD}' && claude --resume {sid(15)}", "plain claude, cwd differs: cd as before"),
    16: (["claude", "--settings", WS, "--settings", WS], {},
         f"{CD}claude-work --resume {sid(16)}", "the wrapper's --settings twice: both dropped"),
    17: (["claude", "--settings", WS, "--settings", ALT], {},
         f"{CD}claude-work --resume {sid(17)} --settings '{ALT}'", "two wrappers' settings: the first wins"),
}
for win, (argv, opts, _want, _name) in CASES.items():
    add_case(win, argv, **opts)

# Save file as resurrect writes it, plus panes that are no longer live (raw line kept).
RAW_WS = f"claude --settings {WS} --resume {UID}"
save = os.path.join(SCRATCH, "tmux_resurrect_test.txt")
with open(save, "w") as fh:
    fh.write("window\tt\t1\t:claude\t1\t*\tlayout\t:\n")
    for win, (argv, _opts, _want, _name) in CASES.items():
        raw = " ".join(a.replace("\n", "\\012") for a in argv)
        fh.write(f"pane\tt\t{win}\t1\t*\t1\ttitle\t:{REPO}\t1\tclaude\t:{raw}\n")
    fh.write(f"pane\tt\t99\t1\t*\t1\ttitle\t:{REPO}\t1\tclaude\t:{RAW_WS}\n")
    fh.write(f"pane\tt\t97\t1\t*\t1\ttitle\t:{OTHER_CWD.replace(' ', chr(92) + ' ')}\t1\tclaude\t:{RAW_WS}\n")
    fh.write(f"pane\tt\t98\t1\t*\t1\ttitle\t:{REPO}\t1\tzsh\t:\n")

tas.cmd_rewrite(save)
saved = {}
with open(save) as fh:
    for line in fh:
        f = line.rstrip("\n").split("\t")
        if f[0] == "pane":
            saved[int(f[2])] = f[10]
for win, (_argv, _opts, want, name) in CASES.items():
    ok(f"rewrite: {name}", saved.get(win), ":" + want)
ok("rewrite: dead pane's raw wrapper line becomes the wrapper, with a cd", saved.get(99),
   f":{CD}claude-work --resume {UID}")
ok("rewrite: ... to the pane's saved dir (unescaped)", saved.get(97),
   f":cd '{OTHER_CWD}' && claude-work --resume {UID}")
ok("rewrite: shell pane untouched", saved.get(98), ":")

out = io.StringIO()
with contextlib.redirect_stdout(out):
    tas.cmd_ls("t")
ls_cmds = {int(r.split("\t")[0].split(":")[1].split(".")[0]): r.split("\t")[4]
           for r in out.getvalue().splitlines()[1:]}
ok("ls: wrapper pane listed with its wrapper", ls_cmds.get(1), f"{CD}claude-work --resume {sid(1)} --model opus")
ok("ls: plain pane listed as claude", ls_cmds.get(4), f"claude --resume {sid(4)}")
ok("ls: kind column stays claude", out.getvalue().splitlines()[1].split("\t")[1], "claude")

# --- raw lines and parsing --------------------------------------------------------

for raw, want, name in [
    (f"claude --settings {WS} --resume {UID}", f"{CD}claude-work --resume {UID}", "wrapper --resume"),
    (f"/opt/bin/claude --settings={WS}", f"{CD}claude-work", "absolute claude path, --settings="),
    (f"claude --settings {WS} -p hello", "", "wrapper -p blanked"),
    (f"claude --settings {WS} doctor", "", "wrapper subcommand blanked"),
    (f"claude --settings {WS} fix (this)", "", "wrapper with shell syntax blanked"),
    ("claude --continue", "claude --continue", "plain claude unchanged"),
    ("claude --settings /x/personal.json", "claude --settings /x/personal.json", "other settings unchanged"),
    ("codex resume", "codex resume", "codex unchanged"),
    ("vim notes.md", "vim notes.md", "non-agent unchanged"),
]:
    ok(f"sanitize_raw: {name}", tas.sanitize_raw(raw, REPO), want)
ok("sanitize_raw: no pane dir: cd .", tas.sanitize_raw(f"claude --settings {WS}"), "cd . && claude-work")
ok("sanitize_raw: unquotable pane dir: cd .", tas.sanitize_raw(f"claude --settings {WS}", "/tmp/it's"),
   "cd . && claude-work")

ok("strip: keeps `--` and what follows", tas.strip_wrapper_settings(["--settings", WS, "--", "-p"]),
   ("claude-work", ["--", "-p"]))
ok("strip: --settings without a value", tas.strip_wrapper_settings(["--settings"]), ("", ["--settings"]))
ok("strip: empty argv", tas.strip_wrapper_settings([]), ("", []))
ok("strip: no wrappers file entries, nothing stripped", tas.strip_wrapper_settings(["--settings", WS], []),
   ("", ["--settings", WS]))
ok("parse: a `-p` positional after `--` is not print mode",
   tas.parse_claude_args(tas.strip_wrapper_settings(["--settings", WS, "--", "-p"])[1]).print_mode, False)
ok("kept_flags: nothing kept after `--`", tas.kept_flags(["--model", "x", "--", "--model", "y"],
                                                         tas.CLAUDE_KEEP, tas.CLAUDE_DROP), ["--model", "x"])
parsed = tas.parse_codex_args(["--", "resume", UID])
ok("codex: positionals after `--` still parsed", (parsed.subcommand, parsed.resume_id), ("resume", UID))

# --- resurrect: which saved commands it types back, and what it types ----------------

DECIDE = r'''
cd "$1" || exit 1
source ./variables.sh; source ./helpers.sh; source ./process_restore_helpers.sh
PROCS=$2; shift 2
get_tmux_option() { if [ "$1" = "$restore_processes_option" ]; then printf '%s\n' "$PROCS"; else printf '%s\n' "$2"; fi; }
for c in "$@"; do
  if ! _process_on_the_restore_list "$c"; then echo "-"
  else s=$(_get_inline_strategy "$c")
    if [ -n "$s" ]; then echo "inline:$s"; elif _strategy_exists "$c"; then echo "strategy"; else echo "$c"; fi
  fi
done
'''


def resurrect_types(procs, commands):
    res = subprocess.run(["bash", "-c", DECIDE, "decide", RESURRECT, procs, *commands],
                         capture_output=True, text=True, timeout=20)
    return res.stdout.splitlines()


conf_procs = None
with open(CONF) as fh:
    for line in fh:
        m = re.match(r"^set -g @resurrect-processes '([^']*)'", line)
        if m:
            conf_procs = m.group(1)
if not os.path.isdir(RESURRECT):
    RESULTS.append(f"SKIP  resurrect checks: no plugin at {RESURRECT}")
elif conf_procs is None:
    RESULTS.append(f"FAIL  no @resurrect-processes line in {CONF}")
else:
    ok("conf: @resurrect-processes lists no wrapper", conf_procs, "claude codex cd")
    rewritten = [saved[w][1:] for w in sorted(saved) if saved[w][1:]]
    ok(f"resurrect ({conf_procs}): types back every rewritten command, as is",
       resurrect_types(conf_procs, rewritten), rewritten)
    ok("resurrect: the rewrite covers wrapper commands",
       sum("claude-work" in c or "claude-alt" in c for c in rewritten) >= 10, True)
    ok("resurrect: a bare wrapper command would be skipped (why the cd is there)",
       resurrect_types(conf_procs, [f"claude-work --resume {UID}", "claude-work"]), ["-", "-"])

# --- XDG_CONFIG_HOME: another copy of the module reads the wrappers file under it ---------

env = dict(os.environ, XDG_CONFIG_HOME=os.path.join(SCRATCH, "xdg"))
res = subprocess.run([sys.executable, "-I", "-c",
                      "import importlib.machinery as m, importlib.util as u, sys; sys.dont_write_bytecode = True; "
                      "l = m.SourceFileLoader('t', sys.argv[1]); mod = u.module_from_spec(u.spec_from_loader('t', l)); "
                      "l.exec_module(mod); print(mod.WRAPPERS_FILE)", BIN],
                     env=env, capture_output=True, text=True, timeout=30)
ok("wrappers file: $XDG_CONFIG_HOME/tmux-agent-sessions/wrappers when set", res.stdout.strip(),
   os.path.join(SCRATCH, "xdg", "tmux-agent-sessions", "wrappers"))

ok("no unexpected commands run", UNEXPECTED, [])
shutil.rmtree(SCRATCH, ignore_errors=True)
print("\n".join(RESULTS))
passed = sum(r.startswith("PASS") for r in RESULTS)
failed = sum(r.startswith("FAIL") for r in RESULTS)
print(f"{passed} passed, {failed} failed")
sys.exit(1 if failed or not passed else 0)
