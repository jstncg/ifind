# Sourced by the test scripts. APP becomes the test build: the one that was given, or a new one. Not the app that people run: that takes no made-up data, so it would read the real chats.
APP="${1:-}"; [ -n "$APP" ] || { bash mac/build.sh --tests >/dev/null; APP=mac/build/tests/iFind.app; }
# macOS prepares the model for each new test build, 45 to 208 MB, and never removes one: 10 GB in a day. What is older than an hour goes. A build that still needs its own gets it again.
find ~/Library/Caches/co.ryulabs.ifind.tests/com.apple.e5rt.e5bundlecache -mindepth 6 -maxdepth 6 -name main_bnns -mmin +60 2>/dev/null | while read -r part; do rm -rf "${part%/*/*/*}"; done || true
[ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" = co.ryulabs.ifind.tests ] || { echo "$APP is not a test build. Make one: bash mac/build.sh --tests"; exit 2; }
