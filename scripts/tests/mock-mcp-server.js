// A mock MCP endpoint for test-mcp-server-helm-test.sh. It prints its port on
// stdout, and the URL path picks how it behaves, such as /json or /cut. Every
// mode but json opens a session. Each DELETE is logged on stderr and refused.
const http = require('node:http');

// Not the version the client asks for, so the test proves the client echoes it.
const VERSION = '2025-03-26';
const TOOLS = [{ name: 'echo', inputSchema: { type: 'object' } }];

function reply(res, status, message, headers = {}) {
  res.writeHead(status, { 'content-type': 'application/json', ...headers });
  res.end(message && JSON.stringify(message));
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

function handle(req, res, { id, method }) {
  const mode = req.url.slice(1);
  const session = mode === 'json' ? {} : { 'mcp-session-id': `s-${mode}` };
  if (req.method === 'DELETE') {
    console.error(`DELETE ${req.url} ${req.headers['mcp-session-id']} ${req.headers['mcp-protocol-version']}`);
    // drop: no answer at all; any other mode: 405, which the MCP spec allows
    return mode === 'drop' ? req.socket.destroy() : reply(res, 405);
  }
  const init = method === 'initialize';
  const send = mode === 'sse' ? stream : (r, message, headers) => reply(r, 200, message, headers);

  if (!(req.headers.accept || '').includes('text/event-stream')) return reply(res, 406);
  if (mode === 'unauthorized' && !req.headers.authorization) return reply(res, 401);
  if (mode === 'error500') return reply(res, 500);
  if (!init && req.headers['mcp-protocol-version'] !== VERSION) return reply(res, 400);
  if (!init && req.headers['mcp-session-id'] !== session['mcp-session-id']) return reply(res, 400);

  if (init) {
    if (mode === 'rpcerror') return reply(res, 200, { jsonrpc: '2.0', id, error: { code: -32603, message: 'boom' } });
    if (mode === 'cut') {
      res.writeHead(200, { 'content-type': 'text/event-stream', ...session });
      return res.end(': nothing\n\n');
    }
    const result = { protocolVersion: VERSION, capabilities: {}, serverInfo: { name: 'mock', version: '1' } };
    return send(res, { jsonrpc: '2.0', id, result }, session);
  }
  if (method === 'notifications/initialized') return reply(res, mode === 'noready' ? 500 : 202);
  if (mode === 'nolist') return reply(res, 500);
  return send(res, { jsonrpc: '2.0', id, result: { tools: mode === 'empty' ? [] : TOOLS } });
}

const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => (body += chunk));
  req.on('end', () => handle(req, res, JSON.parse(body || '{}')));
});
server.listen(0, '127.0.0.1', () => console.log(server.address().port));
