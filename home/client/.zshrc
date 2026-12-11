if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x /usr/local/bin/brew ]]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

typeset -U path PATH
[[ -d "$HOME/.local/bin" ]] && path=("$HOME/.local/bin" "${path[@]}")

if (( $+commands[fnm] )); then
  eval "$(fnm env --use-on-cd)"
  # zsh remembers where it found node. Forget that after fnm switches versions on cd. The hook needs a
  # function name; registering the rehash builtin directly turns it into a missing autoload function.
  _fnm_rehash() { builtin rehash; }
  autoload -Uz add-zsh-hook
  add-zsh-hook chpwd _fnm_rehash
fi

source "$HOME/.config/zsh/theme.zsh"
HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
HISTSIZE=2000
SAVEHIST=1000
setopt append_history hist_ignore_dups hist_verify

autoload -Uz compinit && compinit -i
bindkey '^[[A' history-search-backward
bindkey '^[[B' history-search-forward
if (( $+commands[fzf] )); then
  source <(fzf --zsh)
fi

for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  plugin_file="${HOMEBREW_PREFIX:-/opt/homebrew}/share/$plugin/$plugin.zsh"
  [[ -r "$plugin_file" ]] && source "$plugin_file"
done
unset plugin plugin_file
