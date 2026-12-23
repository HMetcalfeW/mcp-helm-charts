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
const MODERN_ONLY = ['modern', 'modernsse', 'modernempty', 'modernnotools', 'moderncut'];

function reply(res, status, message, headers = {}) {
  res.writeHead(status, { 'content-type': 'application/json', ...headers });
  res.end(message && JSON.stringify(message));
}

function refuse(res, status, id, error, headers) {
  reply(res, status, { jsonrpc: '2.0', id, error }, headers);
}

function unsupported(res, id, supported) {
  refuse(res, 400, id, { code: -32022, message: 'Unsupported protocol version', data: { supported } });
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
    typeof meta['io.modelcontextprotocol/clientCapabilities'] !== 'object'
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

// How a server without 2026-07-28 turns server/discover down.
function refuseProbe(req, res, mode, id) {
  const invalid = { code: -32602, message: 'Invalid request parameters' };
  switch (mode) {
    case 'refuse400':
      return refuse(res, 400, null, { code: -32000, message: 'Bad Request: Server not initialized' });
    case 'refuse200':
      return refuse(res, 200, id, invalid);
    case 'refusesession':
      return refuse(res, 400, null, { code: -32600, message: 'Bad Request: Missing session ID' }, { 'mcp-session-id': 's-probe' });
    case 'anything':
      return reply(res, 200, { jsonrpc: '2.0', id, result: {} });
    case 'html':
      res.writeHead(200, { 'content-type': 'text/html' });
      return res.end('<!doctype html>');
    case 'hangup':
      return req.socket.destroy();
    default:
      return reply(res, 400);
  }
}

// The initialize-based side.
function legacy(req, res, mode, { id, method, params }) {
  const session = mode === 'json' ? {} : { 'mcp-session-id': `s-${mode}` };
  if (method === 'server/discover') return refuseProbe(req, res, mode, id);
  // Nothing of 2026-07-28 may leak into these requests.
  if (req.headers['mcp-method'] || params?._meta) return reply(res, 400);
  const init = method === 'initialize';
  const send = mode === 'sse' ? stream : (r, message, headers) => reply(r, 200, message, headers);

  if (init && req.headers['mcp-session-id']) return reply(res, 400);
  if (!init && req.headers['mcp-protocol-version'] !== VERSION) return reply(res, 400);
  if (!init && req.headers['mcp-session-id'] !== session['mcp-session-id']) return reply(res, 400);

  if (init) {
    if (mode === 'latecheck') return reply(res, 401);
    if (mode === 'rpcerror') return refuse(res, 200, id, { code: -32603, message: 'boom' });
    if (mode === 'cut') return cut(res, session);
    const result = { protocolVersion: VERSION, capabilities: {}, serverInfo: { name: 'mock', version: '1' } };
    return send(res, { jsonrpc: '2.0', id, result }, session);
  }
  if (method === 'notifications/initialized') return reply(res, mode === 'noready' ? 500 : 202);
  if (mode === 'nolist') return reply(res, 500);
  if (mode === 'longerror') {
    return refuse(res, 500, id, { code: -32603, message: `${'x'.repeat(200)}BEYOND-THE-CUT` });
  }
  if (mode === 'garbled') return res.end('not JSON');
  return send(res, { jsonrpc: '2.0', id, result: { tools: mode === 'empty' ? [] : TOOLS } });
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
  if (mode === 'error500') return reply(res, 500);
  if (mode === 'neither') return unsupported(res, body.id, ['2099-01-01']);
  if (MODERN_ONLY.includes(mode)) {
    return body.params?._meta ? modern(req, res, mode, body) : unsupported(res, body.id, [MODERN]);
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
