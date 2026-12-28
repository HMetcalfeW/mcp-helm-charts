// Prints every tool of an MCP server over Streamable HTTP, all pages of tools/list, as JSON, so that
// test-hardened-image.sh can compare two images.
// Usage: node print-mcp-tools.js <url>
const url = process.argv[2];
let session;
let version;

async function post(body) {
  const headers = { 'content-type': 'application/json', accept: 'application/json, text/event-stream' };
  if (session) headers['mcp-session-id'] = session;
  if (version) headers['mcp-protocol-version'] = version;
  const res = await fetch(url, {
    method: 'POST',
    headers,
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(120000), // an emulated server is slow to answer
  });
  if (!res.ok) throw new Error(`${body.method}: HTTP ${res.status}`);
  session = res.headers.get('mcp-session-id') || session;
  const text = await res.text();
  if (body.id === undefined) return undefined;
  const stream = (res.headers.get('content-type') || '').includes('text/event-stream');
  const bodies = stream
    ? text.split(/\r?\n\r?\n/).map((event) =>
        event
          .split(/\r?\n/)
          .filter((line) => line.startsWith('data:'))
          .map((line) => line.slice(5).trimStart())
          .join('\n'),
      )
    : [text];
  const message = bodies
    .filter(Boolean)
    .map((data) => JSON.parse(data))
    .find((candidate) => candidate.id === body.id && !candidate.method);
  if (!message?.result) throw new Error(`${body.method}: no result: ${JSON.stringify(message?.error)}`);
  return message.result;
}

async function main() {
  const hello = await post({
    jsonrpc: '2.0',
    id: 1,
    method: 'initialize',
    params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'image-test', version: '1' } },
  });
  version = hello.protocolVersion;
  await post({ jsonrpc: '2.0', method: 'notifications/initialized' });
  const tools = [];
  let cursor;
  let id = 2;
  do {
    const params = cursor ? { cursor } : {};
    const page = await post({ jsonrpc: '2.0', id: id++, method: 'tools/list', params });
    tools.push(...page.tools);
    cursor = page.nextCursor;
  } while (cursor);
  if (tools.length === 0) throw new Error('tools/list: no tools');
  console.log(JSON.stringify(tools, null, 2));
}

main().catch((err) => {
  console.error(`print-mcp-tools: ${url}: ${err.cause?.message || err.message}`);
  process.exitCode = 1;
});
