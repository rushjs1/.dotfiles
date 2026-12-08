#!/usr/bin/env bash
set -euo pipefail

case "${BASH_SOURCE[0]}" in
  */*) dotfiles_dir_arg="${BASH_SOURCE[0]%/*}" ;;
  *) dotfiles_dir_arg="." ;;
esac
[[ -n "$dotfiles_dir_arg" ]] || dotfiles_dir_arg="/"
DOTFILES_DIR="$(CDPATH= cd -- "$dotfiles_dir_arg" && pwd -P && printf x)"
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

backup_conflicts=0
skip_packages=0
dry_run=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --backup-conflicts) backup_conflicts=1; shift ;;
    --skip-packages)    skip_packages=1; shift ;;
    --dry-run|-n)       dry_run=1; shift ;;
    --help|-h)          usage; exit 0 ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "${HOME:-}" || ! -d "$HOME" ]]; then
  printf 'HOME must be an existing directory: %s\n' "${HOME:-}" >&2
  exit 1
fi
TARGET_HOME="$(CDPATH= cd -- "$HOME" && pwd -P && printf x)"
TARGET_HOME="${TARGET_HOME%$'\nx'}"

if [[ ! -d "$DOTFILES_DIR/home" ]]; then
  printf 'Missing package directory: %s/home\n' "$DOTFILES_DIR" >&2
  exit 1
fi

run_inspect() {
  perl - "$@" <<'PERL'
use strict;
use warnings;
use Errno qw(ENOENT ENOTDIR);
use File::Basename qw(basename dirname);
use File::Spec;

my @SKILL_ROOTS = ('.agents/skills', '.claude/skills');
my %SKILL_ROOT_SET = map { $_ => 1 } @SKILL_ROOTS;
my %SHARED_CONTAINERS = map { $_ => 1 } (
  '.config', '.local', '.local/share',
  'Library', 'Library/Application Support', 'Library/Application Support/Code',
);
my %SKILL_ANCESTORS = map { $_ => 1 } (
  '.agents', '.agents/skills', '.claude', '.claude/skills',
);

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
  return (defined $parts && ('/' . join('/', @$parts)) eq $expected) ? 1 : 0;
}

sub stow_expected_rel {
  my ($stow_dir, $target, $rel, $pkg_rel) = @_;
  my $rel_stow = File::Spec->abs2rel($stow_dir, $target);
  my $depth = ($rel =~ tr{/}{/});
  my $prefix = ('../' x $depth);
  return ($rel_stow eq '.') ? "$prefix$pkg_rel" : "$prefix$rel_stow/$pkg_rel";
}

sub is_stow_canonical_link {
  my ($repo, $target, $rel) = @_;
  my $link = "$target/$rel";
  my $dest = readlink($link);
  return 0 unless defined $dest;
  return 0 unless $dest eq stow_expected_rel($repo, $target, $rel, "home/$rel");
  return link_points_to($link, "$repo/home/$rel", 1);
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
    return 0 unless _lstat_ok($cur);
    return 0 if -l _ || !-d _;
  }
  return 1;
}

sub find_bad_ancestor {
  my ($base, $rel) = @_;
  my @segs = grep { $_ ne '' && $_ ne '.' } split m{/}, $rel, -1;
  pop @segs;
  my ($cur, @pfx) = ($base);
  for my $seg (@segs) {
    push @pfx, $seg;
    $cur .= "/$seg";
    return undef unless _lstat_ok($cur);
    return join('/', @pfx) if -l _ || !-d _;
  }
  return undef;
}

sub parse_skill_rel {
  my ($rel) = @_;
  for my $root (@SKILL_ROOTS) {
    next unless index($rel, "$root/") == 0;
    my $name = substr($rel, length($root) + 1);
    return ($root, $name) if length($name) && index($name, '/') < 0 && $name ne '.DS_Store';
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
      for my $name (@entries) {
        next if $name eq '.DS_Store';
        push @skills, "$dir/$name";
      }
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
  my $pkg = "$repo/home";
  return 0 if $SHARED_CONTAINERS{$bad} || $SKILL_ANCESTORS{$bad};
  return (-l "$target/$bad" && -d "$pkg/$bad" && !-l "$pkg/$bad"
    && is_stow_canonical_link($repo, $target, $bad)) ? 1 : 0;
}

my $cmd = shift @ARGV // die "Missing inspect command\n";

if ($cmd eq 'preflight') {
  my ($repo, $target) = @ARGV;
  my $pkg = "$repo/home";
  my ($configs, $skills) = walk_package($pkg);
  my (%anc_seen, %bad_skill_root, @blockers);

  for my $root (@SKILL_ROOTS) {
    my $bad = find_bad_ancestor($target, "$root/placeholder");
    if (defined $bad) {
      $bad_skill_root{$root} = 1;
      if (!$anc_seen{$bad}++) {
        push @blockers, -l "$target/$bad"
          ? ['skill_parent_symlink', $bad, readlink("$target/$bad")]
          : ['skill_parent_file', $bad, 'not a directory'];
      }
    }
  }

  for my $rel (@$configs) {
    if (defined(my $bad = find_bad_ancestor($target, $rel))) {
      next if is_owned_folded_ancestor($repo, $target, $bad) || $anc_seen{$bad}++;
      my $sym_kind  = $SHARED_CONTAINERS{$bad} ? 'shared_parent_symlink' : 'parent_symlink';
      my $file_kind = $SHARED_CONTAINERS{$bad} ? 'shared_parent_file'    : 'parent_file';
      if (-l "$target/$bad") {
        push @blockers, [$sym_kind, $bad, readlink("$target/$bad")];
      } elsif (-f "$target/$bad") {
        push @blockers, [$file_kind, $bad, 'not a directory'];
      } else {
        push @blockers, ['parent_special', $bad, 'special file'];
      }
      next;
    }
    my $dest = "$target/$rel";
    if (!_lstat_ok($dest)) { next; }
    elsif (-l _) {
      next if is_stow_canonical_link($repo, $target, $rel);
      push @blockers, ['conflict_symlink', $rel, readlink($dest)];
    } elsif (-d _) {
      push @blockers, ['conflict_dir', $rel, 'existing directory'];
    } elsif (-f _) {
      push @blockers, ['conflict_file', $rel, 'existing file'];
    } else {
      push @blockers, ['conflict_special', $rel, 'special file'];
    }
  }

  for my $rel (@$skills) {
    my ($root, $name) = parse_skill_rel($rel);
    next unless defined $name;
    next if $bad_skill_root{$root};
    my $dest = "$target/$rel";
    if (!_lstat_ok($dest)) { next; }
    elsif (-l _) {
      next if is_stow_canonical_link($repo, $target, $rel);
      push @blockers, ['conflict_symlink', $rel, readlink($dest)];
    } elsif (-d _) {
      push @blockers, ['conflict_skill_dir', $rel, 'existing skill directory'];
    } elsif (-f _) {
      push @blockers, ['conflict_file', $rel, 'existing file'];
    } else {
      push @blockers, ['conflict_special', $rel, 'special file'];
    }
  }

  print "$_->[0]\0$_->[1]\0$_->[2]\0" for @blockers;
} elsif ($cmd eq 'check-backup-item') {
  my ($repo, $target, $kind, $rel) = @ARGV;
  my $pkg = "$repo/home";
  if ($SHARED_CONTAINERS{$rel} || $SKILL_ANCESTORS{$rel}) { print "disallowed_kind\n"; }
  elsif (defined(find_bad_ancestor($target, $rel)))       { print "bad_ancestor\n"; }
  elsif (!_lstat_ok("$target/$rel"))                      { print "missing\n"; }
  elsif (-l "$target/$rel" && is_stow_canonical_link($repo, $target, $rel)) { print "owned_link\n"; }
  elsif ($kind eq 'conflict_skill_dir') {
    my ($root, $name) = parse_skill_rel($rel);
    my $ok = defined($name) && (-e "$pkg/$rel" || -l "$pkg/$rel") && -d "$target/$rel" && !-l "$target/$rel";
    print($ok ? "ok\n" : "type_changed\n");
  } elsif (-d "$target/$rel" && !-l "$target/$rel") {
    print "real_dir\n";
  } elsif ($kind eq 'conflict_symlink' || $kind eq 'parent_symlink') {
    print(-l "$target/$rel" ? "ok\n" : "type_changed\n");
  } elsif ($kind eq 'conflict_file' || $kind eq 'parent_file') {
    print(-f "$target/$rel" && !-l "$target/$rel" ? "ok\n" : "type_changed\n");
  } else {
    print "disallowed_kind\n";
  }
} elsif ($cmd eq 'prune-stale') {
  my ($repo, $target, $dry_run) = @ARGV;
  my $pkg = "$repo/home";
  my ($configs) = walk_package($pkg);
  my (%seen, %seen_root, @extra_roots, @cands);
  for my $rel (@$configs) {
    next if index($rel, '/') < 0 || index($rel, '.config/') == 0;
    my $r = $rel =~ m{^\.local/share/([^/]+)/}               ? ".local/share/$1"
          : $rel =~ m{^Library/Application Support/([^/]+)/([^/]+)/} ? "Library/Application Support/$1/$2"
          : $rel =~ m{^Library/([^/]+)/}                     ? "Library/$1"
          : (split m{/}, $rel, 2)[0];
    push @extra_roots, $r unless $seen_root{$r}++;
  }
  my $is_stale_link = sub {
    my ($rel, $full) = @_;
    return 0 unless -l $full;
    # Check checkout ownership FIRST so unrelated symlinks (mode-000 targets, ELOOP) are never stat'd.
    my $owned = link_points_to($full, "$pkg/$rel", 1);
    if (!$owned) {
      my ($root, $name) = parse_skill_rel($rel);
      $owned = 1 if defined($root) && $root eq '.claude/skills'
        && link_points_to($full, "$pkg/.agents/skills/$name", 1);
    }
    return 0 unless $owned;
    return _stat_exists($full) ? 0 : 1;
  };
  my $add = sub {
    my ($rel, $full) = @_;
    return if $seen{$rel}++;
    push @cands, $rel if $is_stale_link->($rel, $full);
  };
  for my $root (@SKILL_ROOTS) {
    walk_symlinks($target, $root, undef, $add, 0) if is_real_dir_path($target, $root);
  }
  walk_symlinks($target, '', 1, $add, 1);
  walk_symlinks($target, '.config', undef, $add, 0) if is_real_dir_path($target, '.config');
  walk_symlinks($target, 'Library/Application Support/Code', 1, $add, 1)
    if is_real_dir_path($target, 'Library/Application Support/Code');
  walk_symlinks($target, 'Library/Application Support/Code/User', undef, $add, 1)
    if is_real_dir_path($target, 'Library/Application Support/Code/User');
  if (is_real_dir_path($target, 'Library') && _lstat_ok("$target/Library/Preferences") && -l _) {
    $add->('Library/Preferences', "$target/Library/Preferences");
  }
  walk_symlinks($target, 'Library/Preferences', 2, $add, 0)
    if is_real_dir_path($target, 'Library/Preferences');
  walk_symlinks($target, '.local/share', 1, $add, 0)
    if is_real_dir_path($target, '.local/share');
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
    my $full = "$target/$rel";
    next unless $is_stale_link->($rel, $full);
    if ($dry_run) {
      print "PRUNE: $rel\n";
    } else {
      unlink($full) or die "Failed to remove stale link $full: $!\n";
      print "PRUNED: $rel\n";
    }
  }
} elsif ($cmd eq 'prospective') {
  my ($repo, $target) = @ARGV;
  my $pkg = "$repo/home";
  my ($configs, $skills) = walk_package($pkg);
  for my $rel (@$configs) {
    my $bad = find_bad_ancestor($target, $rel);
    next if defined($bad) && is_owned_folded_ancestor($repo, $target, $bad);
    print "LINK: $rel => $pkg/$rel\n" unless is_stow_canonical_link($repo, $target, $rel);
  }
  for my $rel (@$skills) {
    print "LINK: $rel => $pkg/$rel\n" unless is_stow_canonical_link($repo, $target, $rel);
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

is_backupable_kind() {
  case "$1" in
    conflict_file|conflict_symlink|conflict_skill_dir|parent_file|parent_symlink) return 0 ;;
    *) return 1 ;;
  esac
}

check_backup_root_safe() {
  local root_dir="$TARGET_HOME/.dotfiles-backups"
  if [[ -L "$root_dir" ]]; then
    printf 'Refusing to write backups through symlinked directory: %s\n' "$root_dir" >&2
    return 1
  elif [[ -e "$root_dir" && ! -d "$root_dir" ]]; then
    printf 'Backup root exists and is not a directory: %s\n' "$root_dir" >&2
    return 1
  elif [[ -d "$root_dir" && ( ! -r "$root_dir" || ! -w "$root_dir" || ! -x "$root_dir" ) ]]; then
    printf 'Backup root is not readable and writable: %s\n' "$root_dir" >&2
    return 1
  fi
}

confirm_backup() {
  local reply=""
  [[ -t 0 && -t 1 ]] || return 1
  printf '%s [y/N] ' "$1"
  read -r reply || { printf '\n' >&2; return 1; }
  case "$reply" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

quote_arg() {
  local s="$1" q="'" esc="'\\''"
  printf "'%s'" "${s//$q/$esc}"
}

stow_sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-stow.XXXXXX")"
[[ -n "$stow_sandbox" && -d "$stow_sandbox" ]] || {
  printf 'Failed to create temporary directory.\n' >&2
  exit 1
}
trap 'rm -rf -- "$stow_sandbox"' EXIT

stow_home() {
  # Isolate GNU Stow from ambient ./.stowrc, ~/.stowrc, and ~/.stow-global-ignore so an
  # inherited --adopt option cannot overwrite files in this checkout, and replace Stow's
  # built-in ignore list so only .DS_Store is skipped (matching the preflight inventory).
  mkdir -p "$stow_sandbox/run"
  printf '\\.DS_Store\n' > "$stow_sandbox/run/.stow-global-ignore"
  (
    cd -- "$stow_sandbox/run"
    HOME="$stow_sandbox/run" stow --dir="$DOTFILES_DIR" --target="$TARGET_HOME" \
      '--ignore=(^|/)\.DS_Store$' "$@" home
  )
}

SHARED_REAL_DIRS=(
  ".config"
  ".local"
  ".local/share"
  "Library"
  "Library/Application Support"
  "Library/Application Support/Code"
  ".config/herdr"
  "Library/Application Support/Code/User"
  ".agents/skills"
  ".claude/skills"
)

# 1. Inspect target before running Homebrew, prompts, backups, or Stow.
run_inspect preflight "$DOTFILES_DIR" "$TARGET_HOME" > "$stow_sandbox/preflight"
hard_msgs=()
backup_rels=()
backup_kinds=()
: > "$stow_sandbox/backup-plan"

while IFS= read -r -d '' b_kind && IFS= read -r -d '' b_rel && IFS= read -r -d '' b_detail; do
  if is_backupable_kind "$b_kind"; then
    backup_rels+=("$b_rel")
    backup_kinds+=("$b_kind")
    printf '%s\0%s\0' "$b_kind" "$b_rel" >> "$stow_sandbox/backup-plan"
  else
    hard_msgs+=("$(format_blocker "$b_kind" "$b_rel" "$b_detail")")
  fi
done < "$stow_sandbox/preflight"

if [[ ${#hard_msgs[@]} -gt 0 ]]; then
  for msg in "${hard_msgs[@]}"; do
    printf '%s\n' "$msg" >&2
  done
  printf 'No settings were linked. Blocking directories or shared parent paths above require manual review.\n' >&2
  exit 1
fi

# Verify stale-link scan readability BEFORE prompts, Homebrew, or any backup moves.
run_inspect prune-stale "$DOTFILES_DIR" "$TARGET_HOME" 1 > "$stow_sandbox/pruned"

if [[ ${#backup_rels[@]} -gt 0 ]]; then
  if ((dry_run && backup_conflicts)); then
    check_backup_root_safe || exit 1
    printf 'Would back up %d conflicting path(s) to %s/.dotfiles-backups/install-conflicts-<timestamp>/\n' \
      "${#backup_rels[@]}" "$TARGET_HOME"
    for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
      printf '  WOULD BACK UP: %s (%s)\n' "${backup_rels[$idx]}" "${backup_kinds[$idx]}"
    done
  elif ((backup_conflicts == 0)); then
    printf 'Conflicting paths found in %s:\n' "$TARGET_HOME" >&2
    for ((idx = 0; idx < ${#backup_rels[@]}; idx++)); do
      printf '  %s/%s (%s)\n' "$TARGET_HOME" "${backup_rels[$idx]}" "${backup_kinds[$idx]}" >&2
    done
    if ((dry_run == 0)) && [[ -t 0 && -t 1 ]]; then
      if confirm_backup "Back up these ${#backup_rels[@]} path(s) to $TARGET_HOME/.dotfiles-backups/ and continue?"; then
        backup_conflicts=1
      else
        printf 'Aborted; no settings were changed.\n' >&2
        exit 1
      fi
    else
      rerun_hint="$(quote_arg "$0") --backup-conflicts"
      if ((skip_packages)); then rerun_hint="$rerun_hint --skip-packages"; fi
      printf 'No settings were linked. Move the conflicting paths aside or rerun with: %s\n' "$rerun_hint" >&2
      exit 1
    fi
  fi
  if ((dry_run == 0)); then
    check_backup_root_safe || exit 1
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
    if [[ -x /opt/homebrew/bin/brew ]]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [[ -x /usr/local/bin/brew ]]; then
      eval "$(/usr/local/bin/brew shellenv)"
    fi
  fi

  if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew is not installed. Install it from https://brew.sh, then run this script again." >&2
    exit 1
  fi

  echo "Installing Homebrew packages"
  brew bundle --no-upgrade --file="$DOTFILES_DIR/Brewfile" || bundle_failed=1
fi

# 3. Verify GNU Stow before moving any backups or creating directories.
if ! command -v stow >/dev/null 2>&1; then
  if ((dry_run && skip_packages == 0)); then
    echo "GNU Stow is not installed yet (would be installed by Homebrew); showing prospective links"
    if [[ -s "$stow_sandbox/pruned" ]]; then
      cat "$stow_sandbox/pruned"
    fi
    run_inspect prospective "$DOTFILES_DIR" "$TARGET_HOME"
    echo "Dry run complete (no files changed)"
    exit 0
  elif ((skip_packages)); then
    echo "GNU Stow is not installed. Install stow or rerun without --skip-packages." >&2
    exit 1
  else
    echo "Stow did not install, so no settings were changed. Fix the errors above, then run this script again." >&2
    exit 1
  fi
fi

# 4. Dry-run preview without creating directories or modifying files.
if ((dry_run)); then
  if [[ -s "$stow_sandbox/pruned" ]]; then
    cat "$stow_sandbox/pruned"
  fi
  missing_shared_dir=0
  for shared_dir in "${SHARED_REAL_DIRS[@]}"; do
    if [[ -d "$DOTFILES_DIR/home/$shared_dir" && ! -d "$TARGET_HOME/$shared_dir" ]]; then
      missing_shared_dir=1
      break
    fi
  done
  if [[ ${#backup_rels[@]} -gt 0 || -s "$stow_sandbox/pruned" ]] || ((missing_shared_dir)); then
    run_inspect prospective "$DOTFILES_DIR" "$TARGET_HOME"
  else
    stow_home --no --verbose
  fi
  echo "Dry run complete (no files changed)"
  exit 0
fi

# 5. Back up authorized conflicting files, foreign symlinks, and real skill directories.
backup_dir=""
moved=0
if [[ ${#backup_rels[@]} -gt 0 ]]; then
  check_backup_root_safe || exit 1
  mkdir -p "$TARGET_HOME/.dotfiles-backups" || exit 1
  backup_dir="$(mktemp -d "$TARGET_HOME/.dotfiles-backups/install-conflicts-$(date +%Y%m%d-%H%M%S).XXXXXX" && printf x)" || exit 1
  backup_dir="${backup_dir%$'\nx'}"
  if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    printf 'Failed to create backup directory in %s\n' "$TARGET_HOME" >&2
    exit 1
  fi
  chmod 700 "$backup_dir" || { rmdir -- "$backup_dir" 2>/dev/null || true; exit 1; }
  printf 'Backing up %d conflicting path(s) to %s\n' "${#backup_rels[@]}" "$backup_dir"

  while IFS= read -r -d '' kind && IFS= read -r -d '' rel; do
    status_item="$(run_inspect check-backup-item "$DOTFILES_DIR" "$TARGET_HOME" "$kind" "$rel")" || exit 1
    case "$status_item" in
      missing) continue ;;
      ok) ;;
      *)
        printf 'Backup aborted for %s (%s; %d completed backup(s) remain in %s)\n' \
          "$rel" "$status_item" "$moved" "$backup_dir" >&2
        exit 1
        ;;
    esac
    dst="$backup_dir/$rel"
    if [[ -e "$dst" || -L "$dst" ]]; then
      printf 'Backup aborted: backup destination already exists: %s (%d completed backup(s) remain in %s)\n' \
        "$dst" "$moved" "$backup_dir" >&2
      exit 1
    fi
    if ! mkdir -p -- "${dst%/*}" || ! mv -- "$TARGET_HOME/$rel" "$dst"; then
      printf 'Backup failed while moving %s (%d completed backup(s) remain in %s)\n' \
        "$rel" "$moved" "$backup_dir" >&2
      exit 1
    fi
    moved=$((moved + 1))
    printf '  BACKED UP: %s -> %s\n' "$rel" "$dst"
  done < "$stow_sandbox/backup-plan"
fi

# 6. Prune exact dangling links owned by this checkout before relinking.
run_inspect prune-stale "$DOTFILES_DIR" "$TARGET_HOME" 0

# 7. Keep shared containers and app/skill directories as real folders before Stow's dry run
#    so Stow never folds shared containers (.config, .local, Library) and simulation matches linking.
for shared_dir in "${SHARED_REAL_DIRS[@]}"; do
  if [[ -d "$DOTFILES_DIR/home/$shared_dir" ]]; then
    mkdir -p "$TARGET_HOME/$shared_dir"
  fi
done

if ! conflicts="$(stow_home --no 2>&1)"; then
  echo "$conflicts" >&2
  if [[ -n "$backup_dir" ]]; then
    printf 'Linking failed after dry run; backed-up paths remain preserved in %s\n' "$backup_dir" >&2
  else
    echo "No settings were linked because of the conflicts above." >&2
  fi
  exit 1
fi

echo "Linking config files"
if ! stow_home; then
  if [[ -n "$backup_dir" ]]; then
    printf 'Linking failed; backed-up paths remain preserved in %s\n' "$backup_dir" >&2
  fi
  exit 1
fi

if ((bundle_failed)); then
  echo "Some Homebrew packages did not install. The settings are linked. Fix the errors above, then run this script again." >&2
  exit 1
fi

echo "Completed"
