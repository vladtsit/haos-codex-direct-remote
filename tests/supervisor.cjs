const { readFileSync } = require("node:fs");
const { createServer } = require("node:http");

if (process.argv[2] === "installer") {
  createServer((request, response) => {
    if (request.url !== "/install.sh") {
      response.writeHead(404).end();
      return;
    }
    response.end(`set -eu
mkdir -p "$CODEX_HOME/packages/standalone/current"
cp /tests/codex-fixture.sh "$CODEX_HOME/packages/standalone/current/codex"
chmod 0755 "$CODEX_HOME/packages/standalone/current/codex"
printf '%s\\n' "$CODEX_RELEASE" > "$CODEX_HOME/version"
`);
  }).listen(39145, "127.0.0.1");
} else {
  const config = {
    mode: process.env.TEST_MODE || "pair",
    git_branch: "main",
    ...(process.env.TEST_OPTIONS ? JSON.parse(readFileSync(process.env.TEST_OPTIONS, "utf8")) : {
      codex_version: "9.8.7",
    }),
  };
  createServer((request, response) => {
    const matched = request.method === "GET" && request.url === "/addons/self/options/config";
    response.writeHead(matched ? 200 : 404, { "content-type": "application/json" });
    response.end(JSON.stringify(matched ? { result: "ok", data: config } : { result: "error" }));
  }).listen(39144, "127.0.0.1");
}
