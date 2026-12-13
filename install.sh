#!/usr/bin/env bash
# Symlinks this repo's configs into ~/.config. Existing non-symlink dirs are
# moved aside as <name>.bak-<timestamp>, never deleted.
set -euo pipefail
DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
link() {
  local src="$DOTFILES/$1" dst="$HOME/.config/$1"
  mkdir -p "$HOME/.config"
  if [ -L "$dst" ]; then
    rm "$dst"
  elif [ -e "$dst" ]; then
    mv "$dst" "$dst.bak-$(date +%Y%m%d-%H%M%S)"
    echo "moved existing $dst aside"
  fi
  ln -s "$src" "$dst"
  echo "linked $dst -> $src"
}
link nvim
link wezterm
# starship reads a single file, not a dir
ln -sfn "$DOTFILES/starship/starship.toml" "$HOME/.config/starship.toml" && echo "linked ~/.config/starship.toml"
# herdr: link only config.toml (the dir also holds sockets, logs, session state)
mkdir -p "$HOME/.config/herdr"
dst="$HOME/.config/herdr/config.toml"
if [ -e "$dst" ] && [ ! -L "$dst" ]; then mv "$dst" "$dst.bak-$(date +%Y%m%d-%H%M%S)"; echo "moved existing $dst aside"; fi
ln -sfn "$DOTFILES/herdr/config.toml" "$dst" && echo "linked $dst"
if command -v herdr >/dev/null && ! herdr plugin list 2>/dev/null | grep -q '^- annotate '; then
  herdr plugin install --yes plannotator/herdr-annotate
fi
