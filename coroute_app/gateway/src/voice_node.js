'use strict';
/**
 * v3.57.9 voice node (cluster placement "Intercom (voice)", docs/CLUSTER_PLACEMENT.md): the /voice edge on its OWN
 * machine, so group talk audio never loads the live node. Runs standalone (systemd deploy/cluster/coroute-voice.service):
 *
 *   VOICE_LINK_URLS=ws://10.77.0.1:3011/voice-link[,ws://<twin>:3011/voice-link]   the live node(s), tried in order
 *   VOICE_LINK_SECRET=...   (same value as on the live node; secret)   JWT_SECRET=...  (verifies the apps' voice tickets)
 *   VOICE_RELAY_HOST=<this node's private / WireGuard address>  VOICE_RELAY_PORT=3010   NODE_NAME=vm4
 *
 * The live node runs VOICE_RELAY_MODE=remote and stays the authority (floor, membership, policy). This process holds
 * only voice sockets: no database, no rooms, no SOS. When the link is down every voice socket is closed and
 * /voice/health answers 503, so Caddy stops sending /voice here and the apps fall back to talk over /ws.
 */
process.env.ORACLE_SODA_URL = process.env.ORACLE_SODA_URL || 'memory'; // config.js needs these; never used here
process.env.ORACLE_USER = process.env.ORACLE_USER || 'unused';
process.env.ORACLE_PASSWORD = process.env.ORACLE_PASSWORD || 'unused';
const http = require('http');
const v8 = require('v8');
const { WebSocket } = require('ws');
const config = require('./config');
const { VoiceEdge, voiceLinkToken } = require('./voice_relay');

const port = Number(process.env.VOICE_RELAY_PORT) || 3010;
const host = process.env.VOICE_RELAY_HOST || '127.0.0.1';
const urls = String(process.env.VOICE_LINK_URLS || '').split(',').map((s) => s.trim()).filter((s) => /^wss?:\/\//.test(s));
const nodeName = (process.env.NODE_NAME || require('os').hostname()).slice(0, 32);
const log = console;
if (!urls.length) { log.error('VOICE_LINK_URLS is not set (ws://<live-node>:3011/voice-link)'); process.exit(2); }

let link = null;
let linkUp = false;
const server = http.createServer((req, res) => {
  if (req.method === 'GET' && (req.url === '/voice/health' || req.url === '/health')) {
    res.writeHead(linkUp ? 200 : 503, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify({ ok: linkUp, node: nodeName, sockets: edge.socks.size, streams: edge.streams.size }));
    return;
  }
  res.writeHead(404);
  res.end();
});
const edge = new VoiceEdge({ server, secret: config.jwtSecret, logger: log,
  link: { send: (m) => { try { if (link && link.readyState === 1) link.send(v8.serialize(m)); } catch { /* reconnecting */ } } } });

/** Link lost: nothing here may decide alone; close the voice sockets so the apps use /ws until the link is back. */
function dropAll() {
  for (const ws of [...edge.socks.values()]) { try { ws.close(1012, 'voice node relinking'); } catch { /* gone */ } }
}

let attempt = 0;
function connect() {
  const url = urls[attempt % urls.length];
  attempt++;
  const ws = new WebSocket(url, { headers: { 'x-voice-link': voiceLinkToken(), 'x-voice-node': nodeName }, maxPayload: 256 * 1024, handshakeTimeout: 8000 });
  ws.on('open', () => {
    link = ws; linkUp = true; attempt = 0;
    log.info(`[voice-node] linked to ${url}`);
    ws.send(v8.serialize({ t: 'ready', port }));
  });
  ws.on('message', (data) => {
    let m;
    try { m = v8.deserialize(Buffer.isBuffer(data) ? data : Buffer.from(data)); } catch { return; }
    try { edge.onLink(m); } catch { /* one bad message never kills the node */ }
  });
  const retry = () => {
    if (link === ws) { link = null; linkUp = false; dropAll(); }
    const wait = Math.min(30000, 1000 * 2 ** Math.min(attempt, 5));
    setTimeout(connect, wait).unref();
  };
  ws.on('close', retry);
  ws.on('error', () => { /* close follows */ });
}

server.listen(port, host, () => { log.info(`[voice-node] ${nodeName} serving /voice on ${host}:${port}`); connect(); });
const stop = () => { try { edge.close(); server.close(); if (link) link.close(); } catch { /* exiting */ } process.exit(0); };
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
