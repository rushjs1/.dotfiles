# Try this in a clean shell with `zsh -f`, then `source ./theme.zsh`.
# Set ZSH_THEME_PLAIN=1 before sourcing to use standard terminal characters.

[[ -o interactive ]] || return 0

_zsh_theme_refresh() {
  emulate -L zsh

  local snapshot line branch commit xy marker
  local -A counts=(ahead 0 behind 0 conflicts 0 staged 0 unstaged 0 untracked 0)
  psvar[_zsh_theme_git_slot]=''
  psvar[_zsh_theme_git_dirty_slot]=''

  if snapshot=$(command git --no-optional-locks status --porcelain=v2 --branch \
      --ahead-behind --untracked-files=all 2>/dev/null); then
    for line in "${(@f)snapshot}"; do
      case $line in
        ('# branch.head '*) branch=${line#'# branch.head '} ;;
        ('# branch.oid '*) commit=${line#'# branch.oid '} ;;
        ('# branch.ab +'<->' -'<->)
          counts[ahead]=${${line#'# branch.ab +'}%% *}
          counts[behind]=${line##*-}
          ;;
        ([12]' '*)
          xy=${line[3,4]}
          [[ $xy[1] == . ]] || (( ++counts[staged] ))
          [[ $xy[2] == . ]] || (( ++counts[unstaged] ))
          ;;
        ('? '*) (( ++counts[untracked] )) ;;
        ('u '*) (( ++counts[conflicts] )) ;;
      esac
    done

    [[ $branch != '(detached)' ]] || branch="@${commit[1,7]}"
    if [[ -n $branch ]]; then
      local git_label=$branch
      for marker in ahead behind conflicts staged unstaged untracked; do
        if (( counts[$marker] )); then
          git_label+=" ${_zsh_theme_git_markers[$marker]}${counts[$marker]}"
        fi
      done
      # %v displays the label literally even when PROMPT_SUBST is enabled.
      psvar[_zsh_theme_git_slot]=$git_label
      if (( counts[conflicts] || counts[staged] || counts[unstaged] )); then
        psvar[_zsh_theme_git_dirty_slot]=1
      fi
    fi
  fi

  local node_path node_label version_directory
  psvar[_zsh_theme_node_slot]=''
  if node_path=$(whence -p node); then
    node_path=${node_path:A}
    node_label=system
    if [[ -n ${NVM_DIR:-} && $node_path == "${NVM_DIR:A}"/versions/node/*/bin/node ]]; then
      version_directory=${node_path:h:h}
      node_label=${version_directory:t}
    elif [[ -n ${FNM_DIR:-} && $node_path == "${FNM_DIR:A}"/node-versions/*/installation/bin/node ]]; then
      version_directory=${node_path:h:h:h}
      node_label=${version_directory:t}
    fi
    if (( _zsh_theme_plain )); then
      psvar[_zsh_theme_node_slot]="node $node_label"
    else
      psvar[_zsh_theme_node_slot]="$node_label "
    fi
  fi

  return 0
}

() {
  emulate -L zsh

  if (( ! ${+_zsh_theme_git_slot} )); then
    typeset -gi _zsh_theme_git_slot=$(( ${#psvar} + 1 ))
    typeset -gi _zsh_theme_node_slot=$(( _zsh_theme_git_slot + 1 ))
  fi
  if (( ! ${+_zsh_theme_git_dirty_slot} )); then
    local -i last_slot=${#psvar}
    if (( _zsh_theme_node_slot > last_slot )); then
      last_slot=$_zsh_theme_node_slot
    fi
    typeset -gi _zsh_theme_git_dirty_slot=$(( last_slot + 1 ))
  fi

  typeset -gi _zsh_theme_plain=0
  typeset -gA _zsh_theme_git_markers=(ahead '⇡' behind '⇣' conflicts '~' staged '+' unstaged '!' untracked '?')

  local os folder git_icon clock_icon marker
  local right_arrow='' left_arrow='' success='✔' failure='✘ %?'
  case $OSTYPE in
    (darwin*) os='' ;;
    (linux*) os='' ;;
    (*) os='zsh' ;;
  esac
  folder=' '
  git_icon='  '
  clock_icon=' '

  if [[ ${ZSH_THEME_PLAIN:-0} == 1 ]]; then
    _zsh_theme_plain=1
    for marker in "${(@k)_zsh_theme_git_markers}"; do
      _zsh_theme_git_markers[$marker]="$marker:"
    done
    case $OSTYPE in
      (darwin*) os=mac ;;
      (linux*) os=linux ;;
    esac
    folder=''
    git_icon='git '
    clock_icon=''
    right_arrow='>'
    left_arrow='<'
    success=ok
    failure='error %?'
  fi

  local green='#50ffa1' blue='#3173ec' mint='#53ffd0' yellow='#fff58b'
  local navy='#173b58' lavender='#c997f2' ink='#101923' white='#f0f3ff' red='#ff7474'

  local location="%K{$green}%F{$ink} $os %F{$green}%K{$blue}$right_arrow"
  location+="%F{$white} $folder%~ "
  local git_content="$right_arrow%F{$ink} $git_icon%${_zsh_theme_git_slot}v %k"
  local git_clean="%K{$mint}$git_content%F{$mint}$right_arrow"
  local git_dirty="%K{$yellow}$git_content%F{$yellow}$right_arrow"
  local git_block="%F{$blue}%${_zsh_theme_git_dirty_slot}(V|$git_dirty|$git_clean)"
  local location_end="%k%F{$blue}$right_arrow"
  PROMPT="$location%${_zsh_theme_git_slot}(V|$git_block|$location_end)%f "

  local result="%k%F{$navy}$left_arrow%K{$navy} %(?|%F{$green}$success|%F{$red}$failure) "
  local node_block="%F{$lavender}$left_arrow%K{$lavender}%F{$ink} %${_zsh_theme_node_slot}v "
  local clock="%F{$green}$left_arrow%K{$green}%F{$ink} %D{%I:%M:%S %p}$clock_icon %k%f"
  RPROMPT="$result%${_zsh_theme_node_slot}(V|$node_block|)$clock"

  autoload -Uz add-zsh-hook
  add-zsh-hook precmd _zsh_theme_refresh
}

setopt prompt_percent
