# Pebble Howm Viewer

iCloud Drive の Markdown Howm メモを Pebble で読む閲覧専用アプリです。Memo、Todo、Schedule をボタンで切り替えます。iPhone の Pebble Core が、ユーザーの選択したフォルダーを読み取って表示データをウォッチへ送ります。

## 必要な環境

- iOS の [Pebble Core](https://apps.apple.com/app/pebble-core/id6743771967) 2.0.0 以降。プラグインと権限 API の要件です。
- 初期ビルドの対象は Pebble Time / Time Steel（basalt）、Pebble Time 2（emery）、Pebble 2 Duo（flint）、Pebble Round 2（gabbro）です。ウォッチのファームウェアは機種で利用できる最新版を使ってください。
- 日本語を表示するには、Pebble Core でウォッチに [日本語言語パック](https://github.com/coredevices/pebbleos-translations/releases/latest) を適用します。表示できる文字はパックとファームウェアの収録範囲に依存します。
- ビルドには Node.js 22.18 以降、Pebble SDK 4.44 以降、pebble-tool 5.1.0 以降が必要です。ビルド確認環境は SDK 4.44 とツール 5.1.2 です。

## ビルドとインストール

以下はモノレポの `pebble/` で実行します。

```sh
npm ci
npm test
npm run build
```

`build/PebbleHowmViewer.pbw` に C アプリ、PebbleKit JS、プラグイン、設定画面が入ります。PBW を AirDrop または「ファイル」で iPhone に送って、共有メニューから Pebble Core で開きます。開発者接続を使う場合は `pebble install --phone <iPhoneのIPアドレス> build/PebbleHowmViewer.pbw` でもインストールできます。[Pebble のサイドロード手順](https://developer.repebble.com/guides/tools-and-resources/testing-with-the-mobile-app/)

Pebble Core の Apps で **Pebble Howm Viewer** の設定を開き、「フォルダーを選択」から iCloud Drive の Howm ルートを選びます。設定は英語と日本語に対応します。設定からフォルダーを変更・解除できます。フォルダー内で再帰的に `.md`（大小文字不問）を探し、ドットで始まる項目と `node_modules` を除外します。実ファイルの配置に応じて年・月などの階層をそのまま利用できます。

### Howm フォルダーを iPhone にダウンロードしておく

iCloud Drive にしかないメモは、Pebble の Memo や Todo に表示されないことがあります。iPhone の Howm アプリを毎回開かずに読めるようにするには、「ファイル」アプリでメモを端末に保持します。

1. iPhone の「ファイル」で「ブラウズ」→「iCloud Drive」を開きます。
2. Pebble Core で選んだ Howm フォルダーを長押しし、**「ダウンロードを保持」** を選びます。
3. ダウンロードが完了したら、Pebble Howm Viewer で中ボタンを長押しして一覧を更新します。

## 操作

iPhone の Pebble Core で **Pebble Howm Viewer** の設定を開き、Memo・Todo・Scheduleそれぞれの文字サイズを選びます。各画面で **標準**（18）、**大**（24、初期値）、**特大**（28）を選択できます。ウォッチアプリを開いて接続中ならすぐに反映されます。ウォッチアプリを閉じている場合は、次回接続時に反映されます。Pebble Round 2では円形表示領域に合わせてヘッダーと本文を配置します。

同じ設定の **起動時に表示する画面** で、メモ（初期値）・Todo・スケジュールを選べます。次回ウォッチアプリを開くと、選んだ画面から始まります。

- 上下でスクロール。押し続けると連続してスクロールします。
- 中ボタンで Memo → Todo → Schedule の順に切り替えます。ページに戻ると前の位置を表示します。
- 中ボタンを長押しすると、フォルダーを再取得し、表示中のページを先頭から表示します。
- 戻るボタンで終了します。

Memo は更新日時の新しい順です。Todoの記法と表示順は[リマインダ仕様](../spec/reminders.md)を参照してください。時計では期限超過を色または日付の直前の `!` で示します。Schedule は iPhone のローカル日付で今日以降の予定を集め、同日の時刻なしの項目に続いて時刻順に並べます。

## 既知の制約

- iPhone とウォッチの実機で、フォルダー選択から表示までの一連の確認が残っています。特に iCloud にしか存在しないファイルは、iPhone の「ファイル」で先にダウンロードが必要な場合があります。
- 1 MiB を超えるファイルと、不正な UTF-8 や NUL を含むファイルの読み込みはスキップし、以前読めた版があればキャッシュに残します。Markdown の斜体は通常の文字、行内の強調を含む行は太字にします。画像とリンク先への通信は行いません。
- ウォッチ上のキャッシュは起動中の各ページの表示ブロックです。終了後はウォッチに残りません。iPhone 上で更新に失敗した場合は、取得できる範囲で直前の内容と取得時刻を表示します。ウォッチがオフラインの間に解除した権限は、次の通信時に反映されます。

技術検証の根拠、エミュレーターでの再現手順、実機確認項目は [技術検証](docs/verification.md) を参照してください。
