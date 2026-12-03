#!/bin/sh
# Regression: Daemon.diagnoseExit surfaces port-in-use bind failures cleanly
# instead of collapsing them into generic exit/offline messages.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

python3 - "$root" "$work" <<'PY'
from pathlib import Path
import sys

root, work = map(Path, sys.argv[1:])
src = (root / "app/Sources/Reflex/Daemon.swift").read_text()
sig = "nonisolated static func diagnoseExit("
idx = src.find(sig)
assert idx != -1
brace = src.find("{", idx)
depth = 0
end = brace
for i in range(brace, len(src)):
    if src[i] == "{":
        depth += 1
    elif src[i] == "}":
        depth -= 1
        if depth == 0:
            end = i + 1
            break
fn = src[idx:end]

(work / "main.swift").write_text(f"""
import Foundation

enum Daemon {{
    {fn}
}}

func check(_ cond: Bool, _ msg: String) {{
    if !cond {{ fputs("FAIL: \\(msg)\\n", stderr); exit(1) }}
}}

let bindLog = \"\"\"
reflexd: starting
reflexd: cannot listen on 127.0.0.1:47823: Failed to start server. Is port 47823 in use?
\"\"\"
let d1 = Daemon.diagnoseExit(status: 1, logTail: bindLog, logPath: "/tmp/reflexd.log", port: 47823)
check(d1.portInUse, "bind conflict must set portInUse=true")
check(d1.message.contains("47823") && d1.message.contains("Settings"), "bind message should guide user: \\(d1.message)")

let d2 = Daemon.diagnoseExit(status: 2, logTail: "fatal: boom\\n", logPath: "/tmp/reflexd.log", port: 47823)
check(!d2.portInUse, "generic exit must set portInUse=false")
check(d2.message == "reflexd exited (2); see /tmp/reflexd.log", "generic exit message")

print("PASS daemon port conflict diagnostics")
""")
PY

swiftc -swift-version 5 "$work/main.swift" -o "$work/test"
"$work/test"
