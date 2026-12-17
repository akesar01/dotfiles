#!/usr/bin/env bash
# Weekly: mine the last 7 days of Claude Code transcripts for repeated decisions and
# update the managed rules block in ~/.claude/CLAUDE.md. Run by launchd (Mon 10:00).
#   --dry-run   print the proposed summary and diff, change nothing
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
DRY=0; [ "${1:-}" = "--dry-run" ] && DRY=1
HERE="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="$HOME/.claude/CLAUDE.md"
STATE="$HOME/.claude/rules-weekly"
mkdir -p "$STATE/backups"; touch "$STATE/CHANGELOG.md"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
START='<!-- auto-rules:start -->'; END='<!-- auto-rules:end -->'
notify() { osascript -e "display notification \"$1\" with title \"Claude rules (weekly)\"" >/dev/null 2>&1 || true; }

grep -qxF "$START" "$TARGET" && grep -qxF "$END" "$TARGET" || { echo "markers missing in $TARGET"; notify "Markers missing in CLAUDE.md; skipped"; exit 1; }
awk -v s="$START" -v e="$END" '$0==e{f=0} f{print} $0==s{f=1}' "$TARGET" > "$WORK/current.md"

python3 -I "$HERE/bin/claude-rules-extract.py" --days 7 --out "$WORK/signals.txt"
[ -s "$WORK/signals.txt" ] || { echo "$(date '+%F %T') no signals"; exit 0; }

{
  cat "$HERE/claude/rules-weekly-prompt.md"
  printf '\n## Current block\n\n'; cat "$WORK/current.md"
  printf '\n## Changelog of past runs\n\n'; tail -c 20000 "$STATE/CHANGELOG.md"
  printf '\n## Decision signals, last 7 days\n\n'; cat "$WORK/signals.txt"
} > "$WORK/prompt.txt"

# Neutral cwd + project/local settings only: no user hooks, no repo CLAUDE.md, no tools.
cd "$WORK"
claude -p --model opus --setting-sources project,local --no-session-persistence --tools "" \
  < "$WORK/prompt.txt" > "$WORK/out.txt"

python3 -I - "$WORK" <<'PY'
import re, sys, pathlib
w = pathlib.Path(sys.argv[1]); out = (w / "out.txt").read_text()
summ = re.search(r"<summary>\s*(.*?)\s*</summary>", out, re.S)
block = re.search(r"<block>\s*(.*?)\s*</block>", out, re.S)
if not (summ and block):
    sys.exit("model output missing <summary>/<block>")
b = block.group(1).strip() + "\n"
if re.search(r"eyJ[\w-]{10,}\.|auto-rules:(start|end)", b):
    sys.exit("block contains a token or a marker; refusing")
if len(b.splitlines()) > 60 or len(b.strip()) < 40:
    sys.exit(f"block size out of range ({len(b.splitlines())} lines)")
(w / "summary.txt").write_text(summ.group(1).strip() + "\n")
(w / "new.md").write_text(b)
PY

if diff -q "$WORK/current.md" "$WORK/new.md" >/dev/null; then
  echo "$(date '+%F %T') no change"; [ $DRY = 1 ] && cat "$WORK/summary.txt"; exit 0
fi
diff -u "$WORK/current.md" "$WORK/new.md" > "$WORK/diff.txt" || true

if [ $DRY = 1 ]; then cat "$WORK/summary.txt" "$WORK/diff.txt"; exit 0; fi

cp -p "$TARGET" "$STATE/backups/CLAUDE.md.$(date +%Y%m%d-%H%M%S)"
python3 -I - "$TARGET" "$WORK/new.md" "$START" "$END" <<'PY'
import sys, pathlib
t, new, s, e = sys.argv[1:5]
p = pathlib.Path(t); text = p.read_text()
head, rest = text.split(s + "\n", 1); _, tail = rest.split(e, 1)
p.write_text(head + s + "\n" + pathlib.Path(new).read_text() + e + tail)
PY
{ printf '\n## %s\n\n' "$(date '+%F')"; cat "$WORK/summary.txt"; printf '\n```diff\n'; cat "$WORK/diff.txt"; printf '```\n'; } >> "$STATE/CHANGELOG.md"
ls -1t "$STATE/backups" | tail -n +13 | sed "s|^|$STATE/backups/|" | xargs rm -f
echo "$(date '+%F %T') updated: $(tr '\n' ' ' < "$WORK/summary.txt")"
notify "$(head -c 200 "$WORK/summary.txt" | tr '\n' ' ')"
