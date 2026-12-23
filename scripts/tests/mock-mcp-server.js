// A mock MCP endpoint for test-mcp-server-helm-test.sh. It prints its port on
// stdout, and the URL path picks how it behaves, such as /json or /modern. Each
// request is logged on stderr: the method of a POST, and the session and version
// headers of a DELETE, which is refused.
const http = require('node:http');

const MODERN = '2026-07-28';
// Not the version the client asks for, so the test proves the client echoes it.
const VERSION = '2025-03-26';
const TOOLS = [{ name: 'echo', inputSchema: { type: 'object' } }];
// Servers without initialize.
const MODERN_ONLY = ['modern', 'modernsse', 'modern200', 'modernsession', 'modernempty', 'modernnotools', 'moderncut'];
// Older servers that refuse initialize but still list their tools.
const BROKEN_INIT = ['noinit', 'anything', 'otherversion'];
// The methods of MCP 2025-06-18 that the check sends.
const KNOWN = ['initialize', 'notifications/initialized', 'tools/list'];
// Set when the fragile server gets a method it does not know; it stays broken.
let crashed = false;

function reply(res, status, message, headers = {}) {
  res.writeHead(status, { 'content-type': 'application/json', ...headers });
  res.end(message && JSON.stringify(message));
}

function refuse(res, status, id, error, headers) {
  reply(res, status, { jsonrpc: '2.0', id, error }, headers);
}

function unsupported(res, id, supported, headers) {
  refuse(res, 400, id, { code: -32022, message: 'Unsupported protocol version', data: { supported } }, headers);
}

// An event stream with CRLF, a comment, an unrelated message and a ping with the
// answer's id first, then the answer: its data split across two writes, and the
// CRLF that ends it split across two more. It is never closed.
function stream(res, message, headers) {
  res.writeHead(200, { 'content-type': 'text/event-stream', ...headers });
  const data = JSON.stringify(message);
  res.write(': hello\r\n\r\ndata: {"jsonrpc":"2.0","method":"notifications/message"}\r\n\r\n');
  res.write(`data: {"jsonrpc":"2.0","id":${message.id},"method":"ping"}\r\n\r\n`);
  res.write(`data: ${data.slice(0, 20)}`);
  setTimeout(() => res.write(`${data.slice(20)}\r\n\r`), 20);
  setTimeout(() => res.write('\n'), 40);
}

// An event stream that ends without the answer.
function cut(res, headers) {
  res.writeHead(200, { 'content-type': 'text/event-stream', ...headers });
  res.end(': nothing\n\n');
}

// A request of MCP 2026-07-28, refused unless it is well formed.
function modern(req, res, mode, { id, method, params }) {
  const headers = req.headers;
  if (
    headers['mcp-protocol-version'] !== MODERN ||
    headers['mcp-method'] !== method ||
    headers['mcp-session-id'] ||
    headers['mcp-name']
  ) {
    return refuse(res, 400, id, { code: -32020, message: 'Header mismatch' });
  }
  const meta = params?._meta;
  if (
    meta?.['io.modelcontextprotocol/protocolVersion'] !== MODERN ||
    typeof meta['io.modelcontextprotocol/clientCapabilities'] !== 'object' ||
    typeof meta['io.modelcontextprotocol/clientInfo'] !== 'object'
  ) {
    return refuse(res, 400, id, { code: -32602, message: 'Invalid params' });
  }
  let result;
  if (method === 'server/discover') {
    result = { supportedVersions: [MODERN], capabilities: { tools: {} } };
  } else if (method === 'tools/list' && mode !== 'modernnotools') {
    if (mode === 'moderncut') return cut(res);
    result = { tools: mode === 'modernempty' ? [] : TOOLS };
  } else {
    return refuse(res, 404, id, { code: -32601, message: 'Method not found' });
  }
  const message = { jsonrpc: '2.0', id, result: { resultType: 'complete', ttlMs: 0, cacheScope: 'private', ...result } };
  return mode === 'modernsse' ? stream(res, message) : reply(res, 200, message);
}

// A server of 2026-07-28 only, asked for anything without _meta.
function modernOnly(res, mode, { id, method }) {
  if (mode === 'modern200' && method === 'initialize') {
    return refuse(res, 200, id, { code: -32601, message: 'Method not found' });
  }
  return unsupported(res, id, [MODERN], mode === 'modernsession' ? { 'mcp-session-id': `s-${mode}` } : {});
}

