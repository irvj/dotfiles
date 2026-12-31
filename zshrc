# --- history ---

HISTFILE=~/.zsh_history
HISTSIZE=10000
SAVEHIST=10000
setopt appendhistory
setopt sharehistory
setopt hist_ignore_dups

# --- timezone (for SSH forwarding via SendEnv TZ) ---

if [[ -z "$TZ" ]]; then
  if [[ -f /etc/timezone ]]; then
    export TZ=$(cat /etc/timezone)
  elif [[ -L /etc/localtime ]]; then
    export TZ=$(readlink /etc/localtime | sed 's|.*/zoneinfo/||')
  fi
fi

# --- homebrew (mac only) ---

if [[ -f ~/.dotfiles/.platform ]] && [[ "$(cat ~/.dotfiles/.platform)" == "mac" ]]; then
  if [[ -x /opt/homebrew/bin/brew ]]; then       # Apple Silicon
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -x /usr/local/bin/brew ]]; then        # Intel
    eval "$(/usr/local/bin/brew shellenv)"
  fi
fi

# --- nvm ---

export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"  # This loads nvm
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"  # This loads nvm bash_completion

# --- path ---

export PATH="$HOME/.opencode/bin:$HOME/.local/bin:/usr/local/bin:$PATH"

# snap puts binaries in /snap/bin, which only reaches PATH through
# /etc/profile.d in login shells; add it explicitly so newsboat resolves in
# every shell.
[[ -d /snap/bin ]] && export PATH="$PATH:/snap/bin"

# --- rust (cargo) ---

[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"

# --- plugins ---

# guarded so a shell opened before dotup has installed them (or after a failed
# clone) still starts cleanly; syntax-highlighting must stay last
[ -f ~/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh ] && source ~/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh
[ -f ~/.zsh/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ] && source ~/.zsh/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# --- starship prompt ---

# falls back to zsh's default prompt until starship is installed
command -v starship > /dev/null && eval "$(starship init zsh)"

# --- sudo esc-esc ---

# Prefix the current command line with sudo (bound to Esc Esc).
sudo-command-line() {
  BUFFER="sudo $BUFFER"
  zle end-of-line
}
zle -N sudo-command-line
bindkey '\e\e' sudo-command-line

# --- git aliases ---

alias gs='git status'
alias ga='git add'
alias gc='git commit'
alias gp='git push'
alias gl='git pull'
alias gd='git diff'
alias gco='git checkout'
alias gb='git branch'
alias gcl='git clone'
alias glog='git log --oneline --graph'
alias lg='lazygit'

# --- sparse clone ---

# Sparse-clone a repo, checking out only the given folders.
gcs() {
  if [[ $# -lt 2 ]]; then
    echo "usage: gcs <repo-url> <folder1> [folder2] ..."
    return 1
  fi

  local repo=$1
  shift

  local name=$(basename "$repo" .git)

  git clone --filter=blob:none --sparse "$repo" &&
    git -C "$name" sparse-checkout set --no-cone "$@"
}

alias gsa='git sparse-checkout add'
alias gsl='git sparse-checkout list'
alias gsd='git sparse-checkout disable'

# Print the git and sparse-checkout aliases.
ghelp() {
  local bold='\033[1m' dim='\033[2m' cyan='\033[36m' reset='\033[0m'

  echo ""
  echo "${bold} Git Aliases${reset}"
  echo "${dim} ──────────────────────────────────────${reset}"
  echo "  ${cyan}gs${reset}    git status"
  echo "  ${cyan}ga${reset}    git add"
  echo "  ${cyan}gc${reset}    git commit"
  echo "  ${cyan}gp${reset}    git push"
  echo "  ${cyan}gl${reset}    git pull"
  echo "  ${cyan}gd${reset}    git diff"
  echo "  ${cyan}gco${reset}   git checkout"
  echo "  ${cyan}gb${reset}    git branch"
  echo "  ${cyan}gcl${reset}   git clone"
  echo "  ${cyan}glog${reset}  git log --oneline --graph"
  echo "  ${cyan}lg${reset}    lazygit"
  echo ""
  echo "${bold} Sparse Checkout${reset}"
  echo "${dim} ──────────────────────────────────────${reset}"
  echo "  ${cyan}gcs${reset}   clone sparse  ${dim}<repo> <folder> ...${reset}"
  echo "  ${cyan}gsa${reset}   sparse-checkout add"
  echo "  ${cyan}gsl${reset}   sparse-checkout list"
  echo "  ${cyan}gsd${reset}   sparse-checkout disable"
  echo ""
}

# --- general aliases ---

alias ll='ls -la'
alias la='ls -a'
alias ..='cd ..'
alias ...='cd ../..'
alias v='nvim'
alias vim='nvim'
alias dotup='~/.dotfiles/update.sh'

# proxmox updates; only defined where the ansible repo is checked out. Runs
# from the repo so ansible-playbook picks up its ansible.cfg and inventory.
if [[ -d ~/GitHub/irvj/proxmox-ansible ]]; then
  pveup() { (cd ~/GitHub/irvj/proxmox-ansible && ansible-playbook update.yml "$@") }
fi

# --- extract function ---

# Extract an archive by its extension.
extract() {
  case "$1" in
    *.tar.gz|*.tgz) tar xzf "$1" ;;
    *.tar.bz2|*.tbz2) tar xjf "$1" ;;
    *.tar.xz) tar xJf "$1" ;;
    *.tar) tar xf "$1" ;;
    *.zip) unzip "$1" ;;
    *.gz) gunzip "$1" ;;
    *.bz2) bunzip2 "$1" ;;
    *.7z) 7z x "$1" ;;
    *) echo "unknown format: $1" ;;
  esac
}

