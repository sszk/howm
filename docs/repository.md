# モノレポのビルド・配布設定の確認

2026-12-02時点の追跡ファイルとローカルのGit参照を調査した。各手順の作業ディレクトリは各クライアント直下。ルートにビルドマニフェストや共通の依存インストール手順はない。

| 対象 | 確認した構成 | 次回配布前の対応案 |
| --- | --- | --- |
| VS Code | [package.json](../vscode/package.json) は0.5.24、publisherはlocal-howm。TypeScript・翻訳検査・vsceでVSIXを作成。`.vscodeignore`でソース・テスト・スクリプト等を除外。F5のworkspaceFolderは拡張直下を想定 | repository.url が旧 sszk/vscode-howm。モノレポURLと directory=vscode への更新、両言語のREADME・リソース・ライセンスをVSIXで確認。統合版ドキュメントへの公開リンクはmainへの反映後に確認 |
| iOS | [Xcodeプロジェクト](../ios/iHowm.xcodeproj/project.pbxproj) は1.1.1、ビルド3。アプリ・テスト用共有スキームあり。HowmCoreは[Swift Package](../ios/Package.swift)でもテスト可能 | 実機用の署名Team・Bundle Identifierは開発者が設定。自動Archive・TestFlight/App Store公開経路は確認できない。配布先と署名管理を別途決定 |
| Pebble | [package.json](../pebble/package.json) は0.1.6・private。esbuildがプラグインとPKJSを生成し、[wscript](../pebble/wscript)とSDKが4機種向けにPBW化。PBWをPebble Coreへサイドロード | 同じUUIDと対象機種を維持して通常PBWを検査する。エミュレーター専用PBWは別成果物。ストアへの自動公開は確認できない |
| GitとCI | originはsszk/howm。追跡された .github/workflows/ や他のCI定義、ローカルGitタグは見当たらない。バージョンと変更履歴は各クライアントに存在 | タグを使う場合は vscode/vX.Y.Z・ios/vX.Y.Z・pebble/vX.Y.Z のように名前空間を分ける。将来CIを設ける場合は各作業ディレクトリを設定し、共通仕様・fixture変更時の検証対象も決める |
| 無視設定 | クライアント別に .gitignore があり、VSIX・dist・node_modules、Swift .build・DerivedData、PBWのbuild・生成JS等は対応済み。ルートにはない | ルートやpebble/の .DS_Store など共通のOS生成物を除くならルートに追加。個別の生成物指定は各クライアントに残す |
| ライセンス | [VS CodeのMIT](../vscode/LICENSE)、[Codicons表示](../vscode/resources/codicons-LICENSE)、[Pebble解析コードの表示](../pebble/LICENSE-howm)あり。[バンドラー](../pebble/tools/bundle.mjs)はmarkdown-it等の表示をplugin.jsに含める | iOS・Pebble全体・共通文書の配布条件は権利者に確認。由来を示す旧リポジトリの固定コミットURL、既存の著作権・帰属表示は保持する |

VS CodeのNode単体テスト、実際の拡張ホストによる統合テスト、Perlインポーターの検証は別の入口を持つ。iOSはSwiftのモデルテストとシミュレーター上のアプリテスト、PebbleはNodeのモデル・通信テストとSDK/実機検証を区別する。実行方法は [VS Code](../vscode/README.ja.md)、[iOS](../ios/README.md)、[Pebble](../pebble/README.md) を参照。