// It reads neither _meta nor the headers of 2026-07-28, so it lists its tools
// for any tools/list.
function brokenInit(res, mode, { id, method }) {
  if (method === 'tools/list') return reply(res, 200, { jsonrpc: '2.0', id, result: { tools: TOOLS } });
  if (method === 'server/discover' && mode !== 'noinit') {
    const result = mode === 'anything' ? {} : { supportedVersions: ['2099-01-01'] };
    return reply(res, 200, { jsonrpc: '2.0', id, result });
  }
  return refuse(res, 400, id, { code: -32000, message: 'Bad Request' });
}

// The answer to initialize of an older server.
function hello(res, mode, id, session) {
  if (mode === 'rpcerror') return refuse(res, 200, id, { code: -32603, message: 'boom' });
  if (mode === 'html') {
    res.writeHead(200, { 'content-type': 'text/html' });
    return res.end('<!doctype html>');
  }
  if (mode === 'cut') return cut(res, session);
  const protocolVersion = { trailingver: `${VERSION}\n`, newlinever: `${VERSION}\nOK: forged` }[mode] ?? VERSION;
  const result = { protocolVersion, capabilities: {}, serverInfo: { name: 'mock', version: '1' } };
  const send = mode === 'sse' ? stream : (r, message, headers) => reply(r, 200, message, headers);
  return send(res, { jsonrpc: '2.0', id, result }, session);
}

// tools/list of an older server.
function list(res, mode, id) {
  if (mode === 'nolist') return reply(res, 500);
  if (mode === 'longerror') {
    return refuse(res, 500, id, { code: -32603, message: `${'x'.repeat(200)}BEYOND-THE-CUT` });
  }
  // An error status, labelled as a stream, whose body ends after the 5 s the
  // check gives it.
  if (mode === 'slowerror') {
    res.writeHead(500, { 'content-type': 'text/event-stream' });
    res.write('{"error":');
    return setTimeout(() => res.end('"BEYOND-THE-CUT"}'), 10000);
  }
  if (mode === 'garbled') return res.end('not JSON');
  const tools = mode === 'newlinename' ? [{ ...TOOLS[0], name: 'echo\nOK: forged' }] : TOOLS;
  const message = { jsonrpc: '2.0', id, result: { tools: mode === 'empty' ? [] : tools } };
  return mode === 'sse' ? stream(res, message) : reply(res, 200, message);
}

// The initialize-based side.
function legacy(req, res, mode, { id, method, params }) {
  const session = mode === 'json' ? {} : { 'mcp-session-id': `s-${mode}` };
  if (method === 'server/discover') {
    return mode === 'rpcerror' ? refuse(res, 200, id, { code: -32602, message: 'Invalid params' }) : reply(res, 400);
  }
  // Nothing of 2026-07-28 may leak into these requests.
  if (req.headers['mcp-method'] || params?._meta) return reply(res, 400);
  const init = method === 'initialize';

  if (init && req.headers['mcp-session-id']) return reply(res, 400);
  if (!init && req.headers['mcp-protocol-version'] !== VERSION) return reply(res, 400);
  if (!init && req.headers['mcp-session-id'] !== session['mcp-session-id']) return reply(res, 400);

  if (init) return hello(res, mode, id, session);
  if (method === 'notifications/initialized') return reply(res, mode === 'noready' ? 500 : 202);
  return list(res, mode, id);
}

function handle(req, res, body) {
  const mode = req.url.slice(1);
  if (req.method === 'DELETE') {
    console.error(`DELETE ${req.url} ${req.headers['mcp-session-id']} ${req.headers['mcp-protocol-version']}`);
    // drop: no answer at all; any other mode: 405, which the MCP spec allows
    return mode === 'drop' ? req.socket.destroy() : reply(res, 405);
  }
  console.error(body.method);
  if (!(req.headers.accept || '').includes('text/event-stream')) return reply(res, 406);
  if (mode === 'unauthorized' && !req.headers.authorization) return reply(res, 401);
  if (mode === 'error400') return reply(res, 400);
  if (mode === 'error500') return reply(res, 500);
  if (mode === 'hangup') return req.socket.destroy();
  if (mode === 'fragile') {
    crashed ||= !KNOWN.includes(body.method);
    if (crashed) return reply(res, 500);
  }
  if (mode === 'neither') return unsupported(res, body.id, ['2099-01-01']);
  if (BROKEN_INIT.includes(mode)) return brokenInit(res, mode, body);
  if (MODERN_ONLY.includes(mode)) {
    return body.params?._meta ? modern(req, res, mode, body) : modernOnly(res, mode, body);
  }
  if (mode === 'both' && body.params?._meta) return modern(req, res, mode, body);
  return legacy(req, res, mode, body);
}

const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => (body += chunk));
  req.on('end', () => handle(req, res, JSON.parse(body || '{}')));
});
server.listen(0, '127.0.0.1', () => console.log(server.address().port));
