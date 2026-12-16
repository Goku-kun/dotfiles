# dotfiles

Symlinks `~/.config/<pkg>` dirs, `~/.zshrc`, and `~/.tmux.conf.local` to this repo. `./install.sh` to set up a new machine.

## What's in here

| Path                         | Linked to             |
| ---------------------------- | --------------------- |
| `nvim/`                      | `~/.config/nvim`      |
| `alacritty/`                 | `~/.config/alacritty` |
| `ghostty/`                   | `~/.config/ghostty`   |
| `kitty/`                     | `~/.config/kitty`     |
| `zsh/.zshrc`                 | `~/.zshrc`            |
| `tmux-conf/.tmux.conf.local` | `~/.tmux.conf.local`  |

`install.sh` also clones gpakosz [Oh my tmux!](https://github.com/gpakosz/.tmux) into `~/.tmux` and links `~/.tmux.conf` to it. That upstream isn't tracked here, only `tmux-conf/.tmux.conf.local` (my customizations) is.

Plus `Brewfile` (macOS deps), `linux-deps.sh` (apt/dnf/pacman deps), `install.sh`, and `legacy/` (old configs I keep around but don't install).

## Quick start

    git clone <repo-url> ~/programming/dotfiles
    cd ~/programming/dotfiles
    ./install.sh

The script moves any existing real `~/.config/<pkg>` to `~/.config/<pkg>.backup.<timestamp>`, symlinks it back into this repo, then installs deps based on the OS:

- **macOS:** `brew bundle` against `Brewfile`.
- **Linux:** `linux-deps.sh`, which detects apt / dnf / pacman and installs equivalents. Terminal emulators and Nerd Fonts aren't reliably packaged across distros, so it prints hints for those rather than guessing.

Safe to re-run; paths already pointing at the repo are skipped.

## Secrets

`zsh/.zshrc` keeps placeholders like `OLLAMA_API_KEY=ENTER_KEY_HERE`. Put the real values in `~/.zshrc.local` (not tracked, sourced at the bottom of the tracked `.zshrc`):

    echo 'export OLLAMA_API_KEY=...' >> ~/.zshrc.local
    chmod 600 ~/.zshrc.local

## Fonts

The terminal font (Dank Mono, patched so kitty's monospace matcher accepts it and with a heavier bold) lives in a separate private repo, since it's a paid font that can't be published here:

    git clone git@github.com:Goku-kun/dotfiles-fonts.git
    cd dotfiles-fonts && ./install.sh

## After install

Open `nvim` once. lazy.nvim pulls plugins from `nvim/lazy-lock.json`, mason fetches LSP servers, nvim-treesitter compiles parsers (needs `tree-sitter` on PATH, which the Brewfile installs).

Start `tmux` once. gpakosz's config auto-installs tpm and the plugins listed in `.tmux.conf.local` (copycat, cpu, resurrect, continuum) on first launch. To update the upstream later: `git -C ~/.tmux pull`.

## Worktrees (`bin/wt`)

`wt` gives each branch its own git worktree, tmux session and kitty tab. `wt help` lists every command.

The tmux bindings and the resurrect hook for `wt`, `tmux-agent-sessions` and `tmux-pick` in `.tmux.conf.local` call them from `$HOME/work/dotfiles/bin`. With the repo cloned elsewhere, change that path there.

    wt new feature/ABC-123-add-thing [base]   # worktree, setup, agent kickoff, kitty tab
    wt pr 42                                  # detached review worktree with a review agent
    wt go [name]                              # focus the worktree's kitty tab, or open one
    wt kickoff [name]                         # start the agent later (after --no-agent)
    wt ls, wt rm [name]

`wt new` and `wt pr` create the session with three windows, `nvim`, `shell` and `claude`, and select `claude`. There they type `claude "$(cat '<worktree git dir>/wt-kickoff.md')"` (the command is `$WT_AGENT_CMD`). The prompt comes from `claude/wt-kickoff/new.md` (or `pr.md`): gather the requirements from the linked ticket (whatever issue tracker the project uses), the docs it links and GitHub, then run a workflow that does the work end to end and verifies it by running the code, commit nothing until you ask, and post nothing without your OK. wt types the command into the pane's shell instead of running it, so a shell function or alias works too.

- `--no-agent` leaves the `claude` window empty. `wt kickoff` starts the agent later, and refuses if something other than a shell already runs in that window.
- `wt go` never starts an agent. If it has to create the session, it gets `nvim` and `shell` only.
- The kitty tab is titled with the ticket key (`ABC-123`), `PR <n>`, or the worktree name. `wt go` focuses the kitty tab whose tmux client shows the session (whether wt opened it, you attached by hand, or it switched session since), and does nothing when the calling tmux client already shows it. Closing the tab only detaches; the session keeps running.
- Session names have no repo in them. `wt new`, `wt pr` and `wt kickoff` refuse a session of the same name whose panes are all outside the worktree (a same-named worktree of another repo), so the agent never starts in the wrong repo.
- Without a live kitty socket, or with `--here` / `WT_KITTY=0`, wt switches or attaches tmux in the current terminal, as it did before.

kitty tabs need remote control, which `kitty/kitty.conf` turns on (`allow_remote_control socket-only`, `listen_on unix:/tmp/kitty`; kitty adds `-<pid>` to the path). kitty only reads `listen_on` at startup, so quit and reopen kitty once after pulling this. Then check:

    kitten @ --to "unix:$(ls -t /tmp/kitty-* | head -1)" ls >/dev/null && echo remote control ok

| Variable | Default | Effect |
|---|---|---|
| `WT_AGENT_CMD` | `claude` | command typed into the `claude` window |
| `WT_AGENT=0` | unset | same as `--no-agent` |
| `WT_KITTY=0` | unset | same as `--here` |
| `WT_KITTY_SOCKET` | unset | kitty address tried first, then `$KITTY_LISTEN_ON`, then the newest live `/tmp/kitty-*` |
| `WT_KICKOFF_DIR` | `claude/wt-kickoff` here | directory with `new.md` and `pr.md`. Placeholders: `{{BRANCH}}`, `{{BASE}}`, `{{WORKTREE}}`, `{{TICKET}}`, `{{PR}}`, `{{PR_URL}}` |
| `WT_ROOT_BASE` | `~/work/worktrees` | worktrees go in `<base>/<repo>/<branch>` (`git config wt.root <path>` overrides it per repo) |

Per-machine values go in `${XDG_CONFIG_HOME:-~/.config}/wt/config`, outside this repo. wt sources it as bash, so it applies however wt starts (nvim, a tmux popup, an agent), even when that shell's environment is stale. A non-empty environment variable wins over the file, and the file over the default. For example, to use your own agent command and kickoff prompts:

    WT_AGENT_CMD=my-claude
    WT_KICKOFF_DIR=$HOME/.config/wt/kickoff   # your own new.md and pr.md

Tests: `zsh -f tests/wt/tests.zsh`. They use their own tmux server and stub kitten, gh and agent commands.

`wt tab <session> [window|pane]` does the same for any tmux session, worktree or not: it selects the window or pane, then focuses the session's kitty tab or opens one (titled with the session name). The picker below uses it.

### Agent sessions across tmux restarts (`bin/tmux-agent-sessions`)

After each tmux-resurrect save, `tmux-agent-sessions` rewrites the saved Claude Code and Codex pane commands to `claude --resume <id>` and `codex resume <id>`, so a restore brings back the same conversations. `tmux-agent-sessions ls` shows what it would restore, and `wt rm` prints it for the session it kills.

If you start claude through a wrapper that passes its own `--settings <file>` (a shell function or script, say for a second account), list it in `${XDG_CONFIG_HOME:-~/.config}/tmux-agent-sessions/wrappers`, outside this repo, one wrapper per line:

    claude-work ~/.claude/work/settings.json

A claude running with that settings file is then restored as `cd '<dir>' && claude-work --resume <id>`, without the `--settings` pair. The line starts with `cd`, so `@resurrect-processes 'claude codex cd'` restores it without listing the wrapper. A wrapper that is a shell function must be defined in the pane's interactive shell.

Tests: `python3 -I tests/tmux-agent-sessions/tests.py`. They fake `ps` and `tmux`, and check what the installed tmux-resurrect would type back.

## Session picker (`bin/tmux-pick`)

`<prefix> S`, or left `Option+s` with no prefix, opens a fuzzy picker in a tmux popup (needs `fzf`). It has two modes, and `ctrl-s` switches between them without closing it:

- **sessions**: every tmux session, most recently used first (the one you're in comes last), each followed by its windows. `*` marks your session and each session's current window, `+` a session shown in another terminal. The preview shows the target window's panes (the active one first), live.
- **content**: every non-blank line of every pane's screen and scrollback, newest first, with wrapped lines joined. The preview shows the lines around the hit. Start the query with `'` for an exact match.

| Key | Action |
|---|---|
| `enter` | switch this terminal's tmux client to the session, window or pane |
| `ctrl-t` | go to the session's kitty tab (focus it, or open one) and select the window or pane there |
| `ctrl-s`, `alt-s` | sessions ⇄ content |
| `ctrl-r` | refresh the list |
| `esc` | close |

- A content pick puts the pane in copy mode on the matched line and marks it; `q` leaves copy mode. If output has moved the line since the list was made (trimmed history moves lines up), the picker takes the line with the same text nearest above its old position; a line that only starts with or contains that text doesn't count. If the line has left the history, the pane stays out of copy mode and the status line says so.
- `ctrl-t` goes through `wt tab`. Without kitty remote control it switches this client instead, and the status line says why (`<prefix> ~` shows past messages). Messages about a content pick show in the tab it went to.
- Claude Code and nvim run on the alternate screen, so tmux holds only what they show, not the transcript. Content mode can't search the rest.
- The popup isn't a pane, so content mode never lists the picker itself.
- Content mode captures all panes in one tmux call. With 42 panes holding 5000 lines each (190k lines) the list takes about half a second.

| Variable | Default | Effect |
|---|---|---|
| `TMUX_PICK_HISTORY` | `5000` | history lines per pane in content mode (`0`: the screen only). The header says when a pane has more |
| `TMUX_PICK_ENTER=tab` | unset | `enter` goes to the kitty tab and `ctrl-t` switches here |
| `TMUX_PICK_WIDTH`, `TMUX_PICK_HEIGHT` | `90%`, `85%` | popup size |
| `TMUX_PICK_WT` | the `wt` next to `tmux-pick` | `wt` used for `ctrl-t` (`wt tab`) |

The keys run with tmux's global environment, so set these with `set-environment -g` in `.tmux.conf.local`.

Tests: `zsh -f tests/tmux-pick/tests.zsh`. They run their own tmux servers (one of them hosts real clients to type into) and a stub kitten.

## Editing config

Edit `~/.config/<pkg>/...` normally. Because the dir is a symlink, the change shows up in this repo:

    cd ~/programming/dotfiles
    git status
    git add . && git commit -m "<message>"

## Prerequisites

- Neovim 0.12+ (uses nvim-treesitter `main` branch). Installed by `Brewfile`.
- Xcode CLI tools on macOS: `xcode-select --install`.
- Homebrew: <https://brew.sh>.

## Verifying nvim

    nvim --headless -c "lua print(vim.fn.exepath('tree-sitter'))" -c "qa"
    nvim --headless -c "checkhealth nvim-treesitter" -c "qa" 2>&1 | head -40

## Troubleshooting

`Error during "tree-sitter build": ENOENT` — tree-sitter isn't on PATH. `brew install tree-sitter`.

`attempt to call field 'install' (a nil value)` — nvim-treesitter is on the old `master` branch. Force the switch: `nvim --headless "+Lazy! update nvim-treesitter nvim-treesitter-textobjects" +qa`.

## Restoring a backup

Old config sits at `~/.config/<pkg>.backup.<timestamp>`:

    rm ~/.config/nvim
    mv ~/.config/nvim.backup.<ts> ~/.config/nvim
