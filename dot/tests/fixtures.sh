#!/usr/bin/env bash
# Shared test fixture helpers for dot/tests/stow.

# Print a printf-style message to stderr and fail the test run.
fail() { printf "$@" >&2; exit 1; }

# Copy the full dot runtime (bin/, lib/, commands/) into a scratch repo checkout.
copy_dot_runtime() {
  local src_repo="$1" dest_repo="$2"
  mkdir -p "$dest_repo/dot"
  cp -RP "$src_repo/dot/bin" "$src_repo/dot/lib" "$src_repo/dot/commands" "$dest_repo/dot/"
  chmod +x "$dest_repo/dot/bin/dot" "$dest_repo/dot/lib/inspect.pl"
}

# Write an executable bash script to PATH, reading the body (no shebang) from stdin.
write_stub() { { printf '#!/usr/bin/env bash\n'; cat; } > "$1" && chmod +x "$1"; }

# Write one stub per TOOL into DIR; each appends "TOOL <args>" to LOG.
logging_stubs() {
  local dir="$1" log="$2" tool; shift 2
  for tool in "$@"; do write_stub "$dir/$tool" <<<"printf '$tool %s\\n' \"\$*\" >> \"$log\""; done
}

# Build a restricted PATH directory containing symlinks to only the listed tools.
# Always keep the caller's exact tool list visible at the call site.
# With --stub-missing, a tool absent from PATH becomes an exit-0 stub instead.
make_tool_bin() {
  local stub_missing=0 dest tool real_tool
  if [[ "$1" == --stub-missing ]]; then stub_missing=1; shift; fi
  dest="$1"; shift
  mkdir -p "$dest"
  for tool in "$@"; do
    real_tool="$(command -v "$tool" 2>/dev/null || true)"
    if [[ -n "$real_tool" ]]; then
      ln -sf "$real_tool" "$dest/$tool"
    elif ((stub_missing)); then
      printf '#!/bin/sh\nexit 0\n' > "$dest/$tool"
      chmod +x "$dest/$tool"
    fi
  done
}
