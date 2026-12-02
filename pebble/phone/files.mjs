export function comparePaths(left, right) {
  for (let i = 0; i < Math.min(left.length, right.length); i++) {
    if (left[i] !== right[i]) return left[i] < right[i] ? -1 : 1;
  }
  return left.length - right.length;
}

export async function* files(directory, onError, after = [], path = []) {
  try {
    const children = [];
    for await (const [name, entry] of directory.entries()) {
      if (name.startsWith('.') || name === 'node_modules') continue;
      children.push([name, entry]);
    }
    children.sort(([a], [b]) => comparePaths([a], [b]));
    for (const [name, entry] of children) {
      const child = [...path, name];
      if (entry.kind === 'directory') {
        if (comparePaths(child, after.slice(0, child.length)) >= 0) {
          yield* files(entry, onError, after, child);
        }
      } else if (entry.kind === 'file' && /\.md$/i.test(name) && comparePaths(child, after) > 0) {
        yield [child, entry];
      }
    }
  } catch (error) {
    if (!path.length || error.name === 'NotAllowedError') throw error;
    onError(path, error);
  }
}

// The native .text() method replaces decoding errors. Detect those via the bytes.
export async function readUtf8(file) {
  const bytes = new Uint8Array(await file.arrayBuffer());
  const pieces = [];
  for (let offset = 0; offset < bytes.length; offset += 4096) {
    pieces.push(Array.from(bytes.subarray(offset, offset + 4096), byte =>
      '%' + byte.toString(16).padStart(2, '0')).join(''));
  }
  return decodeURIComponent(pieces.join('')).replace(/^\uFEFF/, '');
}
