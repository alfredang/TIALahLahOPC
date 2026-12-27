// WhatsApp as a linked device, for TIA LahLah OPC. Lines of JSON on standard input and output:
//   app -> {"op":"allow","own":true,"numbers":["6591234567"]}  who may write to the agents; own: the owner, in their chat with themselves
//          {"op":"send","id":1,"to":"6591234567","text":"…"} -> {"id":1} or {"id":1,"problem":"…"}
//          {"op":"typing","to":"…"}   {"op":"logout"}
//   out -> {"event":"qr","qr"} {"event":"open","number"} {"event":"waiting"} {"event":"loggedOut"}
//          {"event":"message","from","self","text"}
// Every other chat on the account is dropped here: the app never sees it.
import { createInterface } from 'node:readline';
import { mkdirSync } from 'node:fs';
import pino from 'pino';
import { DisconnectReason, fetchLatestWaWebVersion, generateMessageIDV2, makeWASocket, normalizeMessageContent, useMultiFileAuthState } from '@whiskeysockets/baileys';

const folder = process.argv[2];
mkdirSync(folder, { recursive: true, mode: 0o700 });
process.umask(0o077);
// The library prints to the console; only our own lines may go to standard output.
const write = process.stdout.write.bind(process.stdout);
console.log = console.info = console.debug = () => {};
const say = (message) => write(JSON.stringify(message) + '\n');
const digits = (id) => (id || '').replace(/[:@].*/, '');
const address = (to) => (to.includes('@') ? to : `${to}@s.whatsapp.net`);

let sock;
let allowed = new Set();
let own = false;
let failures = 0;
let closing = false;
const sent = new Set();
const started = Math.floor(Date.now() / 1000);

function remember(id) {
  sent.add(id);
  if (sent.size > 500) sent.delete(sent.values().next().value);
}

/** Who wrote, or null when it is not for the agents. */
function sender(key) {
  const chat = key.remoteJid || '';
  if (!/@(s\.whatsapp\.net|lid)$/.test(chat)) return null; // no groups, status or channels
  const mine = [digits(sock.user?.id), digits(sock.user?.lid)].filter(Boolean);
  if (key.fromMe) return own && mine.includes(digits(chat)) ? { from: digits(sock.user?.id), self: true } : null;
  // The phone number is on one of the two; the other is WhatsApp's own id for the person.
  const number = [chat, key.remoteJidAlt].find((id) => id?.endsWith('@s.whatsapp.net'));
  return number && allowed.has(digits(number)) ? { from: digits(number), self: false } : null;
}

async function connect() {
  const { state, saveCreds } = await useMultiFileAuthState(folder);
  const latest = await fetchLatestWaWebVersion({}).catch(() => null);
  sock = makeWASocket({
    ...(latest?.isLatest ? { version: latest.version } : {}),
    auth: state,
    logger: pino({ level: 'silent' }),
    browser: ['TIA LahLah OPC', 'Desktop', '1.0'],
    syncFullHistory: false,
    markOnlineOnConnect: false,
    emitOwnEvents: false,
    // Lets WhatsApp finish its retry handshake; without it such messages arrive empty.
    getMessage: async () => ({ conversation: '' }),
  });
  const current = sock;
  sock.ev.on('creds.update', saveCreds);
  sock.ev.on('connection.update', ({ connection, lastDisconnect, qr }) => {
    if (current !== sock || closing) return;
    if (qr) say({ event: 'qr', qr });
    if (connection === 'open') {
      failures = 0;
      say({ event: 'open', number: digits(sock.user?.id) });
    }
    if (connection === 'close') {
      const code = lastDisconnect?.error?.output?.statusCode;
      if (code === DisconnectReason.loggedOut) {
        say({ event: 'loggedOut' });
        process.exit(0);
      }
      say({ event: 'waiting' });
      // 515 is asked for right after pairing.
      const wait = code === DisconnectReason.restartRequired ? 0 : Math.min(60, 2 ** ++failures) * 1000;
      setTimeout(() => connect().catch(stopped), wait);
    }
  });
  sock.ev.on('messages.upsert', ({ messages, type }) => {
    // Messages to yourself arrive as 'append'.
    if (type !== 'notify' && type !== 'append') return;
    for (const message of messages) {
      if (!message.message || sent.has(message.key.id)) continue;
      // Old ones come again after pairing.
      if (Number(message.messageTimestamp || 0) < started - 600) continue;
      const who = sender(message.key);
      if (!who) continue;
      remember(message.key.id);
      const content = normalizeMessageContent(message.message);
      const text = content?.conversation || content?.extendedTextMessage?.text || '';
      if (!text && !(content?.imageMessage || content?.documentMessage || content?.audioMessage || content?.videoMessage)) continue;
      say({ event: 'message', ...who, text });
    }
  });
}

function stopped(error) {
  console.error(error?.message || String(error));
  process.exit(1);
}

async function run(request) {
  switch (request.op) {
    case 'allow':
      own = request.own === true;
      allowed = new Set((request.numbers || []).map(String));
      break;
    case 'typing':
      await sock?.sendPresenceUpdate('composing', address(request.to));
      break;
    case 'send': {
      if (!sock?.user) throw new Error('WhatsApp is not connected.');
      // Known before it goes out, so the agent never answers its own message.
      const messageId = generateMessageIDV2(sock.user.id);
      remember(messageId);
      await sock.sendMessage(address(request.to), { text: request.text }, { messageId });
      say({ id: request.id });
      break;
    }
    case 'logout':
      closing = true;
      await sock?.logout().catch(() => {});
      say({ event: 'loggedOut' });
      process.exit(0);
  }
}

const input = createInterface({ input: process.stdin });
input.on('line', (line) => {
  let request;
  try { request = JSON.parse(line); } catch { return; }
  run(request).catch((error) => { if (request.id) say({ id: request.id, problem: error?.message || 'WhatsApp did not take the message.' }); });
});
input.on('close', () => process.exit(0));
process.on('unhandledRejection', (error) => console.error(error?.message || String(error)));
connect().catch(stopped);
