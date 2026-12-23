#!/bin/bash
# Everything that must hold before a change goes in: no way to the internet, all checks in the real app on made-up chats, and no way for
# another program to read the texts through iFind. Needs a Mac with Xcode and python3. Shows no window.
cd "$(dirname "$0")/.."
status=0
if node --no-warnings -e 'require("node:sqlite")' 2>/dev/null; then node --no-warnings mac/e2e/ugly.mjs || status=1; else echo "not run, it needs Node 22.5 or newer: mac/e2e/ugly.mjs"; fi
node mac/e2e/cases.mjs >/dev/null || { echo "FAIL  mac/e2e/cases.mjs"; status=1; }
for f in web/mac/*.js web/src/*.js; do node --check --input-type=module < "$f" || { echo "FAIL  $f does not start as a module"; status=1; }; done # node --check FILE reads an old script, and does not see a name that is there twice
bash mac/build.sh >/dev/null && bash mac/build.sh --tests >/dev/null || exit 1
bash mac/e2e/no-network.sh mac/build/iFind.app mac/build/tests/iFind.app || status=1
bash mac/e2e/keeps.sh mac/build/iFind.app mac/build/tests/iFind.app || status=1
bash mac/e2e/run.sh || status=1
python3 mac/e2e/every-text.py mac/build/tests/iFind.app || status=1 # does every text of the database reach the page, in the form of each macOS?
bash mac/e2e/update.sh e2e-out/updates || status=1 # an older iFind brings itself up to date
bash mac/e2e/doors.sh || status=1
exit $status
