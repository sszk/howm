// Derived from sszk/vscode-howm src/core.ts (851415b556c2). See LICENSE-howm.
export interface Reminder {
  line: number;
  start: number;
  end: number;
  date: string;
  kind: string;
  days: number;
  text: string;
}
export interface Link {
  line: number;
  start: number;
  end: number;
  target: string;
  declaration: boolean;
}
interface Note {
  id: string;
  uri: string;
  source: { text: string; modified: number };
  startLine: number;
  endLine: number;
  title: string;
  text: string;
  modified: number;
  keywords: string[];
  links: Link[];
  reminders: Reminder[];
  lines: string[];
  active: string[];
}
export function dateString(date = new Date()): string {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}
export function dayNumber(value: string): number {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return NaN;
  const [y, m, d] = value.split("-").map(Number);
  const date = new Date(0);
  date.setUTCFullYear(y, m - 1, d);
  date.setUTCHours(0, 0, 0, 0);
  return date.getUTCFullYear() === y &&
    date.getUTCMonth() === m - 1 &&
    date.getUTCDate() === d
    ? date.getTime() / 86400000
    : NaN;
}
function activeLines(lines: string[]): string[] {
  let fence = "",
    fenceLength = 0;
  return lines.map((line) => {
    const marker = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line);
    if (fence) {
      if (
        marker &&
        marker[1][0] === fence &&
        marker[1].length >= fenceLength &&
        !marker[2].trim()
      )
        fence = "";
      return "";
    }
    if (marker) {
      fence = marker[1][0];
      fenceLength = marker[1].length;
      return "";
    }
    if (/^( {4}|\t)/.test(line)) return "";
    return line.replace(/(`+).*?\1/g, (match) => " ".repeat(match.length));
  });
}
function headingTitle(line: string): string | undefined {
  const heading = /^ {0,3}#(?:[ \t]+|$)(.*)$/.exec(line);
  return heading?.[1].replace(/(?:^|[ \t]+)#+[ \t]*$/, "").trim();
}
export function parseNotes(
  uri: string,
  text: string,
  modified = Date.now(),
): Note[] {
  const source = { text, modified };
  const lines = text.split(/\r?\n/);
  const active = activeLines(lines);
  const offsets = [0];
  for (const match of text.matchAll(/\n/g)) offsets.push(match.index! + 1);
  const starts: number[] = [];
  active.forEach((line, i) => {
    if (line && headingTitle(lines[i]) !== undefined) starts.push(i);
  });
  // Heading-less files remain one note. Otherwise discard the preamble.
  if (!starts.length) starts.push(0);
  return starts.map((startLine, index) => {
    const endLine = starts[index + 1] ?? lines.length;
    const noteLines = lines.slice(startLine, endLine);
    const noteActive = active.slice(startLine, endLine);
    const links: Link[] = [],
      reminders: Reminder[] = [],
      keywords: string[] = [];
    noteActive.forEach((plain, localLine) => {
      const line = noteLines[localLine];
      const absoluteLine = startLine + localLine;
      const link = /^\s*(<<<|>>>)\s+(.+?)\s*$/.exec(plain);
      if (link) {
        links.push({
          line: absoluteLine,
          start: line.indexOf(link[1]),
          end: line.trimEnd().length,
          target: link[2],
          declaration: link[1] === "<<<",
        });
        if (link[1] === "<<<") keywords.push(link[2]);
      }
      const re = /\[(\d{4}-\d{2}-\d{2})(?: \d{2}:\d{2})?\]([@+!~.\-])(\d*)/g;
      for (const m of plain.matchAll(re)) {
        if (!Number.isFinite(dayNumber(m[1]))) continue;
        reminders.push({
          line: absoluteLine,
          start: m.index!,
          end: m.index! + m[0].length,
          date: m[1],
          kind: m[2],
          days: Math.max(
            1,
            Number(m[3]) || (m[2] === "~" ? 30 : m[2] === "-" ? 1 : 7),
          ),
          text: line.slice(m.index! + m[0].length).trim(),
        });
      }
    });
    return {
      id: JSON.stringify([uri, startLine]),
      uri,
      source,
      startLine,
      endLine,
      title:
        headingTitle(noteLines[0]) ||
        decodeURIComponent(uri.split("/").pop() || "Untitled"),
      text: text.slice(offsets[startLine], offsets[endLine] ?? text.length),
      modified,
      keywords: [...new Set(keywords)],
      links,
      reminders,
      lines: noteLines,
      active: noteActive,
    };
  });
}
export function priority(r: Reminder, today = dateString()): number {
  const age = dayNumber(today) - dayNumber(r.date);
  switch (r.kind) {
    case ".":
      return -Infinity;
    case "@":
      return age === 0 ? 1000 : -Infinity;
    case "!":
      return age >= 0
        ? 1000 + age
        : age >= -r.days
          ? 100 + 100 * (1 + age / r.days)
          : -Infinity;
    case "+":
      return age >= 0 ? (100 * age) / r.days : -Infinity;
    case "-":
      return age >= 0 ? 100 - (age * 100) / r.days : -Infinity;
    case "~":
      return age >= 0
        ? 50 + 50 * Math.cos((age * 2 * Math.PI) / r.days)
        : -Infinity;
    default:
      return -Infinity;
  }
}
export function reminderList(notes: Note[], today = dateString()) {
  const day = dayNumber(today);
  const all = notes.flatMap((note) =>
    note.reminders.map((r) => ({ note, r, score: priority(r, today) })),
  );
  const unfinished = all.filter((x) => x.r.kind !== ".");
  const todos = unfinished
    .filter((x) => x.r.kind !== "@" && Number.isFinite(x.score))
    .sort((a, b) => b.score - a.score);
  const todoEntries = new Set(todos);
  const schedule = unfinished
    .filter(
      (x) =>
        (x.r.kind === "@" || x.r.kind === "!") &&
        dayNumber(x.r.date) >= day &&
        !todoEntries.has(x),
    )
    .sort((a, b) => a.r.date.localeCompare(b.r.date));
  return { schedule, todos };
}

