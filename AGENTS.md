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
  here and in the `lib/` files it sources rather than in `setup.sh`, so every step must also work on a machine
  that has none of it yet. Essential steps abort (exit 1); optional ones warn
  and continue (exit 2). No step may wait for input.
- `sync-private.sh` syncs the optional private extension and materializes
  whatever it provides into the locations those applications read.
- `lib/ui.sh` runs the steps `update.sh` queues with `plan`, each in the
  background with no input, a time limit, and its output logged, and draws the
  progress and summary. Steps report through `success`, `changed`, `note`,
  `warn`, and `die`, and run commands through `run`.
- `lib/mac.sh`, `lib/linux.sh`, `lib/tools.sh`, `lib/configs.sh`, and
  `lib/plugins.sh` define those steps by topic. `lib/json.sh` merges tracked
  settings into JSON files their applications also write to.
- `lib/common.sh` is the single source of truth for apt, Homebrew, and zsh
  plugin lists, plus Linux release-architecture detection.
- `newsboat/` contains the tracked Liminal Salt newsboat configuration and the
  script that places it, with any private overlay, where newsboat reads it.
- `weechat/` contains the tracked WeeChat settings (the Liminal Salt colors)
  as `/set` commands and the script that applies them through a headless
  WeeChat. It never holds IRC servers or credentials.
- `nvim/` contains LazyVim overrides, the tracked Liminal Salt theme, and the
  scripts `update.sh` runs to sync plugins and rebuild treesitter parsers.
- `claude/` contains the tracked Claude Code settings, Claude-only
  instructions, and Liminal Salt theme, and the script that places them into
  `~/.claude` on the `mac`, `workstation`, and `vps` routes.
- `opencode/` contains the public OpenCode configuration, theme, instructions,
  terminal client settings and the script that merges them into OpenCode's
  `cli.json`, and the external skill-sync script, which also installs into
  `~/.claude/skills` on the routes that get Claude Code.

- `tests/` contains the test suite (`run.sh`), its stub tools, and the real
  `dotup` run for CI (`smoke.sh`). `.github/workflows/` runs both.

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
  prompts, private paths, or private repository contents.
- Use your file-editing tool for manual edits. Do not commit, push, or change
  git configuration unless explicitly requested.

## Optional Private Extension

The installation may discover an adjacent private dotfiles extension. It is
strictly optional and is not part of this repository's source of truth.

- Never inspect, reproduce, summarize, or expose its contents in this repo.
- Refer to it only as an optional private extension or generic future
  integration; do not document implementation details specific to it.
- If it is missing, inaccessible, unauthorized, empty, or otherwise
  unavailable, setup and update must continue successfully and leave the
  public configuration usable.
- Do not make public behavior depend on private files being present.
- Any private synchronization must be isolated, non-destructive, and safe to
  skip on failure.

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
and ShellCheck. Add a test for each bug fixed or behavior changed. Inspect
`git diff` and `git status`; preserve unrelated worktree changes.
