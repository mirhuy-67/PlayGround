#!/usr/bin/env bash
set -euo pipefail

CAPTURE_URL="${CAPTURE_URL:?CAPTURE_URL is required}"
CAPTURE_DIR="${CAPTURE_DIR:?CAPTURE_DIR is required}"
if ! node -e 'new URL(process.argv[1])' "$CAPTURE_URL" >/dev/null 2>&1; then
  echo "CAPTURE_URL must be a valid absolute URL." >&2
  exit 1
fi

run() {
  /usr/bin/time -p "$@"
}
run mkdir -p "$CAPTURE_DIR"
SESSION="capture-$$"
OPEN=false
close_browser() {
  if [[ "$OPEN" == true ]]; then
    /usr/bin/time -p playwright-cli -s="$SESSION" close >/dev/null 2>&1 || true
    OPEN=false
  fi
}
trap close_browser EXIT

# Use the installed Chrome channel rather than the absent Playwright-managed Chromium build.
OPEN=true
if ! run playwright-cli -s="$SESSION" open --browser chrome --headed "$CAPTURE_URL"; then
  echo "Browser startup or navigation failed for $CAPTURE_URL" >&2
  exit 75
fi

ready=false
for attempt in {1..20}; do
  if result="$(playwright-cli -s="$SESSION" eval '() => { const c=document.querySelector("#game,canvas"); if (document.readyState !== "complete" || !document.body || !c || c.width < 1 || c.height < 1) return "NOT_READY"; const x=c.getContext("2d"); if (!x) return "NO_CANVAS_CONTEXT"; x.getImageData(Math.floor(c.width/2),Math.floor(c.height/2),1,1); return "RENDER_OK"; }' 2>&1)" && [[ "$result" == *RENDER_OK* ]]; then
    ready=true
    break
  fi
  run sleep 0.5
done
if [[ "$ready" != true ]]; then
  echo "Page navigation completed but rendered content did not become ready." >&2
  exit 1
fi

run playwright-cli -s="$SESSION" resize 1280 800 || { echo "Desktop browser capture failed." >&2; exit 75; }
run sleep 1
run playwright-cli -s="$SESSION" screenshot --filename="$CAPTURE_DIR/final-desktop.png" || { echo "Desktop screenshot capture failed." >&2; exit 75; }
run playwright-cli -s="$SESSION" resize 390 844 || { echo "Mobile browser resize failed." >&2; exit 75; }
run sleep 1
run playwright-cli -s="$SESSION" screenshot --filename="$CAPTURE_DIR/final-mobile.png" || { echo "Mobile screenshot capture failed." >&2; exit 75; }

# Screenshot generation still happens for diagnosis; runtime exceptions are defects, not infrastructure failures.
console_log="$(playwright-cli -s="$SESSION" console error 2>&1 || true)"
if grep -Eiq 'ReferenceError|TypeError|SyntaxError|Uncaught (exception|error)' <<<"$console_log"; then
  echo "The page rendered, but browser runtime errors indicate a rendering defect:" >&2
  printf '%s\n' "$console_log" >&2
  exit 1
fi

close_browser
trap - EXIT
echo "Captured desktop and mobile views in $CAPTURE_DIR"
