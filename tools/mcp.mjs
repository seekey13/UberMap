// A client for VanaCore's MCP server, which runs inside the game (http://127.0.0.1:47800/mcp with [mcp] enabled=1 in
// vanacore.ini, or /vana > Client > AI MCP). Shared by the tools here that drive a live game: guides.mjs, homepoints.mjs.

export const sleep = (s) => new Promise((r) => setTimeout(r, s * 1000));
export const now = () => Date.now() / 1000;

// An empty Lua table comes back as {} rather than [].
export const list = (v) => (Array.isArray(v) ? v : Object.values(v || {}));

// Lua that prints 'expr' as JSON between @@ marks, for lua() to read back.
export const ret = (expr) => `print('@@' .. vana.json.encode(${expr}, true) .. '@@') return true`;

// 'name' is the client's, for the MCP's log; 'prefix' is Lua put before every lua() call, such as a local naming the
// module the tool keeps in the MCP's Lua state.
export function mcp({ port, name, prefix = '' }) {
  const url = `http://127.0.0.1:${port}/mcp`;
  let session = null;
  let nextId = 1;

  async function post(body) {
    const headers = { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream', Connection: 'close' };
    if (session) headers['Mcp-Session-Id'] = session;
    const res = await fetch(url, { method: 'POST', headers, body: JSON.stringify(body) });
    session = res.headers.get('mcp-session-id') || session;
    const text = await res.text();
    if (!res.ok) throw new Error(`the MCP answered HTTP ${res.status}: ${text.slice(0, 200)}`);
    if (!text) return null;
    if ((res.headers.get('content-type') || '').includes('text/event-stream')) {
      let last = null;
      for (const line of text.split('\n')) if (line.startsWith('data:')) last = JSON.parse(line.slice(5));
      return last;
    }
    return JSON.parse(text);
  }

  async function tool(tname, args) {
    const out = await post({ jsonrpc: '2.0', id: nextId++, method: 'tools/call', params: { name: tname, arguments: args } });
    if (out?.error) throw new Error(`${tname}: ${out.error.message}`);
    const text = (out?.result?.content || []).map((c) => c.text || '').join('\n');
    if (out?.result?.isError) throw new Error(`${tname}: ${text}`);
    return text;
  }

  // 'hello' is what the game's chat log says connected.
  async function connect(hello) {
    try {
      await post({ jsonrpc: '2.0', id: nextId++, method: 'initialize', params: {
        protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name, version: '1.0' } } });
    } catch (e) {
      throw new Error(`no VanaCore MCP at ${url} (${e.cause?.code || e.message}): is the game up with the MCP on?`);
    }
    await post({ jsonrpc: '2.0', method: 'notifications/initialized' });
    await tool('hello', { name: hello });
  }

  // Lua in the MCP's own state; what it prints between @@ marks (see ret) comes back as JSON.
  async function lua(code) {
    const text = await tool('lua', { code: `${prefix} ${code}` });
    const m = text.match(/@@([\s\S]*)@@/);
    if (!m) throw new Error(`the game answered:\n${text}`);
    return JSON.parse(m[1]);
  }

  // A chat line, as typed: a /command, or a GM's !command.
  const command = (line, waitMs = 300) => tool('run_command', { command: line, wait_ms: waitMs });

  return { url, tool, connect, lua, command };
}
