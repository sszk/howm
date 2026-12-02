# Markdown howm

短いメモを書き、あとで検索・リンク・日付を手がかりにまとめて読むための、3つのMarkdownクライアントです。同じフォルダーを指定すれば、デスクトップとiPhone/iPadで編集したメモをPebbleでも読めます。

Emacsのhowmから全文検索、キーワード宣言、日付によるTodoの浮沈という考え方を取り入れています。本プロジェクトではMarkdownの見出しをメモの境界とし、独自の優先度式を使います。旧howm形式やEmacs Lispの実行環境は提供していません。[オリジナルのhowm](https://kaorahi.github.io/howm/)

| ディレクトリ | 役割 |
| --- | --- |
| [vscode/](vscode/README.ja.md) | デスクトップVS Code用の編集・検索拡張。[English README](vscode/README.md) |
| [ios/](ios/README.md) | 選択したフォルダーを直接編集するiPhone/iPadアプリ |
| [pebble/](pebble/README.md) | iPhoneのPebble Coreを介してメモ・Todo・予定を読むウォッチアプリ |
| [spec/](spec/README.md) | ファイル形式と振る舞いの共通仕様 |
| [docs/](docs/architecture.md) | アーキテクチャ、[機能対応表](docs/feature-matrix.md)、[仕様の不一致](docs/spec-discrepancies.md)、[配布設定の調査](docs/repository.md) |
| [tests/fixtures/](tests/fixtures/README.md) | 既存テストから抽出した共通の入力と期待値 |

操作・ビルド・配布方法は各クライアントのREADME、変更時のルールは [AGENTS.md](AGENTS.md) を参照してください。

## ライセンス

VS Code拡張は[MIT](vscode/LICENSE)、同梱のCodicons派生アイコンは[CC BY 4.0](vscode/resources/codicons-LICENSE)です。Pebbleで再利用したhowm解析コードには[MITの表示](pebble/LICENSE-howm)があります。iOS、Pebble全体、モノレポ全体へのライセンス指定は確認できていません。[配布時の確認事項](docs/repository.md)
