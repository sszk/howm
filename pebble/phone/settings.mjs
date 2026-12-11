const TEXT_SIZE_KEYS = ['howm.textSize.memo', 'howm.textSize.todo', 'howm.textSize.schedule'];
const LEGACY_TEXT_SIZE_KEY = 'howm.textSize';
const STARTUP_PAGE_KEY = 'howm.startupPage';
const DEFAULT_TEXT_SIZE = 1;

export function validTextSize(size) {
  return Number.isInteger(size) && size >= 0 && size <= 2;
}

export function readTextSizes() {
  const legacy = Number(localStorage.getItem(LEGACY_TEXT_SIZE_KEY));
  return TEXT_SIZE_KEYS.map(key => {
    const stored = localStorage.getItem(key);
    const size = stored === null
      ? (validTextSize(legacy) ? legacy : DEFAULT_TEXT_SIZE)
      : Number(stored);
    return validTextSize(size) ? size : DEFAULT_TEXT_SIZE;
  });
}

export function writeTextSize(page, size) {
  if (!Number.isInteger(page) || page < 0 || page >= TEXT_SIZE_KEYS.length ||
      !validTextSize(size)) return false;
  localStorage.setItem(TEXT_SIZE_KEYS[page], String(size));
  return true;
}

export function readStartupPage() {
  const page = Number(localStorage.getItem(STARTUP_PAGE_KEY));
  return [0, 1, 2].includes(page) ? page : 0;
}

export function writeStartupPage(page) {
  if (![0, 1, 2].includes(page)) return false;
  localStorage.setItem(STARTUP_PAGE_KEY, String(page));
  return true;
}
