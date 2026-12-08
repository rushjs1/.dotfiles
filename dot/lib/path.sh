#!/usr/bin/env bash
# Shared path and symlink ownership helpers for dot and dot-migrate.
# Uses Perl (already required by GNU Stow) so paths with spaces, newlines, or
# '..' segments traversing symlinks are handled safely on macOS and Linux.

# Normalize an absolute path lexically without requiring it to exist.
normalize_abs_path() {
  perl -e '
    use strict;
    use warnings;
    my ($raw) = @ARGV;
    my @out;
    for my $seg (split m{/}, $raw, -1) {
      next if $seg eq "" || $seg eq ".";
      if ($seg eq "..") {
        pop @out if @out;
      } else {
        push @out, $seg;
      }
    }
    print "/", join("/", @out);
  ' -- "$1"
}

# Return 0 if $1 is a symlink whose destination resolves to $2 without
# collapsing '..' across any symlink component.
# If $3 is 1, require a relative symlink (matching GNU Stow ownership).
link_points_to() {
  perl -e '
    use strict;
    use warnings;
    use File::Basename qw(dirname);

    my ($link, $expected, $require_rel) = @ARGV;
    my $dest = readlink($link);
    exit 1 unless defined $dest;
    exit 1 if $require_rel && $dest =~ m{^/};

    my $raw = ($dest =~ m{^/}) ? $dest : dirname($link) . "/" . $dest;
    my @out;
    for my $seg (split m{/}, $raw, -1) {
      next if $seg eq "" || $seg eq ".";
      if ($seg eq "..") {
        my $cur = "/" . join("/", @out);
        exit 1 if @out && -l $cur;
        pop @out if @out;
      } else {
        push @out, $seg;
      }
    }
    my $resolved = "/" . join("/", @out);
    exit($resolved eq $expected ? 0 : 1);
  ' -- "$1" "$2" "${3:-0}"
}

# Return 0 if $1/$2 and every intermediate component under $1 are real directories.
is_real_dir_path() {
  perl -e '
    use strict;
    use warnings;
    my ($base, $rel) = @ARGV;
    my $cur = $base;
    for my $seg (split m{/}, $rel, -1) {
      next if $seg eq "" || $seg eq ".";
      $cur .= "/" . $seg;
      exit 1 unless -d $cur && !-l $cur;
    }
    exit 0;
  ' -- "$1" "$2"
}

# Print the first parent of $2 under $1 that is a symlink or non-directory file
# (and return 0), or return 1 if every parent is absent or a real directory.
find_bad_ancestor() {
  perl -e '
    use strict;
    use warnings;
    my ($base, $rel) = @ARGV;
    my @segs = grep { $_ ne "" && $_ ne "." } split m{/}, $rel, -1;
    pop @segs; # ignore leaf itself
    my $cur = $base;
    my @prefix;
    for my $seg (@segs) {
      push @prefix, $seg;
      $cur .= "/" . $seg;
      if (-l $cur || (-e $cur && !-d $cur)) {
        print join("/", @prefix);
        exit 0;
      }
    }
    exit 1;
  ' -- "$1" "$2"
}
