import { files, readUtf8 } from './files.mjs';
import { parseFile, makePages } from './pages.mjs';
import { readTextSizes, writeTextSize, readStartupPage, writeStartupPage } from './settings.mjs';

const FOLDER = 'howm.folder';
const TICKET = 'howm.ticket';
const CACHE = 'howm.cache';
const STAGING = 'howm.staging';
const REVISION = 'howm.revision';
const ROW_FORMAT = 2;
const DAY = 'howm.day';

function invalidate() {
  invalidateFiles();
  localStorage.removeItem(TICKET);
  localStorage.removeItem(DAY);
  localStorage.setItem(REVISION, String(Number(localStorage.getItem(REVISION)) + 1));
}

function accessError(error) {
  if (error.name === 'NotAllowedError' || error.code === 'PERMISSION_DENIED') return 2;
  if (error.name === 'NotFoundError' || error.code === 'NOT_FOUND') return 3;
  return 4;
}

async function configure(message) {
  if (message.type === 'getTextSizes') return { sizes: readTextSizes() };
  if (message.type === 'setTextSize') return { ok: writeTextSize(message.page, message.size) };
  if (message.type === 'getStartupPage') return { page: readStartupPage() };
  if (message.type === 'setStartupPage') return { ok: writeStartupPage(message.page) };
  const previous = localStorage.getItem(FOLDER);
  if (message.type === 'status') {
    const grants = await Pebble.fileSystem.grants();
    return { configured: Boolean(previous), name: grants.find(grant => grant.id === previous)?.name };
  }
  if (!['set', 'clear'].includes(message.type)) return { ok: false };
  const next = message.type === 'set' ? message.id : null;
  if (next) {
    const grants = await Pebble.fileSystem.grants();
    if (!grants.some(grant => grant.id === next && grant.kind === 'directory' &&
        grant.mode === 'read')) return { ok: false };
  }
  if (next) localStorage.setItem(FOLDER, next);
  else localStorage.removeItem(FOLDER);
  invalidate();
  return { ok: true };
}

async function scan(folder, previous, now, staging) {
  const work = staging || { rowFormat: ROW_FORMAT, manifest: {}, after: [], errors: 0, invalid: 0 };
  const keepDirectory = path => {
    work.errors++;
    const prefix = JSON.stringify(path).slice(0, -1) + ',';
    for (const [key, old] of Object.entries(previous?.manifest || {})) {
      if (key.startsWith(prefix)) work.manifest[key] = old;
    }
  };
  for await (const [path, handle] of files(folder, keepDirectory, work.after)) {
    if (Date.now() - now.getTime() >= 9000) return { status: 12, staging: work };
    const key = JSON.stringify(path);
    const old = previous?.manifest[key];
    work.after = path;
    try {
      const file = await handle.getFile();
      if (file.size > 1024 * 1024) {
        work.invalid++;
        if (old) work.manifest[key] = old;
        continue;
      }
      if (old?.rowFormat === ROW_FORMAT && file.lastModified > 0 && old.modified === file.lastModified && old.size === file.size) {
        work.manifest[key] = old;
        continue;
      }
      const source = await readUtf8(file);
      if (source.includes('\0')) throw new URIError('Invalid text');
      const modified = Number(file.lastModified) || 0;
      work.manifest[key] = { rowFormat: ROW_FORMAT, modified, size: file.size, notes: parseFile(path, source, modified) };
    } catch (error) {
      if (accessError(error) === 2) throw error;
      if (error instanceof URIError) work.invalid++;
      else work.errors++;
      if (old) work.manifest[key] = old;
    }
  }
  const { manifest, errors, invalid } = work;
  if ((errors || invalid) && !Object.keys(manifest).length) return { status: errors ? 4 : 5 };
  return {
    status: errors ? 6 : invalid ? 7 : 0,
    cache: {
      rowFormat: ROW_FORMAT,
      manifest,
      stamp: Math.floor(now.getTime() / 1000),
      pages: makePages(manifest, now),
    },
  };
}

async function refresh(args) {
  const authorized = () => localStorage.getItem(TICKET) === args.ticket;
  if (!authorized()) return 4;
  const id = localStorage.getItem(FOLDER);
  if (!id) return 1;
  const revision = localStorage.getItem(REVISION);
  const now = new Date();
  const day = now.toDateString();
  try {
    const folder = await Pebble.fileSystem.getHandle(id);
    if (!folder || folder.kind !== 'directory') {
      if (authorized()) invalidateFiles();
      return 2;
    }
    // entries() and the other native operations distinguish revoked grants from missing paths.
    if (await folder.queryPermission() !== 'granted') {
      await folder.entries().next();
      if (authorized()) invalidateFiles();
      return 2;
    }
    const previous = JSON.parse(localStorage.getItem(CACHE) || 'null');
    const saved = args.refresh ? null : JSON.parse(localStorage.getItem(STAGING) || 'null');
    const staging = saved?.rowFormat === ROW_FORMAT ? saved : null;
    if (!args.refresh && !staging && previous?.rowFormat === ROW_FORMAT && localStorage.getItem(DAY) === day &&
        now.getTime() - previous.stamp * 1000 < 300000) {
      return previous.status;
    }
    const result = await scan(folder, previous, now, staging);
    const stillAllowed = await folder.queryPermission() === 'granted';
    if (!authorized() || revision !== localStorage.getItem(REVISION) ||
        id !== localStorage.getItem(FOLDER)) return 4;
    if (!stillAllowed) {
      invalidateFiles();
      return 2;
    }
    if (result.staging) {
      localStorage.setItem(STAGING, JSON.stringify(result.staging));
      return result.status;
    }
    localStorage.removeItem(STAGING);
    if (result.cache) {
      localStorage.setItem(CACHE, JSON.stringify({ ...result.cache, status: result.status }));
      localStorage.setItem(DAY, day);
    }
    return result.status;
  } catch (error) {
    const status = accessError(error);
    if ((status === 2 || status === 3) && authorized()) invalidateFiles();
    return status;
  }
}

function invalidateFiles() {
  localStorage.removeItem(CACHE);
  localStorage.removeItem(STAGING);
}

Pebble.registerConfigHandler((message, respond) => {
  configure(message).then(respond, () => respond({ ok: false, configured: false }));
});

Pebble.registerActionHandler(async (request, respond) => {
  if (request.action !== 'refresh_howm' || !request.args?.ticket ||
      request.args.ticket !== localStorage.getItem(TICKET)) {
    return respond.error('INVALID_REQUEST');
  }
  // Action responses are discoverable by other apps. Return a status code only.
  respond.ok({ text: String(await refresh(request.args)) });
});
