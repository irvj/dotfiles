#!/bin/bash
set -eo pipefail

# Holds back the CI runner's own kernel and large packages (browsers, SDKs):
# they take minutes to upgrade and have nothing to do with dotup.

[[ "${CI:-}" == "true" ]] || { echo "refusing to run outside CI" >&2; exit 1; }

sudo apt-get update -qq
apt-get -s upgrade | awk '/^Inst /{print $2}' |
  xargs -r dpkg-query -W -f='${Installed-Size} ${Package}\n' |
  awk '$1 > 50000 || $2 ~ /^linux-/ {print $2}' |
  xargs -r sudo apt-mark hold
