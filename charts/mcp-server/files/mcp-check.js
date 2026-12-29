// helm test for an MCP endpoint over Streamable HTTP.
// MCP_URL is the endpoint. MCP_EXPECT is "tools" (tools/list must return at least
// one tool) or "unauthorized" (a request without a token must be answered 401).
// initialize goes first, then tools/list. A server that refuses initialize, with
// a 4xx or a JSON-RPC error, passes only if server/discover says it speaks MCP
// 2026-07-28, which has no initialize. A 401, 429, 5xx or -32603 is no refusal.
// Exits 0 on the expected answer and 1 on anything else.
// A session the server opened is closed before it exits.
// The Service's address may lag its pods: a request whose connection times out
// is tried again, for about three attempts in all. A refused connection is
// retried for initialize only, for 10 s.
const url = process.env.MCP_URL;
const expect = process.env.MCP_EXPECT;
const TIMEOUT_MS = 60000;
const REFUSED_RETRY_MS = 10000;
// fetch gives up on a connection after 10 s, so this allows about three attempts.
const CONNECT_TIMEOUT_RETRY_MS = 25000;
const RETRY_EVERY_MS = 500;
const MODERN = '2026-07-28';
const CLIENT = { name: 'helm-test', version: '1' };
let sessionId;
let version;
let method; // of the last request, to name one that got no answer
let retried = ''; // ends a pass line: without it, a pass after a retry looks clean

// Thrown, not exited, so that the session is still closed.
function fail(message) {
  throw Object.assign(new Error(message), { named: true });
}

// Server text must not split the one line printed.
function oneLine(text) {
  return text.replace(/[\x00-\x1f]/g, (char) => JSON.stringify(char).slice(1, -1));
}

// An answer that cannot be used: the request, the status and the server's error.
function describe(name, res, message) {
  const error = message.error ? ` ${JSON.stringify(message.error).slice(0, 200)}` : '';
  return `${name}: HTTP ${res.status}${error}`;
}

function sessionHeaders() {
  const headers = {};
  if (sessionId) headers['mcp-session-id'] = sessionId;
  if (version) headers['mcp-protocol-version'] = version;
  return headers;
}

// How long after the first attempt another may start; 0 where the error is final.
// A name with several addresses fails with one error for each, in `errors`.
// A refused later request is final: the server may have crashed after
// initialize, and a retry would hide that once the container had restarted.
function retryFor({ cause }, isInitialize) {
  const codes = [cause, ...(cause?.errors ?? [])].map((error) => error?.code);
  if (codes.includes('UND_ERR_CONNECT_TIMEOUT')) return CONNECT_TIMEOUT_RETRY_MS;
  return isInitialize && codes.includes('ECONNREFUSED') ? REFUSED_RETRY_MS : 0;
}

// Every POST. Right after an install kube-proxy may not yet send the Service's
// address to the ready pod, and right after an upgrade it may still send it to
// the old one. A connection then times out, likely because its first packets
// were dropped and it never recovers: a new connection may get through. The
// server never got the request, so sending it again is safe.
async function post(body, headers = sessionHeaders()) {
  method = body.method;
  const isInitialize = method === 'initialize';
  const start = Date.now();
  for (let attempt = 1; ; attempt++) {
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          accept: 'application/json, text/event-stream',
          ...headers,
        },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
      if (attempt > 1) retried += `, ${isInitialize ? '' : `${method} `}connected on attempt ${attempt}`;
      return res;
    } catch (err) {
      if (Date.now() + RETRY_EVERY_MS > start + retryFor(err, isInitialize)) throw err;
    }
    await new Promise((resolve) => setTimeout(resolve, RETRY_EVERY_MS));
  }
}

// A request of MCP 2026-07-28. There is no handshake, so it describes the client
// itself, and it belongs to no session.
function postModern(id, name) {
  const _meta = {
    'io.modelcontextprotocol/protocolVersion': MODERN,
    'io.modelcontextprotocol/clientCapabilities': {},
    'io.modelcontextprotocol/clientInfo': CLIENT,
  };
  const body = { jsonrpc: '2.0', id, method: name, params: { _meta } };
  return post(body, { 'mcp-protocol-version': MODERN, 'mcp-method': name });
}

// The message in a body that is not a stream; {} when it holds none.
function parse(text) {
  try {
    return JSON.parse(text) ?? {};
  } catch {
    return {};
  }
}

// The answer to request `id`: the JSON body, or the matching message in an
// event stream, which the server may use for any POST.
async function answer(res, id) {
  // The body of an error answer only adds to the failure line: it is never read
  // as a stream, it gets 5 s, and it may be missing.
  if (!res.ok) {
    const late = new Promise((resolve) => setTimeout(resolve, 5000, ''));
    return parse(await Promise.race([res.text(), late]).catch(() => ''));
  }
  const type = res.headers.get('content-type') || '';
  if (!type.includes('text/event-stream')) return parse(await res.text());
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

// Checks the answer to tools/list and prints the pass line.
async function report(list, spoken) {
  const listed = await answer(list, 2);
  if (!list.ok || !(listed.result || listed.error)) fail(describe('tools/list', list, listed));
  const tools = listed.result?.tools;
  if (!Array.isArray(tools) || tools.length === 0) {
    fail(`tools/list returned no tools: ${JSON.stringify(listed.error ?? listed.result)}`);
  }
  console.log(oneLine(`OK: ${url} listed ${tools.length} tool(s), first: ${tools[0].name}, MCP ${spoken}${retried}`));
}

// For a server that refused initialize. Only server/discover shows that it speaks
// MCP 2026-07-28: an older server with a broken initialize may still list tools.
async function withoutInitialize(refusal) {
  const found = await postModern(1, 'server/discover');
  const message = await answer(found, 1);
  const versions = message.result?.supportedVersions;
  if (!found.ok || !Array.isArray(versions) || !versions.includes(MODERN)) {
    fail(`${refusal}; ${describe('server/discover', found, message)}`);
  }
  await report(await postModern(2, 'tools/list'), MODERN);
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
      clientInfo: CLIENT,
    },
  });
  sessionId = init.headers.get('mcp-session-id');
  if (expect === 'unauthorized') {
    if (init.status !== 401) {
      fail(`expected 401 for a request without a token, got ${init.status}`);
    }
    console.log(`OK: ${url} answered 401 to a request without a token${retried}`);
    return;
  }
  if (init.status === 401) {
    fail('initialize: HTTP 401: the server wants a token; if that is intended, set helmTest.expect to unauthorized');
  }
  const hello = await answer(init, 1);
  if (!init.ok || !hello.result) {
    const refusal = describe('initialize', init, hello);
    const { status } = init;
    // A broken initialize, unlike a refused one, fails every older client.
    const broken = status === 429 || status >= 500 || hello.error?.code === -32603;
    if (broken || (status < 400 && !hello.error)) fail(refusal);
    return withoutInitialize(refusal);
  }
  version = hello.result.protocolVersion;

  const ready = await post({ jsonrpc: '2.0', method: 'notifications/initialized' });
  if (!ready.ok) fail(describe('notifications/initialized', ready, await answer(ready)));
  await ready.arrayBuffer();

  await report(await post({ jsonrpc: '2.0', id: 2, method: 'tools/list' }), version);
}

main()
  .then(
    () => 0,
    (err) => {
      // || and not ??: a failed connection to several addresses has an empty message.
      const cause = err.cause?.message || err.cause?.code || err.message;
      console.error(oneLine(`FAIL: ${err.named ? '' : `${method}: `}${cause}`));
      return 1;
    },
  )
  .then(async (code) => {
    await closeSession();
    process.exit(code);
  });
