#!/usr/bin/env python3
"""Extract the user's decision signals from recent Claude Code transcripts.

Writes one readable block per signal: typed messages (with the tail of the
assistant message they answered), AskUserQuestion answers, rejected or
classifier-denied tool calls, and interrupts. Tokens and secret values are
redacted. Used by claude-rules-weekly.sh.
"""
import argparse, glob, json, os, re, time
from datetime import datetime, timedelta, timezone

NOISE = ("<task-notification", "<bash-stdout", "<local-command", "This session is being continued")
DENY = ("doesn't want to proceed", "was rejected", "denied by the Claude Code auto mode classifier")
REDACT = [
    (re.compile(r"eyJ[\w-]{10,}\.[\w-]{10,}\.[\w-]{10,}"), "<JWT>"),
    (re.compile(r"(?i)\b([A-Z0-9_]*(PASSWORD|SECRET|TOKEN|API_KEY|PRIVATE_KEY|_URI|_URL)[A-Z0-9_]*)=\S+"), r"\1=<redacted>"),
    (re.compile(r"(?i)(mongodb(\+srv)?|postgres(ql)?|redis)://\S+"), r"\1://<redacted>"),
    (re.compile(r"\b(sk|pk|xox[abp])-[\w-]{12,}"), "<key>"),
]


def clean(text, limit):
    for rx, sub in REDACT:
        text = rx.sub(sub, text)
    return text[:limit]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--days", type=int, default=7)
    ap.add_argument("--out", required=True)
    ap.add_argument("--max-bytes", type=int, default=450_000)
    a = ap.parse_args()

    cutoff = (datetime.now(timezone.utc) - timedelta(days=a.days)).isoformat()
    root = os.path.expanduser("~/.claude/projects")
    signals = []
    for f in glob.glob(root + "/*/*.jsonl"):
        if os.path.getmtime(f) < time.time() - (a.days + 1) * 86400:
            continue
        proj = os.path.basename(os.path.dirname(f)).replace("-Users-ankit", "~")
        tools, last_asst, seen = {}, "", set()
        for line in open(f, errors="ignore"):
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if d.get("isSidechain") or d.get("uuid") in seen:
                continue
            seen.add(d.get("uuid"))
            content = (d.get("message") or {}).get("content")
            if d.get("type") == "assistant" and isinstance(content, list):
                for b in content:
                    if b.get("type") == "tool_use":
                        tools[b["id"]] = (b["name"], b.get("input"))
                    elif b.get("type") == "text" and b.get("text", "").strip():
                        last_asst = b["text"]
                continue
            ts = d.get("timestamp", "")
            if d.get("type") != "user" or ts < cutoff or d.get("isMeta") or d.get("isCompactSummary"):
                continue
            head = f"=== {ts[:16]} {proj} {d.get('sessionId', '')[:8]}"
            blocks = [{"type": "text", "text": content}] if isinstance(content, str) else (content or [])
            for b in blocks:
                if b.get("type") == "text":
                    t = b.get("text", "")
                    if t.startswith("<system-reminder>") or t.lstrip().startswith(NOISE):
                        continue
                    kind = "interrupt" if "[Request interrupted" in t else "msg"
                    body = f"  ASST> {clean(last_asst[-350:], 350)}\n  USER> {clean(t, 1500)}".replace("\r", "")
                    signals.append((ts, f"{head} [{kind}]\n{body}\n"))
                elif b.get("type") == "tool_result":
                    name, inp = tools.get(b.get("tool_use_id"), ("?", None))
                    c = b.get("content")
                    if isinstance(c, list):
                        c = " ".join(x.get("text", "") for x in c if isinstance(x, dict))
                    c = str(c or "")
                    if name == "AskUserQuestion":
                        signals.append((ts, f"{head} [ask]\n  Q> {clean(json.dumps(inp), 2500)}\n  A> {clean(c, 2000)}\n"))
                    elif name == "ExitPlanMode":
                        signals.append((ts, f"{head} [plan]\n  {clean(c, 1500)}\n"))
                    elif any(k in c for k in DENY):
                        why = "classifier" if "classifier" in c else "user-rejected"
                        signals.append((ts, f"{head} [deny:{why}]\n  TOOL> {name} {clean(json.dumps(inp), 600)}\n"))

    signals.sort()
    out, size = [], 0
    for _, s in reversed(signals):  # keep the most recent when over budget
        size += len(s.encode())
        if size > a.max_bytes:
            break
        out.append(s)
    with open(a.out, "w") as w:
        w.write("\n".join(reversed(out)))
    print(f"{len(out)} of {len(signals)} signals written to {a.out}")


if __name__ == "__main__":
    main()
