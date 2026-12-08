#!/bin/bash
# Installs the claude-acct CLI on this Mac and creates the second account.
#   curl -fsSL https://raw.githubusercontent.com/houstongolden/multi-claude-accounts/main/cli/install.sh | bash
#   or, from a clone: ./cli/install.sh [account-name ...]   (default: bamfcom)
set -euo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
mkdir -p "$HOME/.local/bin"
if [ -f "$SRC/claude-acct" ]; then ln -sfn "$SRC/claude-acct" "$HOME/.local/bin/claude-acct"
else curl -fsSL https://raw.githubusercontent.com/houstongolden/multi-claude-accounts/main/cli/claude-acct \
       -o "$HOME/.local/bin/claude-acct"; chmod +x "$HOME/.local/bin/claude-acct"; fi
for n in "${@:-bamfcom}"; do
  "$HOME/.local/bin/claude-acct" add "$n"
  cat > "$HOME/.local/bin/claude-$n" <<SH
#!/bin/sh
exec "\$HOME/.local/bin/claude-acct" $n "\$@"
SH
  chmod +x "$HOME/.local/bin/claude-$n"
done
echo "done. accounts: claude (main), $(printf 'claude-%s ' "${@:-bamfcom}")"
