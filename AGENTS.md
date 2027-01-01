# Repository Guidance

This repository contains personal macOS and Linux dotfiles plus provisioning
scripts. Keep changes small, portable, and shell-safe. Preserve the existing
Liminal Salt visual theme and the current symlink-based installation model.

## Repository Map

- `setup.sh` bootstraps a new machine for `mac`, `vps`, `proxmox`, or
  `workstation`: one-time provisioning, the clone, and the platform record,
  then it runs `update.sh` to install everything else.
- `install.sh` links the tracked shell, terminal, OpenCode, and Neovim
  configuration into the user's home directory.
- `update.sh` (`dotup`) converges a machine on its platform's declared state:
  it pulls this repository, upgrades and installs packages, installs or
  updates tools, reinstalls links, and updates plugins. Install logic lives
  here and in the `lib/` files it sources rather than in `setup.sh`, so every
  step must also work on a machine that has none of it yet. Essential steps abort (exit 1); optional ones warn
  and continue (exit 2). No step may wait for input.
- `lib/ui.sh` runs the steps `update.sh` queues with `plan`, each in the
  background with no input, a time limit, and its output logged, and draws the
  progress and summary. Steps report through `success`, `changed`, `note`,
  `warn`, and `die`, and run commands through `run`.
- `lib/mac.sh`, `lib/linux.sh`, `lib/tools.sh`, `lib/configs.sh`, and
  `lib/plugins.sh` define those steps by topic. `lib/json.sh` merges tracked
  settings into JSON files their applications also write to.
- `lib/common.sh` is the single source of truth for apt, Homebrew, and zsh
  plugin lists, plus Linux release-architecture detection.
- `newsboat/` contains the tracked Liminal Salt newsboat configuration, the
  feed list, and the script that places them where newsboat reads them. Never
  add a feed whose URL embeds a login or token.
- `weechat/` contains the tracked WeeChat settings (the Liminal Salt colors)
  as `/set` commands and the script that applies them through a headless
  WeeChat. It never holds IRC servers or credentials.
- `nvim/` contains LazyVim overrides, the tracked Liminal Salt theme, and the
  scripts `update.sh` runs to sync plugins and rebuild treesitter parsers.
- `claude/` contains the tracked Claude Code settings, Claude-only
  instructions, and Liminal Salt theme, and the script that places them into
  `~/.claude` on the `mac`, `workstation`, and `vps` routes when Claude Code is
  installed. Claude Code itself is not installed or updated by setup or
  `dotup`.
- `opencode/` contains the public OpenCode configuration, theme, instructions,
  terminal client settings and the script that merges them into OpenCode's
  `cli.json`, and the external skill-sync script, which also installs into
  `~/.claude/skills` on the `mac`, `workstation`, and `vps` routes when Claude
  Code is installed.

- `tests/` contains the test suite (`run.sh`), its stub tools, and the real
  `dotup` (`smoke.sh`, and `sudo_smoke.sh` with a password prompt) and `vps`
  setup (`setup_smoke.sh`) runs for CI.
  `.github/workflows/` runs them all, only when started by hand.

## Change Rules

- Inspect the relevant scripts and existing conventions before editing.
- Keep package declarations in `lib/common.sh`; do not duplicate them in
  `setup.sh` or `update.sh`.
- Preserve platform behavior: `vps` runs as root and provisions a login user
  (`deploy` unless `--user` names another, which may already exist),
  `proxmox` runs as root without server hardening, and `workstation` runs as a
  normal user with `sudo` for packages. Docker is installed on `vps` and
  `workstation` only, never on `proxmox` or `mac`.
- Preserve idempotence. Setup and update may be run repeatedly on an existing
  machine.
- Use quoted paths and safe shell practices. Do not use destructive commands
  that could remove unrelated user configuration.
- Treat tracked files as public. Never add secrets, credentials, private
  prompts, or private paths.
- Use your file-editing tool for manual edits. Do not commit, push, or change
  git configuration unless explicitly requested.

## Development Workflow

- Make configuration and script edits in this repository. Do not edit the
  corresponding files in the home directory as the primary change; those are
  populated by the symlink-based installer.
- Use local scratchpad tests or focused checks when useful. They must not add
  scratch files, secrets, or machine-specific state to the repository.
- A live smoke test runs against the installed configuration, not the working
  tree. For that workflow, commit and push the repository changes first, then
  run `dotup` on the target machine so it pulls the revision and repopulates
  the managed configuration links.
- Do not commit or push changes unless explicitly requested. If live testing
  is requested without those permissions, report that the pushed revision and
  `dotup` step are still required.

## Verification

After shell or nvim script changes, run `tests/run.sh`, which includes `bash -n`
and ShellCheck. Add a test for each bug fixed or behavior changed.
Nothing runs on a push; for changes to `setup.sh`'s server hardening or the apt
steps, suggest starting the GitHub workflow (`gh workflow run test.yml`). Inspect
`git diff` and `git status`; preserve unrelated worktree changes.
