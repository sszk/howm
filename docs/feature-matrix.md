# 機能対応表

2026-12-02時点のソースと既存テストに基づく。Implementedは操作経路を含む実装済み、Partialは行の機能の一部のみ、Plannedは明示された実装予定、Not implementedは未実装、N/Aはクライアントの役割上対象外、Unknownは確認できない状態。実機での検証状況は実装有無と独立している。今回、未実装項目をPlannedとする根拠は確認できなかった。

| 機能 | VS Code | iOS | Pebble | 補足 |
| --- | --- | --- | --- | --- |
| Markdownの再帰走査、H1単位の解析、コード除外 | Implemented | Implemented | Implemented | PebbleではiPhoneが解析 |
| メモの日付を日時行・名前・更新日から決定 | Implemented | Implemented | Not implemented | 時計のMemo一覧は更新日時 |
| 新規作成・速記・テンプレート・原文編集 | Implemented | Implemented | N/A | 時計は閲覧専用 |
| 今日のメモを選択・作成 | Implemented | Partial | N/A | 非標準名・作成タイトル・選択失敗時の差 |
| 日付の簡易入力による挿入・変更 | Implemented | Partial | N/A | iOSは挿入時のみ簡易入力 |
| 6種のリマインダ解析・優先度 | Implemented | Implemented | Implemented | 時計での計算はiPhone側 |
| 予定一覧で浮上した締切を除外 | Implemented | Not implemented | Implemented | iOSではTodoと重複 |
| 開始前のTodo・過去の予定を別一覧で閲覧 | Implemented | Implemented | Not implemented | 時計はMemo・Todo・Scheduleの3ページ |
| 完了履歴の書き込み・Undo | Implemented | Implemented | N/A | 編集クライアントの操作 |
| Todoと予定ビューのチェックによる完了・自動保存設定 | Implemented | N/A | N/A | VS Codeは `howm.todos.autoSaveOnComplete` で切替 |
| 月間カレンダー・週開始日の設定 | Implemented | Implemented | Not implemented | 行本文の差は差分表参照 |
| メモ単位の固定文字列・正規表現検索、履歴 | Implemented | Implemented | Not implemented | JSとICUの差あり |
| 行検索と一致箇所への移動 | Implemented | Implemented | Not implemented | VS CodeとiOSは200行ずつ表示 |
| 宣言・明示リンク・暗黙リンクからの移動 | Implemented | Implemented | Partial | 時計用パーサーは宣言・明示リンクを抽出、閲覧画面からの移動なし |
| 保存先内の相対Markdownリンクを開く | Implemented | Implemented | Not implemented | VS Codeの標準Markdownリンクはエディタ機能 |
| 検索結果の連結表示、最近・ランダム、語句による関連メモ | Implemented | Implemented | Not implemented | 時計のMemoは更新順の連続閲覧のみ |
| ファイルのピン留め | Implemented | Not implemented | Not implemented | VS CodeのglobalState |
| メモ画面の文字サイズ設定 | N/A | Implemented | Implemented | iOSは12〜32 ptを端末内に保存。Pebbleはウォッチ本文の3段階設定 |
| 類似メモ・関連箇所・過去の今日 | Implemented | Not implemented | Not implemented | 共通のキーワード関連メモとは別機能 |
| URL貼り付け時のタイトル取得・Windowsパス変換 | Implemented | Not implemented | N/A | 拡張コマンド |
| iCloud Drive上のフォルダーの利用 | Implemented | Implemented | Implemented | デスクトップはマウント済みフォルダー、時計はiPhone経由 |
| iCloudだけにあるファイルの取得を要求 | N/A | Implemented | Not implemented | Pebble Coreのプラグイン経路に明示APIなし |
| Pebble Coreから物理ウォッチまでの実機動作確認 | N/A | N/A | Unknown | エミュレーターで確認済みの範囲は検証記録を参照 |

## 判定の根拠

- VS Codeの操作入口は [コマンド・ビューの登録](../vscode/package.json)と[拡張本体](../vscode/src/extension.ts)。モデルとUIは [単体・拡張ホストのテスト](../vscode/test/)で照合した。
- iOSは [アプリと一覧](../ios/iHowm/App.swift)、[エディタ](../ios/iHowm/Editor.swift)、[Store](../ios/iHowm/Store.swift)から [HowmCore](../ios/Sources/HowmCore/)を呼ぶ。[モデルのテスト](../ios/Tests/HowmCoreTests/)と[アプリの保存・編集テスト](../ios/iHowmTests/AppTests.swift)を参照。
- Pebbleは [ページの組み立て](../pebble/phone/pages.mjs)、[解析](../pebble/phone/howm.ts)、[ウォッチUI](../pebble/src/c/main.c)を照合。[モデル・通信テスト](../pebble/test/viewer.test.mjs)と[端末別の検証記録](../pebble/docs/verification.md)がある。
