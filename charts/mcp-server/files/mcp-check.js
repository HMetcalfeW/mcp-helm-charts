// helm test for an MCP endpoint over Streamable HTTP.
// MCP_URL is the endpoint. MCP_EXPECT is "tools" (tools/list must return at least
// one tool) or "unauthorized" (a request without a token must be answered 401).
// server/discover goes first. A server that answers it with MCP 2026-07-28 gets
// that revision's tools/list; any other gets initialize, then tools/list.
// Exits 0 on the expected answer and 1 on anything else.
// A session the server opened is closed before it exits.
const url = process.env.MCP_URL;
const expect = process.env.MCP_EXPECT;
const TIMEOUT_MS = 60000;
const MODERN = '2026-07-28';
const CLIENT = { name: 'helm-test', version: '1' };
// MCP 2026-07-28 has no handshake, so each request describes the client.
const META = {
  'io.modelcontextprotocol/protocolVersion': MODERN,
  'io.modelcontextprotocol/clientCapabilities': {},
  'io.modelcontextprotocol/clientInfo': CLIENT,
};
let sessionId;
let version;

// Thrown, not exited, so that the session is still closed.
function fail(message) {
  throw new Error(message);
}

// A request that got no answer: two can go first, so the line names which.
function unanswered(method, err) {
  // || and not ??: a failed connection to several addresses has an empty message.
  fail(`${method}: ${err.cause?.message || err.cause?.code || err.message}`);
}

// An answer that cannot be used.
function describe(method, res, message) {
  const error = message.error ? ` ${JSON.stringify(message.error).slice(0, 200)}` : '';
  return `${method}: HTTP ${res.status}${error}`;
}

function sessionHeaders() {
  const headers = {};
  if (sessionId) headers['mcp-session-id'] = sessionId;
  if (version) headers['mcp-protocol-version'] = version;
  return headers;
}

function post(body, headers = sessionHeaders()) {
  return fetch(url, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      accept: 'application/json, text/event-stream',
      ...headers,
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  }).catch((err) => unanswered(body.method, err));
}

function modern(id, method) {
  const body = { jsonrpc: '2.0', id, method, params: { _meta: META } };
  return [body, { 'mcp-protocol-version': MODERN, 'mcp-method': method }];
}

// The message in a body that is not a stream; {} when it holds none.
function parse(text) {
  try {
    return JSON.parse(text) ?? {};
  } catch {
    return {};
  }
}

// The matching message in an event stream, which the server may use for any
// POST, or null when the stream ends without it.
async function fromStream(res, id) {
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
  return null;
}

// The answer to a request. An error status is never searched as a stream.
async function answer(res, { id, method }) {
  const type = res.headers.get('content-type') || '';
  const streamed = res.ok && id && type.includes('text/event-stream');
  const read = streamed ? fromStream(res, id) : res.text().then(parse);
  const message = await read.catch((err) => unanswered(method, err));
  if (message === null) fail(`the stream ended without an answer to request ${id}`);
  return message;
}

// So a stateful server stops the session's process now, not at its timeout. Best
// effort: a server may refuse DELETE, and no answer changes the result.
async function closeSession() {
  if (!sessionId) return;
  const options = { method: 'DELETE', headers: sessionHeaders(), signal: AbortSignal.timeout(5000) };
  await fetch(url, options).catch(() => {});
}

async function discover() {
  const [body, headers] = modern(1, 'server/discover');
  const res = await post(body, headers);
  sessionId = res.headers.get('mcp-session-id');
  const message = await answer(res, body);
  // A legacy server may open a session as it refuses; initialize must not carry it.
  await closeSession();
  sessionId = undefined;
  const versions = message.result?.supportedVersions;
  const isModern = res.ok && Array.isArray(versions) && versions.includes(MODERN);
  return { status: res.status, isModern, refusal: describe(body.method, res, message) };
}

// Checks the answer to tools/list and prints the pass line.
async function report(res, request, spoken) {
  const listed = await answer(res, request);
  if (!res.ok || !(listed.result || listed.error)) fail(describe(request.method, res, listed));
  const tools = listed.result?.tools;
  if (!Array.isArray(tools) || tools.length === 0) {
    fail(`tools/list returned no tools: ${JSON.stringify(listed.error ?? listed.result)}`);
  }
  console.log(`OK: ${url} listed ${tools.length} tool(s), first: ${tools[0].name}, MCP ${spoken}`);
}

// The whole verdict when MCP_EXPECT is unauthorized.
function unauthorized(status) {
  if (status !== 401) fail(`expected 401 for a request without a token, got ${status}`);
  console.log(`OK: ${url} answered 401 to a request without a token`);
}

async function main() {
  if (!url) fail('MCP_URL is not set');
  if (expect !== 'tools' && expect !== 'unauthorized') {
    fail(`MCP_EXPECT must be tools or unauthorized, got ${expect}`);
  }
  const probe = await discover();
  if (probe.status === 401 && expect === 'tools') {
    fail('server/discover: HTTP 401: the server wants a token; if that is intended, set helmTest.expect to unauthorized');
  }
  if (expect === 'unauthorized' && (probe.status === 401 || probe.isModern)) return unauthorized(probe.status);
  if (probe.isModern) {
    const [body, headers] = modern(2, 'tools/list');
    return report(await post(body, headers), body, MODERN);
  }
  const hello = {
    jsonrpc: '2.0',
    id: 1,
    method: 'initialize',
    params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: CLIENT },
  };
  const init = await post(hello);
  sessionId = init.headers.get('mcp-session-id');
  if (expect === 'unauthorized') return unauthorized(init.status);
  const welcome = await answer(init, hello);
  if (!init.ok || !welcome.result) fail(`${describe(hello.method, init, welcome)}; ${probe.refusal}`);
  version = welcome.result.protocolVersion;

  const ready = { jsonrpc: '2.0', method: 'notifications/initialized' };
  const readied = await post(ready);
  const reply = await answer(readied, ready);
  if (!readied.ok) fail(describe(ready.method, readied, reply));

  const list = { jsonrpc: '2.0', id: 2, method: 'tools/list' };
  await report(await post(list), list, version);
}

main()
  .then(
    () => 0,
    (err) => {
      console.error(`FAIL: ${err.message}`);
      return 1;
    },
  )
  .then(async (code) => {
    await closeSession();
    process.exit(code);
  });
