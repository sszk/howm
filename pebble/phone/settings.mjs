const TEXT_SIZE_KEY = 'howm.textSize';
const STARTUP_PAGE_KEY = 'howm.startupPage';
const DEFAULT_TEXT_SIZE = 1;

export function validTextSize(size) {
  return Number.isInteger(size) && size >= 0 && size <= 2;
}

export function readTextSize() {
  const stored = localStorage.getItem(TEXT_SIZE_KEY);
  const size = stored === null ? DEFAULT_TEXT_SIZE : Number(stored);
  return validTextSize(size) ? size : DEFAULT_TEXT_SIZE;
}

export function writeTextSize(size) {
  if (!validTextSize(size)) return false;
  localStorage.setItem(TEXT_SIZE_KEY, String(size));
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
