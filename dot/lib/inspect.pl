#!/usr/bin/env perl
# Single-process filesystem, ownership, legacy, and preflight inspector for `dot`.
# Emits NUL-delimited records so paths with spaces, quotes, or newlines are safe.
use strict;
use warnings;
use Cwd qw(abs_path);
use Errno qw(ENOENT ENOTDIR);
use File::Basename qw(basename dirname);
use File::Spec;

my @ALL_PKGS = qw(common full client omarchy);
my %PROFILE_PKGS = (
  personal => [qw(common full)],
  omarchy  => [qw(common full omarchy)],
  client   => [qw(common client)],
);
my @SKILL_ROOTS = qw(.agents/skills .claude/skills .gemini/config/skills .pi/agent/skills);
my @CLIENT_SKILLS = qw(handoffs incremental-commits simplification);
my %SHARED_CONTAINERS = map { $_ => 1 } (
  '.config', '.local', '.local/share',
  'Library', 'Library/Application Support', 'Library/Application Support/Code',
);
my %SKILL_ANCESTORS = map { $_ => 1 } (
  '.agents', '.agents/skills',
  '.claude', '.claude/skills',
  '.gemini', '.gemini/config', '.gemini/config/skills',
  '.pi', '.pi/agent', '.pi/agent/skills',
);

# Target => old-repo-relative pairs created by main's legacy install.sh.
my @LEGACY_PAIRS = (
  ['.ideavimrc', '.ideavimrc'], ['.gitconfig', '.gitconfig'],
  ['.zshrc', '.zshrc'], ['.wezterm.lua', '.wezterm.lua'],
  ['.config/ghostty/config', 'ghostty/config'],
  ['.config/ghostty/config.linux', 'ghostty/config.linux'],
  ['.config/herdr/config.toml', 'herdr/config.toml'],
  ['.config/hypr/bindings.lua', 'hypr/bindings.lua'],
  ['.config/hypr/input.lua', 'hypr/input.lua'],
  ['.config/nvim', 'nvim-lazy'],
  ['.config/omarchy/shell.json', 'omarchy/shell.json'],
  ['.config/zsh/config.linux', 'zsh/config.linux'],
  ['.local/share/fonts/dotfiles-meslo.ttf', 'assets/mesloNerdFont.ttf'],
);
my %LEGACY_MAP = map { $_->[0] => $_->[1] } @LEGACY_PAIRS;
my @CLIENT_LEGACY_DIRS = (
  '.config/ghostty', '.config/herdr', '.config/nvim', '.config/zsh',
  '.agents/skills', '.claude/skills', 'Library/Application Support/Code/User',
);

# --- Path and symlink ownership helpers ---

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

sub normalize_abs_path { '/' . join('/', @{ _lexical_parts($_[0], 0) }) }

# Exact lexical ownership check: never collapses '..' across a symlink component.
sub link_points_to {
  my ($link, $expected, $require_rel) = @_;
  my $dest = readlink($link);
  return 0 unless defined $dest;
  return 0 if $require_rel && $dest =~ m{^/};
  my $parts = _lexical_parts(($dest =~ m{^/}) ? $dest : dirname($link) . "/$dest", 1);
  return (defined $parts && ('/' . join('/', @$parts)) eq $expected) ? 1 : 0;
}

# Exact relative link string GNU Stow creates from $target/$rel to $stow_dir/$pkg_rel.
sub stow_expected_rel {
  my ($stow_dir, $target, $rel, $pkg_rel) = @_;
  my $rel_stow = File::Spec->abs2rel($stow_dir, $target);
  my $depth = ($rel =~ tr{/}{/});
  my $prefix = ('../' x $depth);
  return ($rel_stow eq '.') ? "$prefix$pkg_rel" : "$prefix$rel_stow/$pkg_rel";
}

sub is_stow_canonical_link {
  my ($repo, $target, $pkg, $rel) = @_;
  my $link = "$target/$rel";
  my $dest = readlink($link);
  return 0 unless defined $dest;
  return 0 unless $dest eq stow_expected_rel("$repo/home", $target, $rel, "$pkg/$rel");
  return link_points_to($link, "$repo/home/$pkg/$rel", 1);
}

