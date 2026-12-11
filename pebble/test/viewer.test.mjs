import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import { build } from 'esbuild';
import { makePages, parseFile } from '../phone/pages.mjs';
import { splitUtf8 } from '../phone/wire.mjs';

const today = new Date(2026, 10, 27, 12);

test('renders Markdown and applies upstream Howm reminder rules', () => {
  const source = [
    '# 日本語 **Memo**',
    '- [x] Complete',
    '- [Link label](https://example.com/private)',
    '![写真](https://images.test/private)',
    '<https://example.net/private>',
    '| 名前 | 値 |', '| --- | --- |', '| A | B |',
    '~~~', '[2026-11-27]@ ignored code', '~~~',
    '[2026-11-26]! overdue',
    '[2026-11-26]+ ordinary',
    '[2026-11-29]+ not started',
    '[2026-11-24]. done',
    '[2026-11-26]@ past',
    '[2026-11-27 15:00]@ afternoon',
    '[2026-11-27 09:15]@ morning',
    '[2026-12-25]! deadline',
    '# Another note',
    'Details',
  ].join('\n');
  const notes = parseFile(['2026', '11', 'name%.md'], source, +today);
  assert.equal(notes.length, 2);
  const [memo, todo, schedule] = makePages({ entry: { notes } }, today).map(page => page.join(''));
  assert.match(memo, /B日本語 Memo.*☑ Complete/s);
  assert.match(memo, /Link label.*写真.*example\.net.*A \| B/s);
  assert.doesNotMatch(memo, /https:|private/);
  assert.match(todo, /^E• !2026-11-26  overdue\nN• 2026-11-26  ordinary\n$/);
  assert.equal(schedule,
    'B2026-11-27\nN• 09:15  morning\nN• 15:00  afternoon\nB2026-12-25\nN• deadline\n');
});

test('preserves each memo blank line through Markdown parsing and transfer', () => {
  const source = ['# Memo', '', 'one', 'two', '', '  ', '- first', '', '- second',
    '', '~~~', 'code', '', 'more', '~~~', '', '# Next', 'end', ''].join('\r\n');
  const notes = parseFile(['notes.md'], source, 0);
  const [memo] = makePages({ file: { notes } }, today);
  assert.equal(memo.join(''), ['BMemo', 'N', 'None', 'Ntwo', 'N', 'N', 'N• first',
    'N', 'N• second', 'N', 'Ccode', 'C', 'Cmore', 'N', 'S', 'BNext', 'Nend', ''].join('\n'));
});

test('keeps large archives and UTF-8 rows within the watch allocation', () => {
  const corpus = {};
  for (let index = 0; index < 3000; index++) {
    corpus['file' + index] = {
      notes: parseFile([index + '.md'], '# Memo ' + index + '\n' + '日本語🙂'.repeat(100), index),
    };
  }
  const [memos] = makePages(corpus, today);
  assert.match(memos[0], /^BMemo 2999\n/);
  assert.match(memos.slice(-3).join(''), /BMemo 0\n/);
  for (const block of memos) {
    assert(Buffer.byteLength(block) <= 950);
    const packets = [...splitUtf8(block, 112)];
    assert(packets.length <= 12);
    assert.equal(packets.join(''), block);
    for (const packet of packets) {
      assert(Buffer.byteLength(packet) <= 112);
      assert.equal(Buffer.from(packet).toString('utf8'), packet);
    }
    assert(block.split('\n').every(row => Buffer.byteLength(row) <= 201));
  }
});

const bundle = async entry => (await build({ entryPoints: [entry], bundle: true, write: false,
  format: 'iife', platform: 'neutral', mainFields: ['module', 'main'],
})).outputFiles[0].text;

