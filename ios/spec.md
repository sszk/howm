# iHowmの設計資料

共有Markdownの正本は[共通仕様](../spec/README.md)。iHowmの原文保持、編集・Undo、ファイル調停、iCloudと端末内下書きの扱いは[iOS README](README.md)、他クライアントとの接続点は[アーキテクチャ](../docs/architecture.md)を参照する。

このパスにあった文書は2026-10-14時点のVS Code 0.4.1を対象とした移植設計で、当時のコマンド・表示・内部モデル・移植要件を含む。設計経緯の照合には[統合時点の全文](https://github.com/sszk/howm/blob/d513cce9f0c3b3854e3a57c9da99afc97df8504b/ios/spec.md)を参照できる。ローカルでも `git show d513cce:ios/spec.md` で確認できる。

旧第16節の例は[共通fixture](../tests/fixtures/note-search.json)に収録した。iOSとVS Codeの現在の差は[仕様の不一致](../docs/spec-discrepancies.md)で管理する。
