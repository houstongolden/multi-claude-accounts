#!/bin/bash
# Repeatable per-Mac setup; existing logins and sessions stay in place.
# ./cli/install.sh [account ...] (default bamfcom); ./cli/install.sh --status
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
BIN="$HOME/.local/bin"
ROOT="${CLAUDE_ACCOUNTS_HOME:-$HOME/.claude-accounts}"
names=("$@")
if [ "${1:-}" = --status ]; then names=("${@:2}"); check_only=1; else check_only=0; fi
[ "${#names[@]}" -gt 0 ] || names=(bamfcom)
for name in "${names[@]}"; do
  [[ "$name" =~ ^[a-zA-Z][a-zA-Z0-9_-]*$ ]] || { echo "invalid account name: $name" >&2; exit 2; }
done
status() {
  local failed=0 name
  if [ "$(readlink "$BIN/claude-acct" 2>/dev/null || true)" = "$SRC/claude-acct" ]; then
    echo "CLI: installed from this checkout"
  else echo "PROBLEM: CLI does not point to this checkout"; failed=1; fi
  if [ -x "$BIN/claude-acct" ]; then "$BIN/claude-acct" status; else echo "PROBLEM: claude-acct missing"; failed=1; fi
  for name in "${names[@]}"; do
    if [ -d "$ROOT/$name" ] && [ -x "$BIN/claude-$name" ]; then echo "$name: config and wrapper present"
    else echo "PROBLEM: $name config or wrapper missing"; failed=1; fi
  done
  if [[ " ${names[*]} " == *" bamfcom "* ]]; then
    if [ -d '/Applications/Google Chrome Canary.app' ]; then echo 'c2 browser: Canary installed'
    else echo 'PROBLEM: install Google Chrome Canary for c2'; failed=1; fi
    python3 - "$HOME/Library/Application Support/Claude Accounts/profiles.json" <<'PY' || failed=1
import json, os, sys
try: profiles = json.load(open(sys.argv[1]))
except (OSError, ValueError): profiles = []
p = next((p for p in profiles if p.get('name') == 'BAMF.com'), None)
app_dirs = ['/Applications', os.path.expanduser('~/Applications/Claude Accounts')]
installed = any(os.path.isdir(os.path.join(d, 'Claude BAMF.com.app')) for d in app_dirs)
if p and p.get('colorHex', '').lower() == '#d48806' and installed:
    print('c2 native app: yellow Claude BAMF.com present')
else:
    print('PROBLEM: create or check yellow Claude BAMF.com (#D48806) in Claude Accounts')
    sys.exit(1)
PY
  fi
  if [ -x '/Applications/Claude Accounts.app/Contents/MacOS/ClaudeAccounts' ]; then
    '/Applications/Claude Accounts.app/Contents/MacOS/ClaudeAccounts' --doctor || failed=1
  else echo 'PROBLEM: Claude Accounts app missing; run ./build.sh install'; failed=1; fi
  return "$failed"
}
if [ "$check_only" = 1 ]; then status; exit; fi
[ -f "$SRC/claude-acct" ] && [ -f "$SRC/acct-open" ] || { echo 'full repo checkout required' >&2; exit 2; }
mkdir -p "$BIN" "$ROOT"
chmod 700 "$ROOT"
backup_dir=''
backup_if_changed() {
  local path="$1" expected="$2" mode="${3:-file}"
  [ -e "$path" ] || [ -L "$path" ] || return 0
  if [ -L "$path" ]; then [ "$(readlink "$path")" = "$expected" ] && return 0
  elif [ "$mode" = file ] && [ -f "$path" ]; then cmp -s "$path" "$expected" && return 0; fi
  if [ -z "$backup_dir" ]; then
    backup_dir="$ROOT/setup-backups/$(date +%Y%m%dT%H%M%S)-$$"
    mkdir -p "$backup_dir"; chmod 700 "$ROOT/setup-backups" "$backup_dir"
  fi
  cp -Pp "$path" "$backup_dir/$(basename "$path")"
  echo "backed up $(basename "$path") in $backup_dir"
}
backup_if_changed "$BIN/claude-acct" "$SRC/claude-acct" symlink
if [ "$(readlink "$BIN/claude-acct" 2>/dev/null || true)" != "$SRC/claude-acct" ]; then
  ln -sfn "$SRC/claude-acct" "$BIN/claude-acct"
fi
for name in "${names[@]}"; do
  wrapper="$BIN/claude-$name"
  expected="$(mktemp)"
  printf '#!/bin/sh\nexec "$HOME/.local/bin/claude-acct" %s "$@"\n' "$name" > "$expected"
  backup_if_changed "$wrapper" "$expected"
  if [ ! -f "$wrapper" ] || ! cmp -s "$wrapper" "$expected"; then cp "$expected" "$wrapper"; chmod 755 "$wrapper"; fi
  rm -f "$expected"
  "$BIN/claude-acct" add "$name"
done
echo 'Setup complete. Personal OAuth stays in the native Claude window and browser.'
status
