import { splitUtf8 } from './wire.mjs';
import { readTextSizes, readStartupPage } from './settings.mjs';

const UUID = 'ea7456a1-9950-4e81-9a25-0c80505644b3';
let queued;
let active;
let reset = false;

function send(message, retries = 2) {
  return new Promise((resolve, reject) => {
    Pebble.sendAppMessage(message, resolve, reject);
  }).catch(error => {
    if (!retries) throw error;
    return new Promise(resolve => setTimeout(resolve, 250))
      .then(() => send(message, retries - 1));
  });
}

async function serve(request) {
  const revision = localStorage.getItem('howm.revision');
  let status = 4;
  let cache;
  const stale = () => queued || reset || revision !== localStorage.getItem('howm.revision');
  try {
    const ticket = Date.now().toString(36) + Math.random().toString(36).slice(2);
    localStorage.setItem('howm.ticket', ticket);
    let force = Boolean(request.Refresh);
    do {
      const reply = await Pebble.invokeAction({
        plugin: UUID,
        action: 'refresh_howm',
        args: { ticket, refresh: force },
      });
      if (stale()) return;
      status = reply.ok && /^(?:[0-8]|12)$/.test(reply.text) ? Number(reply.text) : 4;
      force = false;
      if (status === 12) await send({ Request: request.Request, Status: 12 });
    } while (status === 12 && !stale());
    if (![1, 2, 3].includes(status)) {
      cache = JSON.parse(localStorage.getItem('howm.cache') || 'null');
      if (cache && status >= 4 && status <= 5) status += 5;
    }
  } catch (_) {
    // The watch retains its last received block if the companion fails.
  }
  if (stale()) return;
  const pages = cache?.pages[request.Page] || [];
  const block = Math.min(request.Block, Math.max(0, pages.length - 1));
  const chunks = [...splitUtf8(pages[block] || '', 112)];
  for (let index = 0; index < chunks.length; index++) {
    if (stale()) return;
    await send({
      Request: request.Request,
      Page: request.Page,
      Block: block,
      Packet: index,
      Count: chunks.length,
      Total: pages.length,
      Payload: chunks[index],
      Status: status,
      Stamp: cache?.stamp || 0,
      ...textSizeMessage(),
      StartupPage: readStartupPage(),
    });
  }
}

async function drain() {
  if (active) return;
  active = true;
  try {
    while (reset || queued) {
      if (reset) {
        reset = false;
        await send({ Reset: 1 }).catch(() => {});
        continue;
      }
      const next = queued;
      queued = null;
      await serve(next).catch(() => {});
    }
  } finally {
    active = false;
  }
}

Pebble.addEventListener('ready', () => send({
  Hello: 1, ...textSizeMessage(), StartupPage: readStartupPage(),
}).catch(() => {}));
Pebble.addEventListener('appmessage', event => {
  const request = event.payload;
  if (!Number.isInteger(request?.Request) || ![0, 1, 2].includes(request.Page) ||
      !Number.isInteger(request.Block) || request.Block < 0) return;
  queued = request;
  drain();
});
Pebble.addEventListener('configmessage', event => {
  if (event.data?.type === 'reset') {
    reset = true;
    queued = null;
    drain();
  }
  if (['textSizesChanged', 'startupPageChanged'].includes(event.data?.type)) {
    const update = event.data.type === 'textSizesChanged'
      ? textSizeMessage() : { StartupPage: readStartupPage() };
    send(update).then(() => event.respond({ ok: true }),
      () => event.respond({ ok: false }));
    return;
  }
  event.respond({ ok: true });
});

function textSizeMessage() {
  const sizes = readTextSizes();
  return { TextSizeMemo: sizes[0], TextSizeTodo: sizes[1], TextSizeSchedule: sizes[2] };
}
