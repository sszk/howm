import MarkdownIt from 'markdown-it';
import { dateString, parseNotes, reminderList } from './howm.ts';
import { splitUtf8 } from './wire.mjs';

const markdown = new MarkdownIt({ linkify: true, html: false });
const compact = text => text.replace(/[\u0000-\u0008\u000b-\u001f]/g, ' ').trim();

function inline(tokens) {
  return tokens.map((token, index) => {
    if (token.type === 'image') return inline(token.children || []);
    if (token.type === 'hardbreak' || token.type === 'softbreak') return '\n';
    if (token.type === 'text' || token.type === 'code_inline') {
      const previous = tokens[index - 1];
      if (previous?.type === 'link_open' && ['linkify', 'autolink'].includes(previous.markup)) {
        return token.content.replace(/^(?:[a-z]+:\/\/)?([^/?#\s]+).*$/i, '$1');
      }
      return token.content;
    }
    return '';
  }).join('');
}

function markdownRows(lines) {
  const rows = [];
  const lists = [];
  let prefix = '';
  let quote = 0;
  let heading = false;
  let cell = null;
  let tableRow = null;
  let sourceLine = 0;
  function preserveBlanksBefore(end) {
    while (sourceLine < end) {
      if (/^[ \t]*$/.test(lines[sourceLine])) rows.push('N');
      sourceLine++;
    }
  }
  for (const token of markdown.parse(lines.join('\n'), {})) {
    if (token.map) preserveBlanksBefore(token.map[0]);
    switch (token.type) {
      case 'heading_open': heading = true; break;
      case 'heading_close': heading = false; break;
      case 'blockquote_open': quote++; break;
      case 'blockquote_close': quote--; break;
      case 'ordered_list_open': lists.push(Number(token.attrGet('start') || 1)); break;
      case 'bullet_list_open': lists.push(null); break;
      case 'ordered_list_close':
      case 'bullet_list_close': lists.pop(); break;
      case 'list_item_open': {
        const index = lists.length - 1;
        prefix = ' '.repeat(index) + (lists[index] === null ? '• ' : lists[index]++ + '. ');
        break;
      }
      case 'list_item_close': prefix = ''; break;
      case 'tr_open': tableRow = []; break;
      case 'td_open':
      case 'th_open': cell = ''; break;
      case 'td_close':
      case 'th_close': tableRow.push(cell); cell = null; break;
      case 'tr_close': rows.push('N' + tableRow.join(' | ')); break;
      case 'fence':
      case 'code_block':
        token.content.replace(/\n$/, '').split('\n').forEach(line => rows.push('C' + (line.trim() ? line : '')));
        sourceLine = token.map[1];
        break;
      case 'hr': rows.push('S'); break;
      case 'inline': {
        let value = inline(token.children);
        if (cell !== null) {
          cell += compact(value.replaceAll('\n', ' '));
          break;
        }
        const task = /^\[([ xX])\]\s+/.exec(value);
        if (prefix && task) {
          prefix = (task[1] === ' ' ? '☐ ' : '☑ ');
          value = value.slice(task[0].length);
        }
        const style = heading || token.children.some(child => child.type === 'strong_open') ? 'B' : 'N';
        for (const line of value.split('\n')) {
          rows.push(style + (quote ? '› '.repeat(quote) : '') + prefix + compact(line));
          prefix = '';
        }
        break;
      }
    }
  }
  preserveBlanksBefore(lines.length);
  return rows;
}

export function parseFile(path, source, modified) {
  const uri = path.map(encodeURIComponent).join('/');
  const notes = parseNotes(uri, source, modified);
  return notes.map((note, index) => {
    const omitHeading = /^ {0,3}#(?:[ \t]+|$)/.test(note.lines[0]);
    const parsedTitle = compact(inline(markdown.parseInline(note.title, {})[0]?.children || []).replaceAll('\n', ' '));
    const body = note.lines.slice(omitHeading ? 1 : 0);
    // split() leaves an empty element after the file’s final newline.
    if (index === notes.length - 1 && body.at(-1) === '') body.pop();
    const rows = markdownRows(body);
    const reminders = note.reminders.map(reminder => ({
      ...reminder,
      time: / (\d\d:\d\d)\]/.exec(note.lines[reminder.line - note.startLine]
        .slice(reminder.start, reminder.end))?.[1]?.match(/^(?:[01]\d|2[0-3]):[0-5]\d$/)?.[0] || '',
      text: compact(inline(markdown.parseInline(reminder.text, {})[0]?.children || [])),
    }));
    return { title: parsedTitle || path.at(-1), modified, rows, reminders };
  });
}

const order = (a, b) => a < b ? -1 : a > b ? 1 : 0;
const pad = n => String(n).padStart(2, '0');

function* memoRows(notes) {
  for (const [index, note] of notes.entries()) {
    if (index) yield 'S';
    const date = new Date(note.modified);
    yield 'B' + note.title;
    if (note.modified) yield 'M' + dateString(date) + ' ' + pad(date.getHours()) + ':' + pad(date.getMinutes());
    yield* note.rows;
  }
}

function* scheduleRows(schedule) {
  let date;
  for (const {note, r} of schedule) {
    if (date !== r.date) yield 'B' + (date = r.date);
    yield 'N• ' + (r.time ? r.time + '  ' : '') + (r.text || note.title);
  }
}

export function blocks(rows) {
  const result = [];
  let block = '';
  let bytes = 0;
  for (const row of rows) {
    const style = row[0];
    for (const part of splitUtf8(row.slice(1), 200)) {
      const line = style + part + '\n';
      const length = utf8Length(line);
      if (bytes + length > 950) {
        result.push(block);
        block = '';
        bytes = 0;
      }
      block += line;
      bytes += length;
    }
  }
  if (bytes) result.push(block);
  return result;
}

function utf8Length(text) {
  return encodeURIComponent(text).replace(/%[A-Fa-f0-9]{2}/g, 'x').length;
}

export function makePages(manifest, now) {
  const notes = Object.keys(manifest).sort(order).flatMap(key => manifest[key].notes)
    .sort((a, b) => b.modified - a.modified);
  const today = dateString(now);
  const {todos, schedule} = reminderList(notes, today);
  schedule.sort((a, b) => order(a.r.date, b.r.date) || order(a.r.time, b.r.time));
  return [
    blocks(memoRows(notes)),
    blocks(todos.map(({note, r}) => (r.kind === '!' && r.date < today ? 'E• !' : 'N• ') +
      r.date + '  ' + (r.text || note.title))),
    blocks(scheduleRows(schedule)),
  ];
}