test('runs the bundled plugin and PKJS with a recursive folder grant and revokes cache access', async () => {
  const [plugin, pkjs] = await Promise.all([bundle('phone/plugin.js'), bundle('phone/pkjs.mjs')]);
  const backing = new Map();
  const localStorage = {
    getItem: key => backing.get(key) ?? null,
    setItem: (key, value) => backing.set(key, value),
    removeItem: key => backing.delete(key),
  };
  backing.set('howm.textSize', '2'); // The old one-size preference migrates to each page.
  let reads = 0;
  let time = +today;
  let granted = true;
  let broken = false;
  let retries = 0;
  class Clock extends Date {
    constructor(...args) { super(...(args.length ? args : [time])); }
    static now() { return time; }
  }
  const file = (bytes, modified) => ({
    kind: 'file',
    async getFile() {
      if (broken) throw new Error('Unavailable');
      return {
        size: bytes.length, lastModified: modified,
        async arrayBuffer() {
          reads++;
          time += 10000;
          return Uint8Array.from(bytes).buffer;
        },
      };
    },
  });
  const directory = children => ({
    kind: 'directory',
    queryPermission: async () => granted ? 'granted' : 'denied',
    async *entries() { yield* children; },
  });
  const nestedFiles = [
    ['other.MD', file(Buffer.from('# Next'), +today - 2000)],
    ['日本語.md', file(Buffer.from('# TEST 日本語\n' + '本文🙂'.repeat(90)), +today)],
    ['invalid.md', file(Buffer.from([0xc3, 0x28]), +today)],
  ];
  const folder = directory([
    ['.hidden.md', file(Buffer.from('# Hidden'), +today)],
    ['plain.txt', file(Buffer.from('# Ignored'), +today)],
    ['nested', directory(nestedFiles)],
  ]);
  const grants = [{ id: 'chosen', kind: 'directory', name: 'Howm', mode: 'read' }];
  let config;
  let action;
  function loadPlugin() {
    vm.runInNewContext(plugin, { localStorage, Date: Clock, Pebble: {
      registerConfigHandler: handler => { config = handler; },
      registerActionHandler: handler => { action = handler; },
      fileSystem: {
        grants: async () => granted ? grants : [],
        async getHandle(id) {
          assert.equal(id, 'chosen');
          if (!granted) throw Object.assign(new Error(), { name: 'NotAllowedError' });
          return folder;
        },
      },
    } });
  }
  loadPlugin();
  const configure = message => new Promise(resolve => config(message, resolve));
  const invoke = args => new Promise(resolve => action({ action: 'refresh_howm', args }, {
    ok: reply => resolve({ok: true, ...reply}),
    error: code => resolve({ok: false, code}),
  }));
  assert.equal((await configure({type: 'getStartupPage'})).page, 0);
  for (const page of [0, 1, 2]) {
    assert.equal((await configure({type: 'setStartupPage', page})).ok, true);
    loadPlugin();
    assert.equal((await configure({type: 'getStartupPage'})).page, page);
  }
  assert.equal((await configure({type: 'setStartupPage', page: 3})).ok, false);
  assert.equal((await invoke({ ticket: 'external' })).ok, false);
  assert.deepEqual(Array.from((await configure({type: 'getTextSizes'})).sizes), [2, 2, 2]);
  assert.equal((await configure({type: 'setTextSize', page: 1, size: 0})).ok, true);
  assert.equal((await configure({type: 'setTextSize', page: 3, size: 1})).ok, false);
  assert.equal((await configure({type: 'setTextSize', page: 2, size: 9})).ok, false);
  loadPlugin();
  assert.deepEqual(Array.from((await configure({type: 'getTextSizes'})).sizes), [2, 0, 2]);
  assert.equal((await configure({type: 'set', id: 'chosen'})).ok, true);
  const listeners = new Map();
  const packets = [];
  let complete;
  vm.runInNewContext(pkjs, { localStorage, Date: Clock, setTimeout: queueMicrotask, Pebble: {
    addEventListener: (name, handler) => listeners.set(name, handler),
    invokeAction: async request => {
      loadPlugin();
      const response = await invoke(request.args);
      assert.doesNotMatch(JSON.stringify(response), /TEST|日本語/);
      return response;
    },
    sendAppMessage(message, success, failure) {
      if (message.Payload && !retries++) return failure(new Error('Retry'));
      packets.push(message);
      success();
      if (message.Packet + 1 === message.Count) complete();
    },
  } });
  listeners.get('ready')();
  assert.equal(packets.at(-1).Hello, 1);
  assert.equal(packets.at(-1).StartupPage, 2);
  assert.equal(packets.at(-1).TextSizeMemo, 2);
  assert.equal(packets.at(-1).TextSizeTodo, 0);
  assert.equal(packets.at(-1).TextSizeSchedule, 2);
  async function request(id, refresh, page = 0) {
    packets.length = 0;
    await new Promise(resolve => {
      complete = resolve;
      listeners.get('appmessage')({payload: {Request: id, Page: page, Block: 0, Refresh: refresh}});
    });
    return packets.slice();
  }
  const initial = await request(1, true);
  assert(initial.some(packet => packet.Status === 12));
  assert.equal(initial.at(-1).Status, 7);
  assert.equal(initial.at(-1).StartupPage, 2);
  assert.equal((await configure({type: 'setStartupPage', page: 1})).ok, true);
  const startupUpdate = await new Promise(respond => listeners.get('configmessage')({
    data: {type: 'startupPageChanged'}, respond,
  }));
  assert.equal(startupUpdate.ok, true);
  assert.equal(packets.at(-1).StartupPage, 1);
  assert.equal(initial.at(-1).TextSizeMemo, 2);
  assert.match(initial.map(packet => packet.Payload || '').join(''), /BTEST 日本語\n/);
  assert.equal(reads, 3);
  assert(retries > 1);
  assert.equal((await configure({type: 'setTextSize', page: 0, size: 0})).ok, true);
  const pushed = await new Promise(respond => listeners.get('configmessage')({
    data: {type: 'textSizesChanged'}, respond,
  }));
  assert.equal(pushed.ok, true);
  assert.equal(packets.at(-1).TextSizeMemo, 0);
  assert.equal(packets.at(-1).TextSizeTodo, 0);
  assert.equal(packets.at(-1).TextSizeSchedule, 2);
  assert.equal(reads, 3);
  await request(2, true);
  assert.equal(reads, 4); // Only the malformed file needs to be read again.
  assert.equal((await request(20, false, 1)).at(-1).Payload, '');
  nestedFiles.push(['deadline.md', file(Buffer.from('[2026-11-30]! 注文(55%割引)'), time)]);
  time += 300000;
  const todo = await request(21, false, 1);
  assert.equal(todo.map(packet => packet.Payload || '').join(''), 'N• 2026-11-30  注文(55%割引)\n');
  broken = true;
  assert.equal((await request(3, true)).at(-1).Status, 6);
  broken = false;
  granted = false;
  const revoked = await request(4, false);
  assert.equal(revoked.at(-1).Status, 2);
  assert.equal(revoked.at(-1).Payload, '');
  assert.equal(backing.has('howm.cache'), false);
  assert.equal((await configure({type: 'clear'})).ok, true);
  assert.equal(backing.has('howm.folder'), false);
  assert.deepEqual(Array.from((await configure({type: 'getTextSizes'})).sizes), [0, 0, 2]);
  assert.equal((await request(5, false)).at(-1).Status, 1);
});
