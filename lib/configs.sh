#!/bin/bash
# Steps that put the tracked and private configuration in place. Sourced by
# update.sh.

# Link the tracked configs into place with install.sh, passing on its notices
# of files it moved aside.
link_configs() {
  local line

  run "$DOTFILES/install.sh" || die "config install failed"
  while IFS= read -r line; do
    note "$line"
  done < <(grep '^moved existing' <<< "$OUTPUT" || true)
  success "configs symlinked"
}

# The extension is optional, so a failure is reported and the update carries
# on with the public configuration.
sync_private() {
  run_script "private dotfiles sync failed, continuing without it" "$DOTFILES/sync-private.sh"
}

# Place the newsboat config. Runs after the private sync, so a private urls file
# reflects this run's pull, and after the snap install, so the snap's config
# location exists.
install_newsboat_config() {
  run_script "newsboat config install failed" "$DOTFILES/newsboat/install-config.sh"
}

# Merge the tracked OpenCode terminal client settings into its cli.json.
install_opencode_config() {
  run_script "opencode config install failed" "$DOTFILES/opencode/install-config.sh"
}

# Place the Claude Code config. Runs after the private sync, so a private
# settings overlay reflects this run's pull.
install_claude_config() {
  run_script "claude config install failed" "$DOTFILES/claude/install-config.sh"
}

# Apply the tracked WeeChat settings wherever WeeChat is installed (every
# route but a Proxmox VE host). Runs after the private sync, so a private
# overlay reflects this run's pull.
install_weechat_config() {
  if ! command -v weechat-headless &>/dev/null; then
    return 0
  fi
  run_script "weechat config install failed" "$DOTFILES/weechat/install-config.sh"
}

# Fetch the external skills for OpenCode, and for Claude Code on the routes
# that get it.
update_skills() {
  local skills_dirs=("$HOME/.local/share/opencode/skills")

  if claude_wanted; then
    skills_dirs+=("$HOME/.claude/skills")
  fi
  run_script "skill update failed" "$DOTFILES/opencode/update-skills.sh" "${skills_dirs[@]}"
}
