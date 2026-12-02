# アーキテクチャ

3クライアントの接点は利用者が選ぶフォルダーと、その中のMarkdownファイルである。メモIDや索引を交換するAPIはない。VS CodeとiOSはそれぞれ原文を編集し、Pebbleは保存済みの内容から表示ページを作る。

| 経路 | 現在の実装 |
| --- | --- |
| デスクトップ ↔ フォルダー | VS Code拡張のStoreがファイルを走査・監視し、エディタの未保存バッファをメモリ索引に重ねる。保存はVS Codeのエディタを通す。履歴・ピンは拡張のglobalState。デスクトップ向けで、Web拡張のエントリはない。[Store](../vscode/src/storage.ts) |
| iPhone/iPad ↔ フォルダー | iHowmがフォルダーピッカーとセキュリティスコープ付きブックマークでアクセスする。ファイル調停、外部変更・復帰時の再走査、未取得ファイルのダウンロード要求を行う。編集中の下書きを端末に保持し、明示保存時に原本バイト列・競合を確認する。衝突時は別メモとして退避できる。[Store](../ios/iHowm/Store.swift)・[保存モデル](../ios/Sources/HowmCore/Core.swift) |
| フォルダー → iPhone → 時計 | Pebble Coreの設定画面で別途フォルダーのReadFiles権限を与える。プラグインが再帰走査・解析・Markdown整形を行い、UUID専用localStorageに結果を保持する。PKJSがアクションで更新を依頼し、ページのブロックをAppMessageで転送する。時計のCアプリはボタン入力・スクロール・描画を担う。[プラグイン](../pebble/phone/plugin.js)・[PKJS](../pebble/phone/pkjs.mjs)・[時計](../pebble/src/c/main.c) |

## 互換性と同期

両編集クライアントで同じiCloud Driveフォルダーを指定すると、OSが保存済みファイルを同期する。iHowmは端末への保存状態とiCloudへの反映状態を区別する。下書き、履歴、ピンは他の端末には渡らない。ローカルフォルダーだけでも利用できる。相対パスと本文に記載した日付は持ち運べるが、ファイルの更新日時やローカルの「今日」に依存する結果は端末間で変わり得る。

Pebble CoreはiHowmとは別のアプリで、iHowmを起動せずにメモを読む。時計がiCloudへ接続する経路はない。ウォッチは各ページ1ブロック（最大950バイト）を起動中だけ保持する。iPhoneでファイルを読めない場合は以前のキャッシュが残ることがある。iCloudだけにあるファイルは「ファイル」アプリでダウンロード保持が必要になる場合がある。[検証済みの範囲・実機確認項目](../pebble/docs/verification.md)

## 実装と今後の検証

VS CodeはTypeScript、iOSはSwiftのHowmCoreとSwiftUI/UIKit、Pebbleは既存VS Code版から派生した解析コードとJS・Cを使用する。共通ランタイムへの依存はない。[共通仕様](../spec/README.md)と[共通入力・期待値](../tests/fixtures/README.md)を境界に、独立してビルド・検証する。

共通fixtureを各ランナーで実行すること、同じiCloudフォルダーで編集からウォッチ表示まで実機確認することは今後の作業。iCloudの自動競合マージや専用同期サーバーは現行構成に含まれず、実装予定も確認されていない。
