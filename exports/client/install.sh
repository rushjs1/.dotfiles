#!/usr/bin/env bash
set -euo pipefail

dotfiles_dir_arg="."
[[ "${BASH_SOURCE[0]}" == */* ]] && dotfiles_dir_arg="${BASH_SOURCE[0]%/*}"
DOTFILES_DIR="$(CDPATH= cd -- "${dotfiles_dir_arg:-/}" && pwd -P && printf x)"
DOTFILES_DIR="${DOTFILES_DIR%$'\nx'}"

usage() {
  cat <<'EOF'
Usage: install.sh [--backup-conflicts] [--skip-packages] [--dry-run] [--help]

Install Homebrew packages (unless --skip-packages), safely back up conflicting
files, foreign symlinks, or real skill-folder copies when authorized, prune
dangling links from removed settings or skills, and link home/ with GNU Stow.

Options:
  --backup-conflicts  Back up conflicting files, foreign symlinks, and real skill
                      directories into ~/.dotfiles-backups/ without prompting
  --skip-packages     Skip Homebrew and brew bundle; link and prune settings only
  --dry-run, -n       Preview backups, stale link prunes, and links without writing
  --help, -h          Show this help message
EOF
}

backup_conflicts=0 skip_packages=0 dry_run=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --backup-conflicts) backup_conflicts=1 ;;
    --skip-packages)    skip_packages=1 ;;
    --dry-run|-n)       dry_run=1 ;;
    --help|-h)          usage; exit 0 ;;
    *)                  printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

[[ -n "${HOME:-}" && -d "$HOME" ]] || { printf 'HOME must be an existing directory: %s\n' "${HOME:-}" >&2; exit 1; }
TARGET_HOME="$(CDPATH= cd -- "$HOME" && pwd -P && printf x)"
TARGET_HOME="${TARGET_HOME%$'\nx'}"
[[ -d "$DOTFILES_DIR/home" ]] || { printf 'Missing package directory: %s/home\n' "$DOTFILES_DIR" >&2; exit 1; }

run_inspect() {
  perl - "$@" <<'PERL'
use strict;
use warnings;
use Errno qw(ENOENT ENOTDIR);
use File::Basename qw(dirname);
use File::Spec;

my @SKILL_ROOTS = ('.agents/skills', '.claude/skills');
my %SKILL_ROOT_SET = map { $_ => 1 } @SKILL_ROOTS;
my %SHARED_CONTAINERS = map { $_ => 1 } (
  '.config', '.local', '.local/share',
  'Library', 'Library/Application Support', 'Library/Application Support/Code',
);
my %SKILL_ANCESTORS;
for my $root (@SKILL_ROOTS) {
  for (my $d = $root; $d ne '.'; $d = dirname($d)) { $SKILL_ANCESTORS{$d} = 1; }
}

sub _lexical_parts {
  my ($raw, $forbid_symlink_dotdot) = @_;
  my @out;
  for my $seg (split m{/}, $raw, -1) {
    next if $seg eq '' || $seg eq '.';
    if ($seg eq '..') {
      return undef if $forbid_symlink_dotdot && @out && -l ('/' . join('/', @out));
      pop @out if @out;
    } else {
      push @out, $seg;
    }
  }
  return \@out;
}

sub link_points_to {
  my ($link, $expected, $require_rel) = @_;
  my $dest = readlink($link);
  return 0 unless defined $dest;
  return 0 if $require_rel && $dest =~ m{^/};
  my $parts = _lexical_parts(($dest =~ m{^/}) ? $dest : dirname($link) . "/$dest", 1);
  return defined($parts) && ('/' . join('/', @$parts)) eq $expected ? 1 : 0;
}

sub is_stow_canonical_link {
  my ($repo, $target, $rel) = @_;
  my $link = "$target/$rel";
  my $dest = readlink($link);
  return 0 unless defined $dest;
  my $rel_stow = File::Spec->abs2rel($repo, $target);
  my $prefix = '../' x ($rel =~ tr{/}{/});
  my $exp_rel = $rel_stow eq '.' ? "${prefix}home/$rel" : "$prefix$rel_stow/home/$rel";
  return $dest eq $exp_rel && link_points_to($link, "$repo/home/$rel", 1) ? 1 : 0;
}

sub _lstat_ok {
  return 1 if lstat($_[0]);
  return 0 if $!{ENOENT} || $!{ENOTDIR};
  die "Cannot inspect $_[0]: $!\n";
}

sub _stat_exists {
  return 1 if stat($_[0]);
  return 0 if $!{ENOENT} || $!{ENOTDIR};
  die "Cannot inspect $_[0]: $!\n";
}

sub is_real_dir_path {
  my ($base, $rel) = @_;
  my $cur = $base;
  for my $seg (split m{/}, $rel, -1) {
    next if $seg eq '' || $seg eq '.';
    $cur .= "/$seg";
    return 0 unless _lstat_ok($cur) && !-l _ && -d _;
  }
  return 1;
}

sub find_bad_ancestor {
  my ($base, $rel) = @_;
  my @segs = grep { $_ ne '' && $_ ne '.' } split m{/}, $rel, -1;
  pop @segs;
  my $pfx = '';
  for my $seg (@segs) {
    $pfx = length($pfx) ? "$pfx/$seg" : $seg;
    return undef unless _lstat_ok("$base/$pfx");
    return $pfx if -l _ || !-d _;
  }
  return undef;
}

sub parse_skill_rel {
  my ($rel) = @_;
  for my $root (@SKILL_ROOTS) {
    return ($root, $1) if $rel =~ m{\A\Q$root\E/([^/]+)\z} && $1 ne '.DS_Store';
  }
  return ();
}

sub walk_package {
  my ($pkg) = @_;
  my (@configs, @skills);
  my @stack = ('');
  while (@stack) {
    my $dir = pop @stack;
    my $abs = $dir eq '' ? $pkg : "$pkg/$dir";
    opendir(my $dh, $abs) or die "Cannot read $abs: $!\n";
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir($dh);
    if ($SKILL_ROOT_SET{$dir}) {
      push @skills, map { "$dir/$_" } grep { $_ ne '.DS_Store' } @entries;
      next;
    }
    for my $name (@entries) {
      my $rel = $dir eq '' ? $name : "$dir/$name";
      my $full = "$pkg/$rel";
      if (-l $full || -f $full) { push @configs, $rel unless $name eq '.DS_Store'; }
      elsif (-d $full)          { push @stack, $rel; }
    }
  }
  return ([sort @configs], [sort @skills]);
}

sub walk_symlinks {
  my ($base, $rel_dir, $max_depth, $cb, $strict) = @_;
  my @stack = ([$rel_dir, 0]);
  while (@stack) {
    my ($cur, $depth) = @{ pop @stack };
    my $abs = $cur eq '' ? $base : "$base/$cur";
    my $dh;
    if (!opendir($dh, $abs)) {
      die "Cannot read directory $abs: $!\n" if $strict || $depth == 0;
      next;
    }
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir($dh);
    for my $name (@entries) {
      my $rel = $cur eq '' ? $name : "$cur/$name";
      my $full = "$base/$rel";
      if (!lstat($full)) {
        next if $!{ENOENT} || $!{ENOTDIR};
        die "Cannot inspect $full: $!\n" if $strict || $depth == 0;
        next;
      }
      if (-l _) { $cb->($rel, $full); }
      elsif (-d _ && (!defined($max_depth) || $depth + 1 < $max_depth)) {
        push @stack, [$rel, $depth + 1];
      }
    }
  }
}

sub is_owned_folded_ancestor {
  my ($repo, $target, $bad) = @_;
  return 0 if $SHARED_CONTAINERS{$bad} || $SKILL_ANCESTORS{$bad};
  return -l "$target/$bad" && -d "$repo/home/$bad" && !-l "$repo/home/$bad"
    && is_stow_canonical_link($repo, $target, $bad) ? 1 : 0;
}

my $cmd = shift @ARGV // die "Missing inspect command\n";

if ($cmd eq 'preflight') {
  my ($repo, $target) = @ARGV;
  my ($configs, $skills) = walk_package("$repo/home");
  my (%anc_seen, %bad_skill_root, @blockers);

  my $check_target = sub {
    my ($rel, $dir_kind, $dir_msg) = @_;
    my $dest = "$target/$rel";
    return unless _lstat_ok($dest);
    if (-l _) {
      push @blockers, ['conflict_symlink', $rel, readlink($dest)]
        unless is_stow_canonical_link($repo, $target, $rel);
    } elsif (-d _) { push @blockers, [$dir_kind,          $rel, $dir_msg]; }
    elsif (-f _)   { push @blockers, ['conflict_file',    $rel, 'existing file']; }
    else           { push @blockers, ['conflict_special', $rel, 'special file']; }
  };

  for my $root (@SKILL_ROOTS) {
    my $bad = find_bad_ancestor($target, "$root/placeholder");
    next unless defined $bad;
    $bad_skill_root{$root} = 1;
    next if $anc_seen{$bad}++;
    push @blockers, -l "$target/$bad"
      ? ['skill_parent_symlink', $bad, readlink("$target/$bad")]
      : ['skill_parent_file', $bad, 'not a directory'];
  }

  for my $rel (@$configs) {
    if (defined(my $bad = find_bad_ancestor($target, $rel))) {
      next if is_owned_folded_ancestor($repo, $target, $bad) || $anc_seen{$bad}++;
      if (-l "$target/$bad") {
        push @blockers, [$SHARED_CONTAINERS{$bad} ? 'shared_parent_symlink' : 'parent_symlink', $bad, readlink("$target/$bad")];
      } elsif (-f "$target/$bad") {
        push @blockers, [$SHARED_CONTAINERS{$bad} ? 'shared_parent_file' : 'parent_file', $bad, 'not a directory'];
      } else {
        push @blockers, ['parent_special', $bad, 'special file'];
      }
      next;
    }
    $check_target->($rel, 'conflict_dir', 'existing directory');
  }

  for my $rel (@$skills) {
    my ($root, $name) = parse_skill_rel($rel);
    next unless defined($name) && !$bad_skill_root{$root};
    $check_target->($rel, 'conflict_skill_dir', 'existing skill directory');
  }

  print "$_->[0]\0$_->[1]\0$_->[2]\0" for @blockers;
} elsif ($cmd eq 'check-backup-item') {
  my ($repo, $target, $kind, $rel) = @ARGV;
  if ($SHARED_CONTAINERS{$rel} || $SKILL_ANCESTORS{$rel}) { print "disallowed_kind\n"; }
  elsif (defined(find_bad_ancestor($target, $rel)))       { print "bad_ancestor\n"; }
  elsif (!_lstat_ok("$target/$rel"))                      { print "missing\n"; }
  else {
    my ($is_l, $is_d, $is_f) = (-l _, -d _, -f _);
    if ($is_l && is_stow_canonical_link($repo, $target, $rel)) { print "owned_link\n"; }
    elsif ($kind eq 'conflict_skill_dir') {
      my (undef, $name) = parse_skill_rel($rel);
      print(defined($name) && (-e "$repo/home/$rel" || -l "$repo/home/$rel") && $is_d && !$is_l ? "ok\n" : "type_changed\n");
    } elsif ($is_d && !$is_l) {
      print "real_dir\n";
    } elsif ($kind eq 'conflict_symlink' || $kind eq 'parent_symlink') {
      print($is_l ? "ok\n" : "type_changed\n");
    } elsif ($kind eq 'conflict_file' || $kind eq 'parent_file') {
      print($is_f && !$is_l ? "ok\n" : "type_changed\n");
    } else {
      print "disallowed_kind\n";
    }
  }
} elsif ($cmd eq 'prune-stale') {
  my ($repo, $target, $dry_run) = @ARGV;
  my $pkg = "$repo/home";
  my ($configs) = walk_package($pkg);
  my (%seen, %seen_root, @extra_roots, @cands);
  for my $rel (@$configs) {
    next if index($rel, '/') < 0 || index($rel, '.config/') == 0;
    my $r = $rel =~ m{^\.local/share/([^/]+)/}                        ? ".local/share/$1"
          : $rel =~ m{^Library/Application Support/([^/]+)/([^/]+)/}  ? "Library/Application Support/$1/$2"
          : $rel =~ m{^Library/([^/]+)/}                              ? "Library/$1"
          : (split m{/}, $rel, 2)[0];
    push @extra_roots, $r unless $seen_root{$r}++;
  }
  my $add = sub {
    my ($rel, $full) = @_;
    return if $seen{$rel}++ || !-l $full;
    # Check checkout ownership FIRST so unrelated symlinks (mode-000 targets, ELOOP) are never stat'd.
    my $owned = link_points_to($full, "$pkg/$rel", 1);
    if (!$owned) {
      my ($root, $name) = parse_skill_rel($rel);
      $owned = 1 if defined($root) && $root eq '.claude/skills'
        && link_points_to($full, "$pkg/.agents/skills/$name", 1);
    }
    push @cands, $rel if $owned && !_stat_exists($full);
  };

  walk_symlinks($target, '', 1, $add, 1);
  for my $scan (
    ['.agents/skills', undef, 0], ['.claude/skills', undef, 0], ['.config', undef, 0],
    ['Library/Application Support/Code', 1, 1], ['Library/Application Support/Code/User', undef, 1],
    ['Library/Preferences', 2, 0], ['.local/share', 1, 0],
  ) {
    walk_symlinks($target, $scan->[0], $scan->[1], $add, $scan->[2]) if is_real_dir_path($target, $scan->[0]);
  }
  if (is_real_dir_path($target, 'Library') && _lstat_ok("$target/Library/Preferences") && -l _) {
    $add->('Library/Preferences', "$target/Library/Preferences");
  }
  for my $root (@extra_roots) {
    next if $root eq 'Library/Application Support/Code/User' || $root eq 'Library/Preferences';
    my $parent = dirname($root);
    if (($parent eq '.' || is_real_dir_path($target, $parent)) && _lstat_ok("$target/$root") && -l _) {
      $add->($root, "$target/$root");
    } elsif (is_real_dir_path($target, $root)) {
      walk_symlinks($target, $root, undef, $add, 1);
    }
  }

  for my $rel (@cands) {
    if ($dry_run) { print "PRUNE: $rel\n"; }
    else {
      unlink("$target/$rel") or die "Failed to remove stale link $target/$rel: $!\n";
      print "PRUNED: $rel\n";
    }
  }
} elsif ($cmd eq 'prospective') {
  my ($repo, $target) = @ARGV;
  my ($configs, $skills) = walk_package("$repo/home");
  for my $rel (@$configs) {
    my $bad = find_bad_ancestor($target, $rel);
    next if defined($bad) && is_owned_folded_ancestor($repo, $target, $bad);
    print "LINK: $rel => $repo/home/$rel\n" unless is_stow_canonical_link($repo, $target, $rel);
  }
  for my $rel (@$skills) {
    print "LINK: $rel => $repo/home/$rel\n" unless is_stow_canonical_link($repo, $target, $rel);
  }
} else {
  die "Unknown inspect command: $cmd\n";
}
PERL
}

format_blocker() {
  local kind="$1" rel="$2" detail="$3"
  case "$kind" in
    parent_symlink)        printf 'Conflict: parent path is a symlink: %s -> %s\n' "$TARGET_HOME/$rel" "$detail" ;;
    parent_file)           printf 'Conflict: parent path is not a directory: %s\n' "$TARGET_HOME/$rel" ;;
    parent_special)        printf 'Conflict: parent path is a special file: %s\n' "$TARGET_HOME/$rel" ;;
    shared_parent_symlink) printf 'Conflict: shared parent directory is a symlink: %s -> %s\n' "$TARGET_HOME/$rel" "$detail" ;;
    shared_parent_file)    printf 'Conflict: shared parent directory is not a directory: %s\n' "$TARGET_HOME/$rel" ;;
    skill_parent_symlink)  printf 'Conflict: shared skill directory ancestor is a symlink: %s -> %s\n' "$TARGET_HOME/$rel" "$detail" ;;
    skill_parent_file)     printf 'Conflict: shared skill directory ancestor is not a directory: %s\n' "$TARGET_HOME/$rel" ;;
    conflict_symlink)      printf 'Conflict: symlink points elsewhere: %s -> %s\n' "$TARGET_HOME/$rel" "$detail" ;;
    conflict_skill_dir)    printf 'Conflict: existing skill directory at target path: %s\n' "$TARGET_HOME/$rel" ;;
    conflict_dir)          printf 'Conflict: existing directory at target path: %s\n' "$TARGET_HOME/$rel" ;;
    conflict_file)         printf 'Conflict: existing target path: %s\n' "$TARGET_HOME/$rel" ;;
    conflict_special)      printf 'Conflict: existing special file at target path: %s\n' "$TARGET_HOME/$rel" ;;
    *)                     printf 'Conflict (%s): %s\n' "$kind" "$TARGET_HOME/$rel" ;;
  esac
}

check_backup_root_safe() {
  local root_dir="$TARGET_HOME/.dotfiles-backups"
  if [[ -L "$root_dir" ]]; then
    printf 'Refusing to write backups through symlinked directory: %s\n' "$root_dir" >&2; return 1
  elif [[ -e "$root_dir" && ! -d "$root_dir" ]]; then
    printf 'Backup root exists and is not a directory: %s\n' "$root_dir" >&2; return 1
  elif [[ -d "$root_dir" && ( ! -r "$root_dir" || ! -w "$root_dir" || ! -x "$root_dir" ) ]]; then
    printf 'Backup root is not readable and writable: %s\n' "$root_dir" >&2; return 1
  fi
}

stow_sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-stow.XXXXXX")"
trap 'rm -rf -- "$stow_sandbox"' EXIT

stow_home() {
  # Isolate GNU Stow from ambient .stowrc/.stow-global-ignore so only .DS_Store is skipped.
  mkdir -p "$stow_sandbox/run"
  printf '\\.DS_Store\n' > "$stow_sandbox/run/.stow-global-ignore"
  (
    cd -- "$stow_sandbox/run"
    HOME="$stow_sandbox/run" stow --dir="$DOTFILES_DIR" --target="$TARGET_HOME" \
      '--ignore=(^|/)\.DS_Store$' "$@" home
  )
}

SHARED_REAL_DIRS=(
  ".config" ".local" ".local/share"
  "Library" "Library/Application Support" "Library/Application Support/Code"
  ".config/herdr" "Library/Application Support/Code/User"
  ".agents/skills" ".claude/skills"
)

# 1. Inspect target before running Homebrew, prompts, backups, or Stow.
run_inspect preflight "$DOTFILES_DIR" "$TARGET_HOME" > "$stow_sandbox/preflight"
hard_msgs=() backup_rels=() backup_kinds=()
while IFS= read -r -d '' b_kind && IFS= read -r -d '' b_rel && IFS= read -r -d '' b_detail; do
  case "$b_kind" in
    conflict_file|conflict_symlink|conflict_skill_dir|parent_file|parent_symlink)
      backup_rels+=("$b_rel"); backup_kinds+=("$b_kind") ;;
    *) hard_msgs+=("$(format_blocker "$b_kind" "$b_rel" "$b_detail")") ;;
  esac
done < "$stow_sandbox/preflight"

if [[ ${#hard_msgs[@]} -gt 0 ]]; then
  printf '%s\n' "${hard_msgs[@]}" >&2
  printf 'No settings were linked. Blocking directories or shared parent paths above require manual review.\n' >&2
  exit 1
fi

# Verify stale-link scan readability BEFORE prompts, Homebrew, or any backup moves.
run_inspect prune-stale "$DOTFILES_DIR" "$TARGET_HOME" 1 > "$stow_sandbox/pruned"

if [[ ${#backup_rels[@]} -gt 0 ]]; then
  if ((backup_conflicts == 0)); then
    printf 'Conflicting paths found in %s:\n' "$TARGET_HOME" >&2
    for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
      printf '  %s/%s (%s)\n' "$TARGET_HOME" "${backup_rels[$idx]}" "${backup_kinds[$idx]}" >&2
    done
    if ((dry_run == 0)) && [[ -t 0 && -t 1 ]]; then
      printf 'Back up these %d path(s) to %s/.dotfiles-backups/ and continue? [y/N] ' "${#backup_rels[@]}" "$TARGET_HOME"
      reply=""
      if ! read -r reply; then printf '\n' >&2; reply=""; fi
      case "$reply" in
        y|Y|yes|YES) backup_conflicts=1 ;;
        *) printf 'Aborted; no settings were changed.\n' >&2; exit 1 ;;
      esac
    else
      q="'" esc="'\\''"
      rerun_hint="'${0//$q/$esc}' --backup-conflicts"
      ((skip_packages)) && rerun_hint="$rerun_hint --skip-packages"
      printf 'No settings were linked. Move the conflicting paths aside or rerun with: %s\n' "$rerun_hint" >&2
      exit 1
    fi
  fi
  check_backup_root_safe || exit 1
  if ((dry_run)); then
    printf 'Would back up %d conflicting path(s) to %s/.dotfiles-backups/install-conflicts-<timestamp>/\n' \
      "${#backup_rels[@]}" "$TARGET_HOME"
    for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
      printf '  WOULD BACK UP: %s (%s)\n' "${backup_rels[$idx]}" "${backup_kinds[$idx]}"
    done
  fi
fi

# 2. Install Homebrew packages unless --skip-packages.
bundle_failed=0
if ((skip_packages)); then
  echo "Skipping Homebrew packages (--skip-packages)"
elif ((dry_run)); then
  printf 'Would run: brew bundle --no-upgrade --file=%s/Brewfile\n' "$DOTFILES_DIR"
else
  if ! command -v brew >/dev/null 2>&1; then
    for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew; do
      if [[ -x "$brew_bin" ]]; then eval "$("$brew_bin" shellenv)"; break; fi
    done
  fi
  if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew is not installed. Install it from https://brew.sh, then run this script again." >&2
    exit 1
  fi
  echo "Installing Homebrew packages"
  brew bundle --no-upgrade --file="$DOTFILES_DIR/Brewfile" || bundle_failed=1
fi

# 3. Verify GNU Stow before moving any backups or creating directories.
stow_present=1
if ! command -v stow >/dev/null 2>&1; then
  stow_present=0
  if ((dry_run && skip_packages == 0)); then
    echo "GNU Stow is not installed yet (would be installed by Homebrew); showing prospective links"
  elif ((skip_packages)); then
    echo "GNU Stow is not installed. Install stow or rerun without --skip-packages." >&2; exit 1
  else
    echo "Stow did not install, so no settings were changed. Fix the errors above, then run this script again." >&2; exit 1
  fi
fi

# 4. Dry-run preview without creating directories or modifying files.
if ((dry_run)); then
  [[ -s "$stow_sandbox/pruned" ]] && cat "$stow_sandbox/pruned"
  missing_shared_dir=0
  for shared_dir in "${SHARED_REAL_DIRS[@]}"; do
    if [[ -d "$DOTFILES_DIR/home/$shared_dir" && ! -d "$TARGET_HOME/$shared_dir" ]]; then
      missing_shared_dir=1; break
    fi
  done
  if ((stow_present == 0 || missing_shared_dir)) || [[ ${#backup_rels[@]} -gt 0 || -s "$stow_sandbox/pruned" ]]; then
    run_inspect prospective "$DOTFILES_DIR" "$TARGET_HOME"
  else
    stow_home --no --verbose
  fi
  echo "Dry run complete (no files changed)"
  exit 0
fi

# 5. Back up authorized conflicting files, foreign symlinks, and real skill directories.
backup_dir="" moved=0
if [[ ${#backup_rels[@]} -gt 0 ]]; then
  mkdir -p "$TARGET_HOME/.dotfiles-backups"
  backup_dir="$(mktemp -d "$TARGET_HOME/.dotfiles-backups/install-conflicts-$(date +%Y%m%d-%H%M%S).XXXXXX" && printf x)"
  backup_dir="${backup_dir%$'\nx'}"
  chmod 700 "$backup_dir" || { rmdir -- "$backup_dir" 2>/dev/null || true; exit 1; }
  printf 'Backing up %d conflicting path(s) to %s\n' "${#backup_rels[@]}" "$backup_dir"

  for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
    kind="${backup_kinds[$idx]}" rel="${backup_rels[$idx]}"
    status_item="$(run_inspect check-backup-item "$DOTFILES_DIR" "$TARGET_HOME" "$kind" "$rel")"
    dst="$backup_dir/$rel" reason=""
    case "$status_item" in
      missing) continue ;;
      ok) ;;
      *) reason="$rel ($status_item)" ;;
    esac
    if [[ -z "$reason" && ( -e "$dst" || -L "$dst" ) ]]; then
      reason="backup destination already exists: $dst"
    elif [[ -z "$reason" ]] && ! { mkdir -p -- "${dst%/*}" && mv -- "$TARGET_HOME/$rel" "$dst"; }; then
      reason="failed while moving $rel"
    fi
    if [[ -n "$reason" ]]; then
      printf 'Backup aborted: %s (%d completed backup(s) remain in %s)\n' "$reason" "$moved" "$backup_dir" >&2
      exit 1
    fi
    moved=$((moved + 1))
    printf '  BACKED UP: %s -> %s\n' "$rel" "$dst"
  done
fi

# 6. Prune exact dangling links owned by this checkout and keep shared containers real before Stow.
run_inspect prune-stale "$DOTFILES_DIR" "$TARGET_HOME" 0
for shared_dir in "${SHARED_REAL_DIRS[@]}"; do
  if [[ -d "$DOTFILES_DIR/home/$shared_dir" ]]; then mkdir -p "$TARGET_HOME/$shared_dir"; fi
done

if ! conflicts="$(stow_home --no 2>&1)"; then
  echo "$conflicts" >&2
  if [[ -n "$backup_dir" ]]; then printf 'Linking failed after dry run; backed-up paths remain preserved in %s\n' "$backup_dir" >&2
  else echo "No settings were linked because of the conflicts above." >&2; fi
  exit 1
fi

echo "Linking config files"
if ! stow_home; then
  [[ -n "$backup_dir" ]] && printf 'Linking failed; backed-up paths remain preserved in %s\n' "$backup_dir" >&2
  exit 1
fi

if ((bundle_failed)); then
  echo "Some Homebrew packages did not install. The settings are linked. Fix the errors above, then run this script again." >&2
  exit 1
fi
echo "Completed"
