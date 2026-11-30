#!/usr/bin/env node
// Minimal deterministic Messages/SSE provider for the headless success test.
// It implements only the success path; the production mock server in dsh
// test-support is intentionally not part of the runtime package.
import { createServer } from "node:http";

const server = createServer(async (req, res) => {
  if (req.method !== "POST" || !req.url?.endsWith("/messages")) {
    res.writeHead(404, { "content-type": "text/plain" });
    res.end("not found\n");
    return;
  }
  // Drain the request body before responding; the adapter waits for the
  // complete request before consuming our SSE stream.
  for await (const _chunk of req) {
    // no-op
  }
  res.writeHead(200, {
    "content-type": "text/event-stream; charset=utf-8",
    "cache-control": "no-cache",
    connection: "keep-alive",
  });
  res.flushHeaders();
  const send = (event) => {
    res.write(`event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`);
  };
  send({
    type: "message_start",
    message: {
      id: "mock-message",
      type: "message",
      role: "assistant",
      model: "mock-model",
      content: [],
      usage: { input_tokens: 1, output_tokens: 0 },
    },
  });
  send({
    type: "content_block_start",
    index: 0,
    content_block: { type: "text", text: "" },
  });
  send({
    type: "content_block_delta",
    index: 0,
    delta: { type: "text_delta", text: "MOCK-OK" },
  });
  send({ type: "content_block_stop", index: 0 });
  send({
    type: "message_delta",
    delta: { stop_reason: "end_turn", stop_sequence: null },
    usage: { output_tokens: 1 },
  });
  send({ type: "message_stop" });
  res.end();
});

server.listen(0, "127.0.0.1", () => {
  const address = server.address();
  if (typeof address === "string" || address === null) {
    process.stderr.write("mock-llm: unexpected listener address\n");
    process.exit(1);
  }
  process.stdout.write(`http://127.0.0.1:${address.port}\n`);
});

function close() {
  server.close(() => process.exit(0));
  server.closeAllConnections?.();
}
process.on("SIGTERM", close);
process.on("SIGINT", close);
