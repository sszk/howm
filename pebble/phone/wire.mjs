export function* splitUtf8(text, limit) {
  let chunk = '';
  let length = 0;
  for (let index = 0; index < text.length;) {
    const cp = text.codePointAt(index);
    const width = cp > 0xffff ? 2 : 1;
    const bytes = cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
    if (length + bytes > limit) {
      yield chunk;
      chunk = '';
      length = 0;
    }
    chunk += cp >= 0xd800 && cp <= 0xdfff ? '\uFFFD' : text.slice(index, index + width);
    index += width;
    length += bytes;
  }
  yield chunk;
}
