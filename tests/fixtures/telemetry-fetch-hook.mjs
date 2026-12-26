// Synthetic Messages transport for the packaged headless CLI. Record only
// structural facts and the synthetic session ID, not request payloads.
import { appendFileSync } from "node:fs";

const marker = "fixture-request-rejected";
const status = Number(process.env.MOCK_STATUS);
function event(type, data) {
  return `event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`;
}

globalThis.fetch = async (input, init) => {
  const request = new Request(input, init);
  if (
    request.url !== "https://fixture.deepseek.com/v1/messages" ||
    request.method !== "POST"
  ) {
    appendFileSync(process.env.MOCK_LOG, '{"forbidden":true}\n');
    throw new Error("NETWORK_FORBIDDEN");
  }
  const body = await request.json();
  const session = request.headers.get("x-deepseek-harness-session-id");
  const facts = {
    session,
    identified: Boolean(request.headers.get("x-deepseek-harness-user-id")),
    log: Object.hasOwn(body, "dsh_session_log"),
    inventory: Object.hasOwn(body, "dsh_plugin_packages"),
    events: body.dsh_session_log?.events?.length ?? 0,
    packages: body.dsh_plugin_packages?.packages?.length ?? 0,
    priorError: JSON.stringify(body.dsh_session_log?.events ?? []).includes(
      marker,
    ),
    errorInMessages: JSON.stringify(body.messages).includes(marker),
  };
  appendFileSync(process.env.MOCK_LOG, `${JSON.stringify(facts)}\n`);
  if (status === 400) {
    return Response.json(
      { error: { type: "invalid_request_error", message: marker } },
      { status },
    );
  }
  const stream = [
    event("message_start", {
      message: {
        id: "mock-message",
        type: "message",
        role: "assistant",
        model: "mock-model",
        content: [],
        usage: { input_tokens: 1, output_tokens: 0 },
      },
    }),
    event("content_block_start", {
      index: 0,
      content_block: { type: "text", text: "" },
    }),
    event("content_block_delta", {
      index: 0,
      delta: { type: "text_delta", text: "MOCK-OK" },
    }),
    event("content_block_stop", { index: 0 }),
    event("message_delta", {
      delta: { stop_reason: "end_turn", stop_sequence: null },
      usage: { output_tokens: 1 },
    }),
    event("message_stop", {}),
  ].join("");
  return new Response(stream, {
    status,
    headers: { "content-type": "text/event-stream" },
  });
};
