# 技術検証

## 公式 API と実装

[Pebble SDK 4.44](https://developer.repebble.com/sdk/changelogs/4.44/) と [Pebble Core 2.0.0 のプラグイン仕様](https://developer.repebble.com/guides/plugins/preview/) を対象にした。2026 年 11 月 27 日時点で、日本の App Store の公開版は 2.0.0。以下の API が [2.0.0 タグ](https://github.com/coredevices/mobileapp/tree/2.0.0) に含まれることを確認した。PBW の `appinfo.json` は manifestVersion 2 で、ファイル権限は `ReadFiles` のみ。ウォッチ C、PKJS、`plugin.js` と `config.html` の同梱を ZIP の内容で確認した。構成は [公式の plugin-test](https://github.com/coredevices/pebble-apps/tree/main/plugin-test) と同じ SDK のバンドル経路を使用する。

- [iOS の picker](https://github.com/coredevices/mobileapp/blob/de47e36f4a02a13d0bee7025b41ecba934d3b404/pebble/src/iosMain/kotlin/coredevices/pebble/config/PluginFilePicker.ios.kt) は `UIDocumentPickerViewController` を使う。選択したフォルダーの ID を設定ページからプラグインへ送り、プラグインは次回以降も同じ ID を使う。
- [設定ページのブリッジ](https://github.com/coredevices/mobileapp/blob/de47e36f4a02a13d0bee7025b41ecba934d3b404/pebble/src/commonMain/kotlin/coredevices/pebble/config/ConfigPageBridge.kt) で `showDirectoryPicker({mode:"read"})` と `fileSystem.revoke()` を呼ぶ。解除時はプラグインでフォルダー ID・キャッシュを消してから、設定ページで権限を解除する。
- [ファイルの JS ブリッジ](https://github.com/coredevices/mobileapp/blob/de47e36f4a02a13d0bee7025b41ecba934d3b404/libpebble3/src/commonMain/kotlin/io/rebble/libpebblecommon/plugin/files/PluginFileSystemJsBridge.kt) に `getHandle`、`entries`、`getDirectoryHandle`、`getFile`、`File.arrayBuffer` と `File.text` がある。列挙済みの子ハンドルを降りるので `getDirectoryHandle` による再取得は不要。文字コードエラーを検出するため、バイト列を厳密に UTF-8 として検証する。
- [iOS のファイル実装](https://github.com/coredevices/mobileapp/blob/de47e36f4a02a13d0bee7025b41ecba934d3b404/libpebble3/src/iosMain/kotlin/io/rebble/libpebblecommon/plugin/files/PluginFileSystem.ios.kt) はセキュリティスコープ付き URL のブックマークを保存し、操作時に復元する。読み込みは `NSData.dataWithContentsOfURL`。iCloud のプレースホルダーに対する明示的なダウンロード要求やファイル調停の処理は、この経路に見当たらない。
- PKJS は `invokeAction` でスキャンを依頼する。アクションの応答はステータス番号だけで、本文は [同一 UUID にスコープされた localStorage](https://github.com/coredevices/mobileapp/blob/de47e36f4a02a13d0bee7025b41ecba934d3b404/libpebble3/src/commonMain/kotlin/io/rebble/libpebblecommon/js/JsEngineLocalStorage.kt) を介して PKJS に渡す。メモを公開ソースとして登録しない。アクション利用にはこの専用領域のリクエストトークンが必要。

## キャッシュと通信

プラグインは更新日時とサイズが同じファイルの解析結果を再利用する。スキャンはアクションの 20 秒制限に合わせ、ファイルの境界で約 9 秒ごとに中断・再開できる。単一のファイル操作自体が長引く場合はモバイルアプリ側のタイムアウトが起こりうる。キャッシュは正常なスキャンや部分成功時に更新し、個別ファイルの I/O エラーでは取得済みのバージョンを可能な範囲で保持する。アクセスの解除を検出した場合は iPhone の関連キャッシュを削除する。

ウォッチは最大 950 バイトのブロックを各ページにつき一つ保持する。転送バッファも固定長で、1 メッセージの文字列は UTF-8 で 112 バイト以内。リクエスト番号とパケット番号、パケット総数で順序と完了を照合する。失敗時は ACK の再試行とウォッチのタイムアウト再要求を使う。受信したブロックが完成するまで以前の表示を保持する。保存先フォルダーには管理ファイルを生成しない。

Howm の解析と分類は [Markdown Howm 851415b](https://github.com/sszk/vscode-howm/blob/851415b556c2a86cccc47017703e043622eaaea6/src/core.ts) を使用した。同日の時刻順、Markdown の整形、端末表示用のブロック化はこのアプリで実装した。解析コードのライセンスは [LICENSE-howm](../LICENSE-howm) を参照。Markdown-it と同梱依存ライブラリのライセンスは PBW 内の `plugin.js` に含めている。日本語フォントは PebbleOS の言語パックから供給し、PBW にフォントは同梱しない。

## 検証済みの範囲

| 環境 | 結果 |
| --- | --- |
| SDK 4.44 | basalt、emery、flint、gabbro 向けビルド成功 |
| Node テスト | 入れ子の列挙、UTF-8 の検証、Markdown、Todo の優先度・予定の時刻順、再起動を模したプラグインの再生成、差分再利用と権限解除、途中再送、3,000 件のブロック・通信境界 |
| Pebble Time 2 エミュレーター | PBW インストールと未設定表示。仮想フォルダーからプラグイン → PKJS → C の転送、[公式言語パック](https://github.com/coredevices/pebbleos-translations/releases/tag/packs-45860324977-1) による日英混在の描画・折り返し、下ボタン長押しとページ切り替え、Memo のスクロール復元 |
| Pebble Round 2 エミュレーター | 仮想フォルダーからの受信、上部ヘッダー・円形画面内の本文の描画、短い本文の縦中央配置をスクリーンショットで確認 |
| Pebble 2 Duo エミュレーター | 仮想フォルダーからの受信と 144 × 168 のモノクロ画面のレイアウト |
| iPhone・Pebble 実機 | 未確認。iCloud Drive、Bluetooth、実機のフォント・メモリ挙動の確認が必要 |

画面別文字サイズはMemo・Todo・Scheduleの各選択値を設定画面、PKJS、ウォッチ間で往復させ、旧共通設定からの移行をNodeテストで確認する。Round 2では円周でヘッダー文字が欠けない上端近くにヘッダーを置き、円形の下部まで本文領域を広げ、短い本文を縦中央に配置するレイアウトをエミュレーターのスクリーンショットで確認した。日本語はエミュレーターへ言語パックを入れていないため豆腐表示で、実機確認が残る。

エミュレーターでサンプルを表示する場合は、通常ビルドに続いて `node tools/emulator-pbw.mjs` を実行し、`pebble install --emulator emery build/PebbleHowmViewer-emulator.pbw` を使う。サンプル専用 PBW は iOS Files API を仮想ハンドルに置き換えるので、試験後は通常の PBW に戻す。日本語は `pebble fw --emulator emery install-lang <ja_JP.pbl>` で確認できる。

## 実機での残りの確認

1. iCloud Drive に、入れ子のフォルダーと日本語・英語を含む `.md` を置く。ウォッチ起動時の未設定表示、フォルダー選択、3 ページの内容を確認する。
2. Pebble Core の強制終了・再起動、および iPhone の再起動後に再選択せず長押し更新できるか確認する。
3. 「ダウンロードを削除」で端末上にないファイルを用意し、読み込みとタイムアウトを確認する。失敗時は「今すぐダウンロード」後に再試行する。
4. 別フォルダーへの変更、設定からの解除、Pebble Core での権限取り消し、フォルダーの削除、Bluetooth 切断・再接続を確認する。
5. 大きなフォルダーで初回・差分更新を計測し、実機ごとの日本語描画、長押し、および低メモリ時を確認する。

クラウド上だけのファイルが読めない場合、変更候補は公式モバイルアプリの `IosPluginFileSystem.read`。既存ブリッジには iCloud ダウンロードを要求する操作がないため、同じ `ReadFiles` スコープ内でダウンロードと読み取り調停を行い、完了待ちを有界にする。既存の JS API と権限範囲を保ち、ローカルファイル、プレースホルダー、オフライン、権限失効をテストする。必要性は実機で再現して判断する。
