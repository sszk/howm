// Injected only into the disposable emulator PBW. The simulator has no iOS Files picker.
const folderId = 'emulator-howm-fixture';
const day = new Date();
const date = day.getFullYear() + '-' + String(day.getMonth() + 1).padStart(2, '0') +
  '-' + String(day.getDate()).padStart(2, '0');

function file(text) {
  return {
    kind: 'file',
    async getFile() {
      const bytes = encodeURIComponent(text).replace(/%([a-f\d]{2})/gi,
        (_, hex) => String.fromCharCode(parseInt(hex, 16)));
      return {
        size: bytes.length,
        lastModified: Date.now(),
        async arrayBuffer() {
          return Uint8Array.from(bytes, byte => byte.charCodeAt(0)).buffer;
        },
      };
    },
  };
}

const root = {
  kind: 'directory',
  async queryPermission() { return 'granted'; },
  async *entries() {
    yield ['2026', {
      kind: 'directory',
      async *entries() {
        const source = [
          '# 日本語と English',
          '漢字、ひらがな、カタカナを表示します。日本語の長い文章を小さな画面で折り返して読みます。',
          '- [Pebble](https://developer.repebble.com/) の表示を確認',
          '- [x] Markdown',
          '[2000-01-01]! 期限超過の項目',
          '[' + date + ' 15:30]@ 午後の予定',
          '[' + date + ' 09:00]@ 朝の予定',
          '## Scroll test',
          ...Array.from({length: 15}, (_, index) => 'Paragraph ' + (index + 1) + '\n'),
        ].join('\n');
        yield ['sample.md', file(source)];
      },
    }];
  },
};

Pebble.fileSystem = {
  async grants() { return [{id: folderId, name: 'Sample', kind: 'directory', mode: 'read'}]; },
  async getHandle() { return root; },
};
localStorage.setItem('howm.folder', folderId);
