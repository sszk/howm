# iHowm

`spec.md`に基づく、共有Markdownフォルダを直接編集するiPhone/iPadアプリ。iOS 17以上。

## 起動

1. `iHowm.xcodeproj`をXcodeで開き、スキーム`iHowm`を選択する。
2. シミュレータを選んでRun。実機ではSigning & Capabilitiesで自分のTeamとBundle Identifierを設定する。
3. アプリの「保存先フォルダを選択」から、端末内またはiCloud DriveのMarkdownフォルダを選ぶ。

iCloud上の共有フォルダはVS Code側でも保存先に指定する。アプリ専用CloudKitへの取り込みは行わない。署名TeamやAppleアカウントはリポジトリに含めていない。

## 実装内容

- 再帰走査、H1単位のメモ索引、コード除外、日付の出典、キーワード宣言・暗黙リンク。
- 原文エディタ、UTF-16位置への移動、明示保存、Undo/Redo、日付変更・挿入、キーワード挿入、リマインダ完了履歴。
- メモ単位の全文検索、行検索・200行ずつの表示、検索履歴、関連メモ、最近50件の連結表示、ランダム表示、読み取り専用の連結表示。
- Todoの優先度、予定・締切・開始前/過去の分類、月間カレンダー、週開始日設定。
- 新規メモ・速記、テンプレートの一回置換、相対ファイル名検証、同名連番。
- フォルダのアクセス権復元、ファイル変更通知・復帰時/手動の再走査、iCloud取得要求、エラー表示、端末保存とiCloud反映状態の区別。
- ファイル調停、保存直前のバイト比較と未解決競合の検査。競合時は上書きを止め、最新版の閲覧と編集内容の別メモ保存を提供する。
- 未保存編集と読み込み時の原文を端末内へ保存し、アプリ再起動後に復元する。索引・設定・履歴・復元データを共有フォルダに書かない。

## 原文保持

リッチテキストからMarkdownを再生成せず、ファイル全文を通常のテキストとして編集する。既存のBOM・LF/CRLF・空白・見出し前の本文・同一ファイルの他メモを保持する。新規ファイルはUTF-8・LF。自動の引用符/ダッシュ変換や自動修正を無効にしている。

リマインダ完了などの操作も未保存編集。保存するまで共有ファイルは変わらない。Todoの完了操作は対象ファイルをエディタで開いてUndo可能な編集として適用する。

## 互換性上の違いと検証範囲

- 正規表現はiOS標準のICU構文。JavaScriptの`RegExp(iu)`との完全互換は保証しない。256 UTF-16単位の上限と、バックグラウンドで進捗コールバックによる2秒の検索中断を実装している。
- howmの相対パスリンクは選択フォルダ内の索引済みMarkdownを開く。保存先外・ホームパス・Markdown以外のファイルを開く機能は未対応で、対象文字列の全文検索へ移る。
- 編集画面は原文表示。Markdownプレビューや記号を隠すWYSIWYGは実装していない。検索欄・各画面の構成はiOS向けであり、VS CodeのパレットやWebviewのUIをそのまま再現してはいない。
- 外部変更の自動マージ、iCloud競合バージョンの自動解決、通知、端末間の設定/履歴同期は実装していない。
- iCloudのダウンロード/アップロード表示はOSのファイル状態に基づく。実際のAppleアカウントを使うオフライン・複数端末同期は実機検証が必要。

## 検証

解析・原文保持・競合保護のテスト:

```sh
swift test
```

アプリのビルド:

```sh
xcodebuild -project iHowm.xcodeproj -scheme iHowm \
  -sdk iphonesimulator -derivedDataPath /tmp/ihowm-derived \
  CODE_SIGNING_ALLOWED=NO build
```

iOS上のファイル保存・復元・エディタ/Undoのテスト（起動可能なシミュレータ名に変更する）:

```sh
xcodebuild -project iHowm.xcodeproj -scheme iHowm \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath /tmp/ihowm-derived CODE_SIGNING_ALLOWED=NO test
```

共有Markdownの重要な検証項目は、仕様第16節、複数メモ、コード、UTF-16/絵文字、CRLF/BOM、うるう年/年0000、完了履歴、検索のUnicode非正規化、正規表現の中断、外部変更/削除時の保存拒否、同名作成、未保存編集の再起動復元。
