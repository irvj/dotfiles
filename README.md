# dotfiles

Personal dotfiles and machine setup scripts for macOS and Linux. One curl command sets up a full terminal environment: zsh with [Starship](https://starship.rs) prompt (powerline display, [Liminal Salt](https://github.com/irvj/liminal-salt-theme) palette), tmux, neovim with [LazyVim](https://www.lazyvim.org), lazygit, [glow](https://github.com/charmbracelet/glow), [WeeChat](https://weechat.org), and a curated set of CLI tools.

Every route installs the same environment (see [What every route installs](#what-every-route-installs)), with a few noted exceptions for servers; the routes differ mainly in who they run as and what server provisioning they add. Setup does only the one-time work (provisioning, cloning this repo, recording the platform), then runs `update.sh` — the same script behind `dotup` — to install everything else, so a fresh machine and an updated one converge on the same state. Setup is safe to re-run.

## Routes

### `mac`

**Runs as your current user.** Installs [Homebrew](https://brew.sh) if it isn't already present and uses it as the package manager. No server provisioning.

```sh
curl -fsSL https://raw.githubusercontent.com/irvj/dotfiles/main/setup.sh | bash -s mac
```

### `vps`

**Runs as root.** Installs packages via apt, then provisions a hardened server:

- `ufw` and `sudo`
- a non-root login user (`deploy` unless you pass `--user NAME`) with passwordless sudo and `docker` group membership, with root's SSH `authorized_keys` added to its own. An existing user is adopted rather than recreated: its keys are kept, and a sudoers file it already has with other rules is left alone
- disables root SSH login and password authentication
- enables `ufw` (allows OpenSSH only)

The dotfiles environment, including [Docker](#docker), is installed for that user.

> **Warning:** This route locks out root SSH access and enables a firewall. Make sure your SSH key is in `/root/.ssh/authorized_keys` before running. When the login user already exists (a re-run, or an existing server), setup lists what it will change — including that enabling ufw blocks any other incoming ports it has no rules for — and asks before touching anything.

```sh
curl -fsSL https://raw.githubusercontent.com/irvj/dotfiles/main/setup.sh | bash -s vps
curl -fsSL https://raw.githubusercontent.com/irvj/dotfiles/main/setup.sh | bash -s vps --user irvj   # a different login user
```

### `proxmox`

**Runs as root.** Installs packages via apt and the dotfiles environment for root. Does **not** create a user, install `ufw`/`sudo`, modify SSH config, or enable a firewall. Also works for LXC containers. On a Proxmox VE host itself, packages are upgraded with `full-upgrade`, and newsboat (with its `snapd`) and WeeChat are left out to keep the hypervisor lean.

```sh
curl -fsSL https://raw.githubusercontent.com/irvj/dotfiles/main/setup.sh | bash -s proxmox
```

### `workstation`

**Runs as your normal user** (uses sudo for package installation). Installs packages via apt and the dotfiles environment, including [Docker](#docker). Does **not** create a user, install `ufw`/`sudo`, modify SSH config, or enable a firewall.

```sh
curl -fsSL https://raw.githubusercontent.com/irvj/dotfiles/main/setup.sh | bash -s workstation
```

### `windows`

No setup script for Windows. Use [Windows Terminal](https://aka.ms/terminal) running the Linux environment through WSL — run the `workstation` route inside your WSL distro and everything (zsh, tmux, neovim, Starship) runs there.

For the Liminal Salt color scheme, install the Windows Terminal fragment. Run this in PowerShell to drop it into Windows Terminal's `Fragments` folder, where it's picked up automatically:

```powershell
$dir = "$env:LOCALAPPDATA\Microsoft\Windows Terminal\Fragments\liminal-salt"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
curl.exe -o "$dir\liminal-salt.json" https://raw.githubusercontent.com/irvj/dotfiles/main/windows-terminal/liminal-salt.json
```

Then, in **Settings → Profiles → Defaults → Appearance**, set the color scheme to **Liminal Salt** and the font to **JetBrainsMono Nerd Font** (size 14). The font must be installed manually on Windows.

## What every route installs

Regardless of route, setup installs the same environment, except where noted:

- **CLI toolchain** — git, tmux, ripgrep, fd, fzf, htop, neovim, lazygit, starship, [OpenCode](https://opencode.ai) 2.x, [glow](https://github.com/charmbracelet/glow), [newsboat](https://newsboat.org), [WeeChat](https://weechat.org), and more. The exact apt/brew package names live in [`lib/common.sh`](lib/common.sh) (the single source of truth). On mac everything comes from Homebrew; on Linux the apt packages come from `apt`, neovim/lazygit/starship from their GitHub releases, OpenCode from its v2 installer (mac uses the `anomalyco/tap/opencode-v2` formula; `dotup` replaces an existing 1.x install on either), glow from the [Charm apt repo](https://repo.charm.sh), WeeChat from [weechat.org's apt repo](https://weechat.org/download/debian/), and newsboat from the snap store.
- **newsboat** — the terminal RSS reader, themed with Liminal Salt. Homebrew tracks upstream on mac, but the apt build lags by several releases and is missing from some (24.04 ships none), so the Linux routes install the maintainer's own [snap](https://snapcraft.io/newsboat) instead. `snapd` is declared in `lib/common.sh` for that reason. Snap is unavailable in some containers (notably LXC); when it is, newsboat is skipped and the rest of the environment installs normally. A Proxmox VE host skips newsboat and `snapd` entirely.
- **newsboat in an LXC container** — an unprivileged container cannot attach the loop devices snapd needs, so its self-check refuses to run (`system does not fully support snapd`) and newsboat is skipped. To enable it, grant the container fuse and nesting on the Proxmox host and reboot it:

  ```sh
  pct set <vmid> -features nesting=1,fuse=1
  pct reboot <vmid>
  ```

  `squashfuse` is already declared alongside `snapd`, so once the host allows it snapd mounts snaps through FUSE instead and `dotup` installs newsboat on the next run.
- **newsboat configuration** — `newsboat/config` carries the Liminal Salt colors and is placed by `newsboat/install-config.sh`, which also overlays anything an optional private layer provides (a feed list, say). The theme installs whether or not that layer is present. Because the snap runs confined and cannot read hidden paths in the real home, the Linux routes receive copies rather than symlinks, so an edit reaches them on the next `dotup`.
- **WeeChat** — the IRC client, kept on the current upstream release. Homebrew tracks upstream on mac. On Linux the distribution's build trails by several releases (24.04 ships 4.1), so `dotup` adds weechat.org's own apt repo (key in `/etc/apt/keyrings/weechat.asc`, source in `/etc/apt/sources.list.d/weechat.sources`) and apt upgrades WeeChat with everything else. It installs `weechat-curses`, `weechat-plugins`, `weechat-python`, `weechat-perl`, and `weechat-headless`. The repo is added only once weechat.org publishes a build for the release and architecture; until then the distribution's own WeeChat installs under the same package names, and a later `dotup` moves to the weechat.org build when it appears. A Proxmox VE host skips WeeChat.
- **WeeChat configuration** — `weechat/settings.txt` carries the Liminal Salt colors as WeeChat `/set` commands, using terminal palette slots like newsboat's. WeeChat owns and rewrites its `.conf` files, so they are not linked: `weechat/install-config.sh` runs the commands in a headless WeeChat that saves them itself, so they win on every `dotup` and everything else you set in WeeChat, servers and `/secure` data included, survives. It works with WeeChat open in another terminal; that WeeChat keeps its old settings until you run `/reload` in it, which `dotup` reminds you of. IRC servers are not configured here: add them in WeeChat and keep passwords in `/secure`, never in either dotfiles repository.
- **[LazyVim](https://www.lazyvim.org)** as the neovim config, with this repo's overrides layered on top
- **Zsh** with [zsh-autosuggestions](https://github.com/zsh-users/zsh-autosuggestions) and [zsh-syntax-highlighting](https://github.com/zsh-users/zsh-syntax-highlighting), set as the default shell
- **JetBrains Mono Nerd Font** (powerline glyphs, icons, coding ligatures) — on `mac` and `workstation` only; servers render glyphs through your client terminal's font
- **<a id="docker"></a>Docker** — [Docker Engine](https://docs.docker.com/engine/install/) (CE, CLI, containerd, Buildx, Compose plugin) from Docker's own apt repo, on `vps` and `workstation` only; never on `proxmox` or `mac`. Works on Ubuntu, Debian, and distributions built on either (Mint, Pop!_OS, LMDE), and adds the user to the `docker` group. If `docker` is already provided another way — Docker Desktop's WSL integration, or the distro's `docker.io` package — it is left alone, since Docker's packages conflict with both
- **[Claude Code](https://code.claude.com)** — on `mac`, `workstation`, and `vps`, never `proxmox`. Installed with Anthropic's native installer into `~/.local/bin`, which keeps it updated in the background; `dotup` installs it where it's missing and runs `claude update`. Its configuration is placed in `~/.claude` as real files rather than links: `~/.claude/CLAUDE.md` is generated from `opencode/AGENTS.md` (the instructions shared with OpenCode) followed by `claude/CLAUDE.md` (Claude-only additions), and the keys in `claude/settings.json` are merged into `~/.claude/settings.json` on every `dotup`, so they win while anything Claude Code set locally (a theme, a model) survives. Removing a key from the repo leaves it on machines that already have it. The Liminal Salt Dark theme (`claude/themes/liminal-salt-dark.json`) is copied into `~/.claude/themes/` and selected by default through `claude/settings.json`; themes you make yourself in `/theme` are left alone. Sign-in and MCP servers live in `~/.claude.json`, which is never touched
- **Rust** via [rustup](https://rustup.rs) with the `rust-analyzer` component — on every route except `proxmox`, which only keeps an existing toolchain current
- **Symlinked configs** — `zshrc`, `tmux.conf`, `gitconfig`, `starship.toml`, `ghostty/config`, plus the Neovim/LazyVim overrides
- **Global OpenCode instructions** — `opencode/` is symlinked to `~/.config/opencode` and its `AGENTS.md` applies across repositories
- **OpenCode theme** — `opencode/cli-settings.json` selects the tracked Liminal Salt theme for the OpenCode TUI and turns on inline image previews for attachments and tool results. OpenCode writes its own preferences to `~/.config/opencode/cli.json`, so `dotup` merges the tracked keys into that file rather than linking it: they win, and anything set in OpenCode survives. Removing a key from the repo leaves it on machines that already have it
- **Agent skills** — `dotup` fetches Anthropic's current `frontend-design` skill into `~/.local/share/opencode/skills/` for OpenCode and, on the routes that get Claude Code, `~/.claude/skills/`. It replaces only the `frontend-design` folder in each
- **Optional private extension** — an adjacent private source may be synced when provisioned or updated, but is never required for the public configuration
- **Neovim system-clipboard yank** (`<leader>y` / `<leader>Y`) — OSC 52 forwarded by tmux over SSH, `xsel` on desktop/WSL

## Updating

Run `dotup` from any shell. It brings the machine to the state its route declares — upgrading what's there and installing anything missing or newly added to the config. It runs in this order:

1. **Dotfiles** — pulls this repo, and re-runs itself if `update.sh` changed
2. **Packages** — upgrades all system packages (Homebrew or apt) and installs any missing ones declared in [`lib/common.sh`](lib/common.sh), so the declared set is always complete. On Linux this is one `apt-get update`, one upgrade, and one install
3. **Tools** — installs or updates neovim, lazygit, starship, OpenCode, Claude Code, rust, and the Nerd Font where the route has them (arch-aware: x86_64 or arm64 where applicable). On Linux, newsboat's snap is installed if absent and refreshed; snapd already refreshes snaps on its own schedule, so `dotup` just pulls that forward. On mac, neovim, lazygit, starship, newsboat, and WeeChat ride along with the Homebrew upgrade
4. **Configs** — re-runs `install.sh` (re-symlinks everything and prunes links to removed files), syncs the optional private extension, places the newsboat, OpenCode, and Claude Code configs, applies the WeeChat settings, and fetches the agent skills
5. **Plugins** — installs or updates the zsh plugins, then syncs LazyVim plugins against the neovim just installed and rebuilds any outdated treesitter parsers
6. **Summary** — recommends a reboot when the Linux kernel or core libraries were updated, and lists any warnings

Linux package-configuration prompts never appear during `dotup`: apt answers each with its default and keeps locally modified config files. If another process such as unattended-upgrades holds apt's locks, `dotup` waits up to 10 minutes for it.

On a terminal, `dotup` shows the last three results, the running step with its elapsed time, and a bar counting steps; without one, it prints a line per result. Either way it ends with a summary of what was updated and, for each problem, the lines of output that matter. The full log is `~/.local/state/dotfiles/dotup.log`, with the previous run's beside it as `dotup.log.1`.

No step waits for input. If `sudo` needs a password, `dotup` asks for it once at the start; a step that asks for anything later is stopped and reported. Each step also has a generous time limit, except the apt upgrade, since stopping it partway could leave packages half installed.

Only one `dotup` runs at a time. If the dotfiles pull fails (offline, or local commits that have diverged), it warns and continues with the current checkout. A real file where a config link belongs, such as an existing `~/.zshrc`, is moved to a timestamped `.backup` beside it.

## Tests

`tests/run.sh` runs the suite: each test gets a temporary home with stub tools and no network, so it is safe on a machine in use. Pass part of a test's name to run only those. It needs bash, git, and jq; tests that need ShellCheck, nvim, or python3 are skipped where it is missing. GitHub Actions runs it on every push, along with the real `dotup` on Ubuntu, Debian, and macOS (`tests/smoke.sh`, which refuses to run outside CI).

Steps the environment cannot work without — the pull, the package manager, linking configs — stop the run. Everything else reports a warning and carries on. The exit status is `0` for a clean run, `1` when it stopped, and `2` when it finished with warnings.

Output is minimal, with colored status indicators (`✓` up to date, `→` updating, `✗` error). Re-select the platform with `dotup -p` or `dotup --platform`.

## Private dotfiles

Setup and `dotup` may sync an adjacent private extension using the machine's normal authentication. It is not part of this public repository and is never required: if it is missing, inaccessible, unauthorized, empty, or otherwise unavailable, setup and updates skip it safely and continue with the public configuration.

What this repository defines is only how an optional private layer is loaded:

- Private configuration, when present, can be exposed through `OPENCODE_CONFIG` by `zshrc` and merged over the global config.
- Optional private skills may be materialized into the registered skills directory without becoming part of this repository.
- Optional private Claude Code settings may be merged into `~/.claude/settings.json` after the tracked ones, so they win over them.
- Optional private WeeChat settings may be applied after the tracked ones, so they win over them.
- Optional private application configuration may be materialized into the location that application reads. Where an application runs confined (a snap, for instance) the files are copied rather than linked, so an edit to the private source reaches those machines on the next `dotup` rather than immediately.
- Future integrations should remain isolated from the public source of truth and require no public behavior when the private extension is absent.

Set `DOTFILES_PRIVATE_REPO` or `DOTFILES_PRIVATE_DIR` to override the default repository or local path.

## Options

Pass `-y` to skip the confirmation prompts (the shell reset, and the vps route's existing-user check). Without a terminal and without `-y`, both are treated as "no" — the reset is skipped, and a vps re-run stops before changing anything:

```sh
curl -fsSL https://raw.githubusercontent.com/irvj/dotfiles/main/setup.sh | bash -s mac -y
```
