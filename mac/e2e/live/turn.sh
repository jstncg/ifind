# Sourced by the live tests. They run one at a time on a Mac, because the stand-ins of two tests would hear each other. This waits for its turn.
LOCK=/private/tmp/find-screen.lock
has_turn() { local p=$$; while [ "${p:-0}" -gt 1 ]; do [ "$p" != "$(cat "$LOCK/pid" 2>/dev/null)" ] || return 0; p=$(ps -o ppid= -p "$p" | tr -d ' '); done; return 1; } # the script that started this one may have it
end_turn() { [ "$$" != "$(cat "$LOCK/pid" 2>/dev/null)" ] || rm -rf "$LOCK"; }
if ! has_turn; then
  until mkdir "$LOCK" 2>/dev/null; do
    owner=$(cat "$LOCK/pid" 2>/dev/null || true)
    if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; then rm -rf "$LOCK"; continue; fi # it ended without giving the turn back
    sleep 1
  done
  echo $$ > "$LOCK/pid"
fi
# Whoever has the turn is alone: an iFind that an aborted run left behind, of any folder, would stand beside the same window. The installed one stays.
for p in $(pgrep -f "iFind.app/Contents/MacOS/iFind --quiet$"); do case "$(ps -o command= -p "$p")" in /Applications/*) ;; *) kill "$p" 2>/dev/null || true;; esac; done