sub _lstat_ok {
  return 1 if lstat($_[0]);
  return 0 if $!{ENOENT} || $!{ENOTDIR};
  die "Cannot inspect $_[0]: $!\n";
}

sub _stat_info {
  return (1, (-f _ ? 1 : 0), (-d _ ? 1 : 0)) if stat($_[0]);
  return (0, 0, 0) if $!{ENOENT} || $!{ENOTDIR};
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

# Doctor repo-containment check: resolves directory aliases via abs_path and
# falls back to the longest existing ancestor for dangling links.
sub symlink_points_into_repo {
  my ($link, $repo) = @_;
  my $repo_abs = abs_path($repo) // $repo;
  $repo_abs =~ s{/*$}{};
  my $in_repo = sub { $_[0] eq $repo_abs || index($_[0], "$repo_abs/") == 0 };

  my $real = abs_path($link);
  return $in_repo->($real) ? 1 : 0 if defined $real;
  my $dest = readlink($link);
  return 0 unless defined $dest;
  my @out = @{ _lexical_parts(($dest =~ m{^/} ? $dest : dirname($link) . "/$dest"), 0) };
  my @tail;
  while (@out) {
    if (defined(my $p = abs_path('/' . join('/', @out)))) {
      return $in_repo->(@tail ? "$p/" . join('/', @tail) : $p) ? 1 : 0;
    }
    unshift @tail, pop @out;
  }
  return $in_repo->('/' . join('/', @tail)) ? 1 : 0;
}

sub walk_symlinks {
  my ($base, $rel_dir, $max_depth, $cb, $strict, $incomplete_ref) = @_;
  my @stack = ([$rel_dir, 0]);
  while (@stack) {
    my ($cur, $depth) = @{ pop @stack };
    my $abs = $cur eq '' ? $base : "$base/$cur";
    my $dh;
    if (!opendir($dh, $abs)) {
      die "Cannot read directory $abs: $!\n" if $strict || $depth == 0;
      $$incomplete_ref = 1 if defined $incomplete_ref;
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
        $$incomplete_ref = 1 if defined $incomplete_ref;
        next;
      }
      if (-l _) { $cb->($rel, $full); }
      elsif (-d _ && (!defined($max_depth) || $depth + 1 < $max_depth)) {
        push @stack, [$rel, $depth + 1];
      }
    }
  }
}

# --- Legacy pre-Stow and migration scanners ---

sub is_legacy_config_link {
  my ($target, $rel, $from) = @_;
  my $full = "$target/$rel";
  return 0 unless -l $full;
  return 1 if link_points_to($full, "$from/work-env/home/$rel", 0);
  return exists($LEGACY_MAP{$rel}) && link_points_to($full, "$from/$LEGACY_MAP{$rel}", 0) ? 1 : 0;
}

sub scan_work_env {
  my ($target, $from, $emit) = @_;
  my $chk = sub { $emit->($_[0]) if link_points_to($_[1], "$from/work-env/home/$_[0]", 0) };
  walk_symlinks($target, '', 1, $chk, 1);
  walk_symlinks($target, '.config', 1, $chk, 1) if is_real_dir_path($target, '.config');
  for my $dir (@CLIENT_LEGACY_DIRS) {
    walk_symlinks($target, $dir, undef, $chk, 1) if is_real_dir_path($target, $dir);
  }
}

sub list_legacy_config_links {
  my ($target, $from) = @_;
  my (%seen, @out);
  my $emit = sub { push @out, $_[0] unless $seen{$_[0]}++ };
  for my $pair (@LEGACY_PAIRS) {
    my ($rel) = @$pair;
    if (defined(my $bad = find_bad_ancestor($target, $rel))) {
      $emit->($bad) if -l "$target/$bad" && is_legacy_config_link($target, $bad, $from);
    } elsif (_lstat_ok("$target/$rel") && -l _ && is_legacy_config_link($target, $rel, $from)) {
      $emit->($rel);
    }
  }
  scan_work_env($target, $from, $emit);
  return @out;
}

sub scan_migrate {
  my ($target, $from) = @_;
  my (%seen, @matches, @conflicts);
  my $emit = sub { push @matches, $_[0] unless $seen{$_[0]}++ };
  for my $pair (@LEGACY_PAIRS) {
    my ($rel, $old) = @$pair;
    my $full = "$target/$rel";
    if (defined(my $bad = find_bad_ancestor($target, $rel))) {
      if (-l "$target/$bad" && link_points_to("$target/$bad", "$from/work-env/home/$bad", 0)) {
        $emit->($bad);
      } else {
        push @conflicts, "parent symlink or non-directory: $bad (blocks $rel)";
      }
    } elsif (!_lstat_ok($full)) {
      next;
    } elsif (-l _) {
      if (link_points_to($full, "$from/$old", 0) || link_points_to($full, "$from/work-env/home/$rel", 0)) {
        $emit->($rel);
      } else {
        push @conflicts, "foreign symlink: $rel -> " . readlink($full);
      }
    } else {
      next if ($rel eq '.config/nvim' && -d _) || $rel eq '.gitconfig';
      push @conflicts, "regular file: $rel";
    }
  }
  for my $root (@SKILL_ROOTS) {
    next unless is_real_dir_path($target, $root);
    walk_symlinks($target, $root, 1, sub {
      $emit->($_[0]) if link_points_to($_[1], "$from/skills/" . basename($_[0]), 0);
    }, 1);
  }
  scan_work_env($target, $from, $emit);
  return (\@matches, \@conflicts);
}

# --- Batched package, skill, and preflight inventory ---

sub walk_files {
  my ($root) = @_;
  return () unless -d $root;
  my @files;
  my @stack = ('');
  while (@stack) {
    my $dir = pop @stack;
    my $abs = $dir eq '' ? $root : "$root/$dir";
    opendir(my $dh, $abs) or die "Cannot read $abs: $!\n";
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir($dh);
    for my $name (@entries) {
      my $rel = $dir eq '' ? $name : "$dir/$name";
      my $full = "$root/$rel";
      if (-l $full || -f $full) { push @files, $rel unless $name eq '.DS_Store'; }
      elsif (-d $full)          { push @stack, $rel; }
    }
  }
  return @files;
}

sub managed_symlinks {
  my ($repo, $target, $incomplete_ref) = @_;
  my (%seen_root, %seen_link, @roots, @links);
  if (-d "$repo/home") {
    opendir(my $dh, "$repo/home") or die "Cannot read $repo/home: $!\n";
    for my $pkg (sort grep { $_ ne '.' && $_ ne '..' && -d "$repo/home/$_" } readdir($dh)) {
      for my $rel (walk_files("$repo/home/$pkg")) {
        next if index($rel, '/') < 0 || index($rel, '.config/') == 0;
        my $r = $rel =~ m{^\.local/share/([^/]+)/}               ? ".local/share/$1"
              : $rel =~ m{^Library/Application Support/([^/]+)/([^/]+)/} ? "Library/Application Support/$1/$2"
              : (split m{/}, $rel, 2)[0];
        push @roots, $r unless $seen_root{$r}++;
      }
    }
    closedir($dh);
  }
  my $add = sub { push @links, $_[0] unless $seen_link{$_[0]}++ };
  walk_symlinks($target, '', 1, $add, 1, $incomplete_ref);
  walk_symlinks($target, '.config', undef, $add, 0, $incomplete_ref) if is_real_dir_path($target, '.config');
  for my $root (@roots) {
    my $parent = dirname($root);
    if (($parent eq '.' || is_real_dir_path($target, $parent)) && _lstat_ok("$target/$root") && -l _) { $add->($root); }
    elsif (is_real_dir_path($target, $root)) { walk_symlinks($target, $root, undef, $add, 1, $incomplete_ref); }
  }
  return @links;
}

sub owner_pkg {
  my ($repo, $target, $rel) = @_;
  return undef unless -l "$target/$rel";
  for my $pkg (@ALL_PKGS) { return $pkg if link_points_to("$target/$rel", "$repo/home/$pkg/$rel", 1); }
  return undef;
}

sub selected_skills {
  my ($repo, $profile) = @_;
  return @CLIENT_SKILLS if $profile eq 'client';
  return () unless -d "$repo/skills";
  opendir(my $dh, "$repo/skills") or die "Cannot read $repo/skills: $!\n";
  my @sk;
  for my $name (sort readdir($dh)) {
    next if $name =~ /^\./;
    my ($exists, $is_file) = _stat_info("$repo/skills/$name/SKILL.md");
    push @sk, $name if $exists && $is_file;
  }
  closedir($dh);
  return @sk;
}

sub detect_profile_detail {
  my ($repo, $target) = @_;
  my (%has, $incomplete);
  $incomplete = 0;
  for my $rel (managed_symlinks($repo, $target, \$incomplete)) {
    my $p = owner_pkg($repo, $target, $rel);
    $has{$p} = 1 if defined $p;
  }
  my $prof = $has{client} && ($has{full} || $has{omarchy}) ? 'mixed'
           : $has{omarchy} ? 'omarchy'
           : $has{client}  ? 'client'
           : $has{full}    ? 'full' : 'none';
  return ($prof, $incomplete);
}

sub detect_profile {
  my ($prof) = detect_profile_detail(@_);
  return $prof;
}

sub is_verified_client_home {
  my ($repo, $target) = @_;
  my ($prof, $incomplete) = detect_profile_detail($repo, $target);
  return ($prof eq 'client' && !$incomplete) ? 1 : 0;
}

sub parse_skill_rel {
  my ($rel) = @_;
  for my $root (@SKILL_ROOTS) {
    next unless index($rel, "$root/") == 0;
    my $name = substr($rel, length($root) + 1);
    return ($root, $name) if length($name) && index($name, '/') < 0;
  }
  return ();
}

sub is_owned_skill_link {
  my ($repo, $target, $rel) = @_;
  my ($root, $name) = parse_skill_rel($rel);
  return 0 unless defined $name;
  return link_points_to("$target/$rel", "$repo/skills/$name", 0) ? 1 : 0;
}

sub is_selected_skill_path {
  my ($repo, $profile, $rel) = @_;
  my ($root, $name) = parse_skill_rel($rel);
  return 0 unless defined $name;
  my %sel = map { $_ => 1 } selected_skills($repo, $profile);
  return $sel{$name} ? 1 : 0;
}

sub is_stale {
  my ($repo, $target, $rel, $pkg_set) = @_;
  my $pkg = owner_pkg($repo, $target, $rel);
  return 0 unless defined $pkg && $pkg_set->{$pkg};
  my ($exists, undef, $is_dir) = _stat_info("$target/$rel");
  return (!$exists || $is_dir) ? 1 : 0;
}

sub classify_link {
  my ($repo, $target, $rel, $kind, $check_other, $pkg_set) = @_;
  return ['legacy', $rel, readlink("$target/$rel")] if is_legacy_config_link($target, $rel, $repo);
  if ($check_other && defined(my $op = owner_pkg($repo, $target, $rel))) {
    return ['other_profile', $rel, $op] unless defined($pkg_set) && $pkg_set->{$op};
  }
  return [$kind, $rel, readlink("$target/$rel")];
}

sub collect_inventory {
  my ($repo, $target, $profile, $allow_dangling) = @_;
  my $pkgs = $PROFILE_PKGS{$profile} or die "Unknown profile: $profile\n";
  my %pkg_set = map { $_ => 1 } @$pkgs;
  my @skills = selected_skills($repo, $profile);
  my (%seen, %anc_seen, @blockers, @miss_cfg, @miss_sk);
  my ($tot_cfg, $lnk_cfg, $tot_sk, $lnk_sk) = (0, 0, 0, 0);

  for my $pkg (@$pkgs) {
    my $root = "$repo/home/$pkg";
    if (!-d $root) { push @blockers, ['fatal_missing_pkg', $pkg, $root]; next; }
    for my $rel (walk_files($root)) {
      $tot_cfg++;
      if ($seen{$rel}++) { push @blockers, ['fatal_duplicate', $rel, $pkg]; next; }
      if (defined(my $bad = find_bad_ancestor($target, $rel))) {
        next if ($allow_dangling && is_stale($repo, $target, $bad, \%pkg_set)) || $anc_seen{$bad}++;
        my $sym_kind  = $SHARED_CONTAINERS{$bad} ? 'shared_parent_symlink' : 'parent_symlink';
        my $file_kind = $SHARED_CONTAINERS{$bad} ? 'shared_parent_file'    : 'parent_file';
        if (-l "$target/$bad") {
          push @blockers, classify_link($repo, $target, $bad, $sym_kind, 1, \%pkg_set);
        } elsif (-f "$target/$bad") {
          push @blockers, [$file_kind, $bad, 'not a directory'];
        } else {
          push @blockers, ['parent_special', $bad, 'special file'];
        }
        next;
      }
      my ($dest, $exp) = ("$target/$rel", "$repo/home/$pkg/$rel");
      if (!_lstat_ok($dest)) { push @miss_cfg, $rel; }
      elsif (-l _) {
        if (is_stow_canonical_link($repo, $target, $pkg, $rel)) { $lnk_cfg++; }
        elsif (!($allow_dangling && is_stale($repo, $target, $rel, \%pkg_set))) {
          push @blockers, classify_link($repo, $target, $rel, 'conflict_symlink', 1, \%pkg_set);
        }
      } elsif (-d _) { push @blockers, ['conflict_dir',     $rel, 'existing directory']; }
      elsif (-f _)   { push @blockers, ['conflict_file',    $rel, 'existing file']; }
      else           { push @blockers, ['conflict_special', $rel, 'special file']; }
    }
  }

  for my $root (@SKILL_ROOTS) {
    my $bad = find_bad_ancestor($target, "$root/placeholder");
    if (defined $bad && !$anc_seen{$bad}++) {
      push @blockers, -l "$target/$bad"
        ? classify_link($repo, $target, $bad, 'skill_parent_symlink', 0)
        : ['skill_parent_file', $bad, 'not a directory'];
    }
    for my $name (@skills) {
      $tot_sk++;
      next if defined $bad;
      my ($exp, $dest) = ("$repo/skills/$name", "$target/$root/$name");
      if (!-f "$exp/SKILL.md") { push @blockers, ['fatal_missing_skill', "$root/$name", "$exp/SKILL.md"]; next; }
      if (!_lstat_ok($dest)) { push @miss_sk, "$root/$name"; }
      elsif (-l _) {
        if (link_points_to($dest, $exp, 0)) { $lnk_sk++ if -e $dest; }
        else { push @blockers, classify_link($repo, $target, "$root/$name", 'conflict_symlink', 0); }
      } elsif (-d _) { push @blockers, ['conflict_skill_dir', "$root/$name", 'existing skill directory']; }
      elsif (-f _)   { push @blockers, ['conflict_file',      "$root/$name", 'existing file']; }
      else           { push @blockers, ['conflict_special',   "$root/$name", 'special file']; }
    }
  }
  return (\@blockers, $lnk_cfg, $tot_cfg, \@miss_cfg, $lnk_sk, $tot_sk, \@miss_sk, \@skills);
}

sub _skill_link_is_stale {
  my ($repo, $full, $name, $sel_ref, $is_client_home) = @_;
  my ($target_exists) = _stat_info($full);
  return 1 if !$target_exists;
  my ($md_exists, $md_is_file) = _stat_info("$repo/skills/$name/SKILL.md");
  return 1 if !$md_exists || !$md_is_file;
  return ($is_client_home && !$sel_ref->{$name}) ? 1 : 0;
}

sub owned_skills {
  my ($repo, $target, $profile, $only_stale, $verified_client) = @_;
  my %sel = map { $_ => 1 } selected_skills($repo, $profile);
  my $is_client_home = $profile eq 'client'
    ? (defined($verified_client) ? ($verified_client ? 1 : 0) : is_verified_client_home($repo, $target))
    : 0;
  my @out;
  for my $root (@SKILL_ROOTS) {
    next unless is_real_dir_path($target, $root);
    walk_symlinks($target, $root, 1, sub {
      my ($rel, $full) = @_;
      my $name = basename($rel);
      return unless link_points_to($full, "$repo/skills/$name", 0);
      my $stale = _skill_link_is_stale($repo, $full, $name, \%sel, $is_client_home);
      push @out, $rel if ($only_stale ? $stale : ($sel{$name} || $stale));
    }, 1);
  }
  return @out;
}

# --- CLI dispatch ---

my $cmd = shift @ARGV // die "Missing inspect command\n";

if ($cmd eq 'normalize')           { print normalize_abs_path($ARGV[0]); }
elsif ($cmd eq 'repo-link')        { print(symlink_points_into_repo($ARGV[0], $ARGV[1]) ? "1\n" : "0\n"); }
elsif ($cmd eq 'same-path')        { my ($a, $b) = (abs_path($ARGV[0]), abs_path($ARGV[1])); print(defined($a) && defined($b) && $a eq $b ? "1\n" : "0\n"); }
elsif ($cmd eq 'is-legacy-config') { print(is_legacy_config_link($ARGV[1], $ARGV[2], $ARGV[0]) ? "1\n" : "0\n"); }
elsif ($cmd eq 'profile') {
  print detect_profile($ARGV[0], $ARGV[1]), "\n";
} elsif ($cmd eq 'verified-client') {
  print(is_verified_client_home($ARGV[0], $ARGV[1]) ? "1\n" : "0\n");
} elsif ($cmd eq 'legacy-config') {
  print "$_\0" for list_legacy_config_links($ARGV[1], ($ARGV[2] // '') ne '' ? $ARGV[2] : $ARGV[0]);
} elsif ($cmd eq 'remove-owned') {
  my ($repo, $target, $profile, $kind, $only_stale, $dry_run, $verified_client) = @ARGV;
  my %pkg_set = map { $_ => 1 } @{ $PROFILE_PKGS{$profile} or die "Unknown profile: $profile\n" };
  my $verb = $only_stale ? 'PRUNE' : 'UNLINK';
  if ($kind eq 'cfg') {
    my @cands = managed_symlinks($repo, $target);
    for my $rel (@cands) {
      my $ok = $only_stale ? is_stale($repo, $target, $rel, \%pkg_set)
             : do { my $p = owner_pkg($repo, $target, $rel); defined $p && $pkg_set{$p} };
      next unless $ok;
      if ($dry_run) { print "$verb: $rel\n"; }
      else { unlink("$target/$rel") or die "Failed to remove $target/$rel: $!\n"; }
    }
  } elsif ($kind eq 'skills') {
    my %sel = map { $_ => 1 } selected_skills($repo, $profile);
    my $is_client_home = $profile eq 'client'
      ? (defined($verified_client) ? ($verified_client ? 1 : 0) : is_verified_client_home($repo, $target))
      : 0;
    my @cands = owned_skills($repo, $target, $profile, $only_stale, $is_client_home);
    for my $rel (@cands) {
      my ($full, $name) = ("$target/$rel", basename($rel));
      my $stale = _skill_link_is_stale($repo, $full, $name, \%sel, $is_client_home);
      next unless link_points_to($full, "$repo/skills/$name", 0) && ($only_stale ? $stale : ($sel{$name} || $stale));
      if ($dry_run) { print "$verb: $rel\n"; }
      else { unlink($full) or die "Failed to remove $full: $!\n"; }
    }
  } else {
    die "Unknown remove-owned kind: $kind\n";
  }
} elsif ($cmd eq 'missing-skills') {
  my ($repo, $target, $profile) = @ARGV;
  for my $root (@SKILL_ROOTS) {
    for my $name (selected_skills($repo, $profile)) {
      my $exp = "$repo/skills/$name";
      print "$root\0$name\0$exp\0" unless link_points_to("$target/$root/$name", $exp, 0);
    }
  }
} elsif ($cmd eq 'preflight') {
  my ($blockers) = collect_inventory(@ARGV);
  print "$_->[0]\0$_->[1]\0$_->[2]\0" for @$blockers;
} elsif ($cmd eq 'prospective') {
  my ($repo, $target, $profile) = @ARGV;
  for my $pkg (@{ $PROFILE_PKGS{$profile} or die "Unknown profile: $profile\n" }) {
    for my $rel (walk_files("$repo/home/$pkg")) {
      my $exp = "$repo/home/$pkg/$rel";
      print "LINK: $rel => $exp\n" unless is_stow_canonical_link($repo, $target, $pkg, $rel);
    }
  }
  for my $root (@SKILL_ROOTS) {
    for my $name (selected_skills($repo, $profile)) {
      my $exp = "$repo/skills/$name";
      print "LINK: $root/$name => $exp\n" unless link_points_to("$target/$root/$name", $exp, 0);
    }
  }
} elsif ($cmd eq 'doctor') {
  my ($repo, $target, $profile) = @ARGV;
  my %pkg_set = map { $_ => 1 } @{ $PROFILE_PKGS{$profile} or die "Unknown profile: $profile\n" };
  my ($blockers, $lc, $tc, $mc, $ls, $ts, $ms, $skills) = collect_inventory($repo, $target, $profile, 1);
  my $sc = grep { is_stale($repo, $target, $_, \%pkg_set) } managed_symlinks($repo, $target);
  my $ss = scalar owned_skills($repo, $target, $profile, 1);
  my %brels = map { $_->[1] => 1 } @$blockers;
  my @leg = grep { $_ ne '.gitconfig' && !$brels{$_} } list_legacy_config_links($target, $repo);
  my $gi = "$target/.config/dotfiles/git.inc";
  my $gi_ok = (-l $gi && link_points_to($gi, "$repo/home/common/.config/dotfiles/git.inc", 1) && -r $gi) ? 1 : 0;

  print "B\0$_->[0]\0$_->[1]\0$_->[2]\0" for @$blockers;
  print "C\0$lc\0$tc\0" . scalar(@$mc) . "\0" . ($mc->[0] // '') . "\0";
  print "SC\0$sc\0";
  print "S\0$ls\0$ts\0" . scalar(@$ms) . "\0" . ($ms->[0] // '') . "\0" . scalar(@SKILL_ROOTS) . "\0" . scalar(@$skills) . "\0";
  print "SS\0$ss\0";
  print "L\0" . scalar(@leg) . "\0" . ($leg[0] // '') . "\0";
  print "GI\0$gi_ok\0";
} elsif ($cmd eq 'migrate-scan') {
  my ($matches, $conflicts) = scan_migrate($ARGV[1], $ARGV[2]);
  print "M\0$_\0" for @$matches;
  print "C\0$_\0" for @$conflicts;
} elsif ($cmd eq 'check-backup-item') {
  my ($repo, $target, $profile, $kind, $rel) = @ARGV;
  die "Usage: check-backup-item REPO TARGET PROFILE KIND REL\n" unless defined $rel;
  my %pkg_set = map { $_ => 1 } @{ $PROFILE_PKGS{$profile} or die "Unknown profile: $profile\n" };
  my $op = owner_pkg($repo, $target, $rel);
  my $is_owned_cfg = defined($op) && (!$pkg_set{$op} || is_stow_canonical_link($repo, $target, $op, $rel));
  if ($SHARED_CONTAINERS{$rel} || $SKILL_ANCESTORS{$rel}) { print "disallowed_kind\n"; }
  elsif (defined(find_bad_ancestor($target, $rel)))       { print "bad_ancestor\n"; }
  elsif (!_lstat_ok("$target/$rel"))                      { print "missing\n"; }
  elsif ($is_owned_cfg)                                   { print "owned_link\n"; }
  elsif (is_legacy_config_link($target, $rel, $repo))     { print "legacy_link\n"; }
  elsif (is_owned_skill_link($repo, $target, $rel))       { print "owned_link\n"; }
  elsif ($kind eq 'conflict_skill_dir') {
    print(is_selected_skill_path($repo, $profile, $rel) && -d "$target/$rel" && !-l "$target/$rel"
      ? "ok\n" : "type_changed\n");
  } elsif (-d "$target/$rel" && !-l "$target/$rel") {
    print "real_dir\n";
  } elsif ($kind eq 'conflict_symlink' || $kind eq 'parent_symlink') {
    print(-l "$target/$rel" ? "ok\n" : "type_changed\n");
  } elsif ($kind eq 'conflict_file' || $kind eq 'parent_file') {
    print(-f "$target/$rel" && !-l "$target/$rel" ? "ok\n" : "type_changed\n");
  } else {
    print "disallowed_kind\n";
  }
} else {
  die "Unknown inspect command: $cmd\n";
}
