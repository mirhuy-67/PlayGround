#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
: "${OPENCODE_WEB_DIR:?OPENCODE_WEB_DIR must be set by the preview worker}"
PORT="${PORT:-3000}"
DEPLOY_DIR="$PROJECT_DIR/dist"
export PROJECT_DIR DEPLOY_DIR

run() {
  /usr/bin/time -p "$@"
}

run mkdir -p "$DEPLOY_DIR" "$OPENCODE_WEB_DIR"

if [[ -f "$PROJECT_DIR/package.json" ]]; then
  if [[ -f "$PROJECT_DIR/package-lock.json" ]]; then
    run npm ci --no-audit --no-fund
  elif [[ -f "$PROJECT_DIR/pnpm-lock.yaml" ]] && command -v pnpm >/dev/null 2>&1; then
    run pnpm install --no-frozen-lockfile
  elif [[ -f "$PROJECT_DIR/yarn.lock" ]] && command -v yarn >/dev/null 2>&1; then
    run yarn install
  else
    run npm install --no-audit --no-fund
  fi
  if node -e 'process.exit(require(process.argv[1]).scripts?.build ? 0 : 1)' "$PROJECT_DIR/package.json"; then
    run npm run build
  fi
else
  run cp "$PROJECT_DIR/index.html" "$DEPLOY_DIR/index.html"
fi

if [[ ! -f "$DEPLOY_DIR/index.html" ]]; then
  echo "Build did not produce $DEPLOY_DIR/index.html" >&2
  exit 1
fi

PROJECT_DIR="$PROJECT_DIR" DEPLOY_DIR="$DEPLOY_DIR" OPENCODE_WEB_DIR="$OPENCODE_WEB_DIR" run node -e '
const fs = require("node:fs");
const path = require("node:path");
const destination = path.join(process.env.OPENCODE_WEB_DIR, "deployment-output.json");
const data = { project: process.env.PROJECT_DIR, directory: process.env.DEPLOY_DIR };
fs.writeFileSync(destination, JSON.stringify(data) + "\n");
'

PORT="$PORT" DEPLOY_DIR="$DEPLOY_DIR" run node -e '
const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const root = path.resolve(process.env.DEPLOY_DIR);
const mime = { ".html":"text/html; charset=utf-8", ".js":"text/javascript; charset=utf-8", ".css":"text/css; charset=utf-8", ".json":"application/json", ".svg":"image/svg+xml", ".png":"image/png", ".jpg":"image/jpeg", ".jpeg":"image/jpeg", ".webp":"image/webp", ".ico":"image/x-icon" };
http.createServer((req, res) => {
  let pathname;
  try { pathname = decodeURIComponent(new URL(req.url, "http://localhost").pathname); } catch { res.writeHead(400).end("Bad request"); return; }
  let file = path.resolve(root, "." + pathname);
  if (file !== root && !file.startsWith(root + path.sep)) { res.writeHead(403).end("Forbidden"); return; }
  try {
    if (fs.statSync(file).isDirectory()) file = path.join(file, "index.html");
    const body = fs.readFileSync(file);
    res.writeHead(200, { "Content-Type": mime[path.extname(file)] || "application/octet-stream", "Cache-Control": "no-cache" });
    res.end(body);
  } catch { res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" }).end("Not found"); }
}).listen(Number(process.env.PORT || 3000), "0.0.0.0", () => console.log(`Serving ${root} on port ${process.env.PORT || 3000}`));
'
