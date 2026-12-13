const { spawn } = require("node:child_process");
const { createInterface } = require("node:readline");

// The managed app-server speaks WebSocket JSON-RPC on its local control socket.
// Query its connection state without enabling, disabling or restarting it.
const transport = spawn("websocat", [
  "--text", "--ws-c-uri=ws://localhost/", "-", `ws-c:unix-connect:${process.argv[2]}`,
], { stdio: ["pipe", "pipe", "ignore"] });

const replies = createInterface({ input: transport.stdout });
const deadline = setTimeout(finish, 5000);
let finished = false;

function finish(status) {
  if (finished) return;
  finished = true;
  clearTimeout(deadline);
  replies.close();
  transport.stdin.destroy();
  transport.kill();
  if (typeof status === "string") {
    console.log(status);
  } else {
    process.exitCode = 1;
  }
}

function send(message) {
  transport.stdin.write(JSON.stringify(message) + "\n");
}

transport.on("error", () => finish());
transport.stdin.on("error", () => finish());
transport.on("close", () => finish());

replies.on("line", (line) => {
  let reply;
  try {
    reply = JSON.parse(line);
  } catch {
    finish();
    return;
  }
  if (reply?.id === 1 && reply.result) {
    send({ method: "initialized" });
    send({ id: 2, method: "remoteControl/status/read" });
  } else if (reply?.id === 2 || (reply?.id === 1 && reply.error)) {
    const status = reply.result?.status;
    finish(["connected", "connecting", "disabled", "errored"].includes(status) ? status : undefined);
  }
});

send({
  id: 1,
  method: "initialize",
  params: {
    clientInfo: { name: "haos-codex-remote", version: "1" },
    capabilities: { experimentalApi: true },
  },
});
