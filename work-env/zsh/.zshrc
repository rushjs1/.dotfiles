for brew_bin in "${commands[brew]}" /opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew; do
  [[ -x "$brew_bin" ]] || continue
  eval "$("$brew_bin" shellenv)"
  break
done
unset brew_bin

typeset -U path PATH
[[ -d "$HOME/.local/bin" ]] && path=("$HOME/.local/bin" "${path[@]}")

PROMPT='%F{cyan}%~%f %# '
HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
HISTSIZE=2000
SAVEHIST=1000
setopt append_history hist_ignore_dups hist_verify

autoload -Uz compinit && compinit
bindkey '^[[A' history-search-backward
bindkey '^[[B' history-search-forward
if (( $+commands[fzf] )); then
  source <(fzf --zsh)
fi

for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  for plugin_dir in "${HOMEBREW_PREFIX:-/usr/local}/share" /usr/share/zsh/plugins /usr/share; do
    plugin_file="$plugin_dir/$plugin/$plugin.zsh"
    [[ -r "$plugin_file" ]] || continue
    source "$plugin_file"
    break
  done
done
unset plugin plugin_dir plugin_file
