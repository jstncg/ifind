#!/bin/bash
# Was the iFind.app that you downloaded made from this source? Builds the source here and compares every file.
# Usage: scripts/same.sh [iFind.app] [another iFind.app]
#   The first one is what you downloaded (default: /Applications/iFind.app). First check out the same version of the source: git checkout v0.3
#   With the second one it builds nothing and compares the two, for example with the app that GitHub built.
# The signature and the ticket of Apple are taken off both before they are compared: they are put on after the build, and nobody else can make the same ones. But what a signature lets
# the app do has to be the same too.
set -euo pipefail
GOT="$(cd "${1:-/Applications/iFind.app}" && pwd)"; MADE="${2:+$(cd "$2" && pwd)}"; cd "$(dirname "$0")/.."; work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
if [ -z "$MADE" ]; then
  theirs=$(vtool -show-build "$GOT/Contents/MacOS/iFind" | awk '/ sdk /{print $2}'); mine=$(xcrun --show-sdk-version)
  [ "$theirs" = "$mine" ] || echo "It was built with the Xcode for macOS $theirs, and here is the one for $mine. With another Xcode the programs differ, although the source is the same."
  IFIND_UPDATES=1 bash mac/build.sh "$work" >/dev/null 2>&1 || { echo "The build failed. See: bash mac/build.sh"; exit 2; }
  MADE="$work/iFind.app"
fi
python3 -I - "$work" "$MADE" "$GOT" <<'PY'
import os, plistlib, re, shutil, subprocess, sys
work, made, got = sys.argv[1:]
skip = ("Contents/_CodeSignature/CodeResources", "Contents/CodeResources", "Contents/embedded.provisionprofile") # the signature and the ticket. Sparkle has a signature of its own inside
files = lambda app: {f for d, ds, fs in os.walk(app) for x in fs + [l for l in ds if os.path.islink(os.path.join(d, l))] if (f := os.path.relpath(os.path.join(d, x), app)) not in skip and not f.endswith("/_CodeSignature/CodeResources")}
def body(app, f):
    if os.path.islink(os.path.join(app, f)): return b"a link to " + os.readlink(os.path.join(app, f)).encode()
    data = open(os.path.join(app, f), "rb").read()
    if data[:4] == b"\xcf\xfa\xed\xfe": # a program: without its signature, and without the 8 bytes that say how much memory the signature takes
        copy = work + "/bare"; shutil.copy(os.path.join(app, f), copy); subprocess.run(["codesign", "--remove-signature", copy], check=True)
        data = bytearray(open(copy, "rb").read()); at = 32
        for _ in range(int.from_bytes(data[16:20], "little")): # its load commands
            kind, size = (int.from_bytes(data[at + i:at + i + 4], "little") for i in (0, 4))
            if kind == 0x1b: data[at + 8:at + 24] = bytes(16) # LC_UUID, a label that the linker makes from the name of the file, too. No code sees it
            at += size
        at = data.index(b"__LINKEDIT\0") + 24; return bytes(data[:at] + data[at + 8:])
    return bytes(sorted(data)) if f.endswith(".mlmodelc/coremldata.bin") else data # Apple's compiler writes the entries of this one in another order each time
def may(app, f): # its rights, without the folder that has the name of a team, and whether macOS keeps foreign code out of it
    ask = lambda *how: subprocess.run(["codesign", "-d", *how, os.path.join(app, f)], capture_output=True)
    rights = plistlib.loads(ask("--entitlements", "-", "--xml").stdout or plistlib.dumps({}))
    groups = [g for g in rights.pop("com.apple.security.application-groups", []) if not re.fullmatch(r"[A-Z0-9]{10}\.co\.ryulabs\.ifind", g)]
    return rights, groups, "runtime" in re.search(r"flags=\S*", ask("--verbose=2").stderr.decode() + "flags=").group()
a, b = files(made), files(got)
if "Contents/MacOS/iFind" not in a & b: sys.exit("There is no iFind in one of them, so nothing was compared.")
for f in sorted(a - b): print("  missing in the download:", f)
for f in sorted(b - a): print("  only in the download:", f)
different = [f for f in sorted(a & b) if body(made, f) != body(got, f)]
for f in different: print("  different:", f)
for f in sorted(a & b):
    if f.startswith(("Contents/MacOS/", "Contents/Helpers/", "Contents/Frameworks/")) and may(made, f) != may(got, f): different.append(f); print("  its signature allows something else:", f)
if different or a != b: sys.exit(f"NOT the same: {len(different) + len(a ^ b)} of {len(a | b)} files")
print(f"The same: all {len(a)} files, and what the app may do.")
PY
