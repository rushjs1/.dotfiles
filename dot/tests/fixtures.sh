#!/usr/bin/env bash
# Shared test fixture helpers for dot/tests/stow.

# Copy the full dot runtime (bin/, lib/, commands/) into a scratch repo checkout.
copy_dot_runtime() {
  local src_repo="$1" dest_repo="$2"
  mkdir -p "$dest_repo/dot"
  cp -RP "$src_repo/dot/bin" "$src_repo/dot/lib" "$src_repo/dot/commands" "$dest_repo/dot/"
  chmod +x "$dest_repo/dot/bin/dot" "$dest_repo/dot/lib/inspect.pl"
}

# Build a restricted PATH directory containing symlinks to only the listed tools.
# Always keep the caller's exact tool list visible at the call site.
make_tool_bin() {
  local dest="$1"
  shift
  mkdir -p "$dest"
  local tool real_tool
  for tool in "$@"; do
    real_tool="$(command -v "$tool" 2>/dev/null || true)"
    if [[ -n "$real_tool" ]]; then
      ln -sf "$real_tool" "$dest/$tool"
    fi
  done
}
