// helm test for an MCP endpoint over Streamable HTTP.
// MCP_URL is the endpoint. MCP_EXPECT is "tools" (initialize, then tools/list
// must return at least one tool) or "unauthorized" (a request without a token
// must be answered 401). Exits 0 on the expected answer and 1 on anything else.
// A session the server opened is closed before it exits.
const url = process.env.MCP_URL;
const expect = process.env.MCP_EXPECT;
const TIMEOUT_MS = 60000;
let sessionId;
let version;

// Thrown, not exited, so that the session is still closed.
function fail(message) {
  throw new Error(message);
}

function sessionHeaders() {
  const headers = {};
  if (sessionId) headers['mcp-session-id'] = sessionId;
  if (version) headers['mcp-protocol-version'] = version;
  return headers;
}

function post(body) {
  return fetch(url, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      accept: 'application/json, text/event-stream',
      ...sessionHeaders(),
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
}

// The answer to request `id`: the JSON body, or the matching message in an
// event stream, which the server may use for any POST.
async function answer(res, id) {
  const type = res.headers.get('content-type') || '';
  if (!type.includes('text/event-stream')) return res.json();
  const decoder = new TextDecoder();
  let buffer = '';
  for await (const chunk of res.body) {
    // On the joined buffer: a CRLF may be split across two chunks.
    buffer = (buffer + decoder.decode(chunk, { stream: true })).replace(/\r\n/g, '\n');
    let end;
    while ((end = buffer.indexOf('\n\n')) >= 0) {
      const event = buffer.slice(0, end);
      buffer = buffer.slice(end + 2);
      const data = event
        .split('\n')
        .filter((line) => line.startsWith('data:'))
        .map((line) => line.slice(5).trimStart())
        .join('\n');
      if (!data) continue;
      let message;
      try {
        message = JSON.parse(data);
      } catch {
        continue;
      }
      // A request from the server, such as ping, numbers its own ids.
      if (message.id === id && !message.method) return message;
    }
  }
  return fail(`the stream ended without an answer to request ${id}`);
}

// So a stateful server stops the session's process now, not at its timeout. Best
// effort: a server may refuse DELETE, and no answer changes the result.
async function closeSession() {
  if (!sessionId) return;
  const options = { method: 'DELETE', headers: sessionHeaders(), signal: AbortSignal.timeout(5000) };
  await fetch(url, options).catch(() => {});
}

async function main() {
  if (!url) fail('MCP_URL is not set');
  if (expect !== 'tools' && expect !== 'unauthorized') {
    fail(`MCP_EXPECT must be tools or unauthorized, got ${expect}`);
  }
  const init = await post({
    jsonrpc: '2.0',
    id: 1,
    method: 'initialize',
    params: {
      protocolVersion: '2025-06-18',
      capabilities: {},
      clientInfo: { name: 'helm-test', version: '1' },
    },
  });
  sessionId = init.headers.get('mcp-session-id');
  if (expect === 'unauthorized') {
    if (init.status !== 401) {
      fail(`expected 401 for a request without a token, got ${init.status}`);
    }
    console.log(`OK: ${url} answered 401 to a request without a token`);
    return;
  }
  if (!init.ok) fail(`initialize: HTTP ${init.status}`);
  const hello = await answer(init, 1);
  if (!hello.result) fail(`initialize: ${JSON.stringify(hello.error ?? hello)}`);
  version = hello.result.protocolVersion;

  const ready = await post({ jsonrpc: '2.0', method: 'notifications/initialized' });
  if (!ready.ok) fail(`notifications/initialized: HTTP ${ready.status}`);
  await ready.arrayBuffer();

  const list = await post({ jsonrpc: '2.0', id: 2, method: 'tools/list' });
  if (!list.ok) fail(`tools/list: HTTP ${list.status}`);
  const listed = await answer(list, 2);
  const tools = listed.result?.tools;
  if (!Array.isArray(tools) || tools.length === 0) {
    fail(`tools/list returned no tools: ${JSON.stringify(listed.error ?? listed.result)}`);
  }
  console.log(`OK: ${url} listed ${tools.length} tool(s), first: ${tools[0].name}`);
}

main()
  .then(
    () => 0,
    (err) => {
      // || and not ??: a failed connection to several addresses has an empty message.
      console.error(`FAIL: ${err.cause?.message || err.cause?.code || err.message}`);
      return 1;
    },
  )
  .then(async (code) => {
    await closeSession();
    process.exit(code);
  });