# --- docker helpers ---

# List running containers with their localhost URLs.
docks() {
  local bold='\033[1m' dim='\033[2m' cyan='\033[36m' reset='\033[0m'

  echo ""
  echo "${bold} Docker Containers${reset}"
  echo "${dim} ──────────────────────────────────────${reset}"

  docker ps --format '{{.Names}}\t{{.Ports}}' | while IFS=$'\t' read -r name ports; do
    echo "$ports" | grep -oE '127\.0\.0\.1:[0-9]+' | while read -r addr; do
      local port="${addr#127.0.0.1:}"
      printf "  ${cyan}%-30s${reset} http://localhost:%s\n" "$name" "$port"
    done
  done

  echo ""
}

# Show commands for encrypted archives.
archives() {
  local bold='\033[1m' dim='\033[2m' cyan='\033[36m' reset='\033[0m'

  printf '\n%b\n' "${bold}Encrypted Archive Commands${reset}"
  printf '%b\n' "${dim}────────────────────────────────────────${reset}"

  printf '\n%b\n' "${bold}Encrypt a folder${reset}"
  printf '  %b\n' "${dim}Prompts twice for a passphrase. Leave it blank to have age generate one.${reset}"
  printf '  %b\n' "${cyan}tar -cz myfolder | age -p -o myfolder.tar.gz.age${reset}"

  printf '\n%b\n' "${bold}List contents without extracting (also tests the archive)${reset}"
  printf '  %b\n' "${cyan}age -d myfolder.tar.gz.age | tar -tz${reset}"

  printf '\n%b\n' "${bold}Decrypt and extract into the current directory${reset}"
  printf '  %b\n' "${cyan}age -d myfolder.tar.gz.age | tar -xz${reset}"

  printf '\n%b\n' "${bold}Change the passphrase${reset}"
  printf '  %b\n' "${cyan}age -d myfolder.tar.gz.age > myfolder.tar.gz${reset}"
  printf '  %b\n' "${cyan}age -p -o myfolder-new.tar.gz.age myfolder.tar.gz${reset}"
  printf '  %b\n' "${dim}Check that the new archive opens before deleting anything:${reset}"
  printf '  %b\n' "${cyan}age -d myfolder-new.tar.gz.age | tar -tz${reset}"
  printf '  %b\n' "${cyan}rm myfolder.tar.gz myfolder.tar.gz.age${reset}"

  printf '\n%b\n' "${bold}Use a key pair for automated backups${reset}"
  printf '  %b\n' "${dim}Create a key file once. This also prints the public key (age1...).${reset}"
  printf '  %b\n' "${cyan}age-keygen -o key.txt${reset}"
  printf '  %b\n' "${dim}Encrypt with the public key:${reset}"
  printf '  %b\n' "${cyan}tar -cz myfolder | age -r age1yourpublickey -o myfolder.tar.gz.age${reset}"
  printf '  %b\n' "${dim}Decrypt with the key file:${reset}"
  printf '  %b\n' "${cyan}age -d -i key.txt myfolder.tar.gz.age | tar -xz${reset}"
  printf '\n'
}

# --- editor ---

export EDITOR=nvim
export VISUAL=nvim
