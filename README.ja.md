<div align="center">

<img src="docs/design/app-icon.png" width="160" alt="iNet icon" />

# iNet

### ネイティブ macOS パケットキャプチャ＆ネットワークデバッグプロキシ

**SwiftUI でネイティブ実装、MCP サーバーとプラグインシステムを内蔵**

**無料＆オープンソース**

> キャプチャ / HTTPS 復号 / Mock / ブレークポイント / 帯域制限をひとつに。内蔵 MCP により Claude Code、Codex などのエージェントがキャプチャデータを直接読み書きし、パラメータスイッチ・マルチケース循環・複合シナリオを構成できます。プラグインシステムは内蔵 Swift と外部プロセスの 2 方式に対応します。

[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%205.10-F05138?logo=swift&logoColor=white)](https://swift.org)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-2F73BD)](https://developer.apple.com/swiftui/)
[![Version](https://img.shields.io/badge/Version-0.3.54-blue)](https://github.com/android0414/iNet)
[![Free & Open Source](https://img.shields.io/badge/Free%20%26%20Open%20Source-2EA44F?logo=opensourceinitiative&logoColor=white)](./LICENSE)
[![Tests](https://img.shields.io/badge/Tests-127%20passing-brightgreen)](https://github.com/android0414/iNet)

[中文](./README.md) · [English](./README.en.md) · **日本語** · [한국어](./README.ko.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md)

[使用説明](docs/使用说明.md) · [仕様書](docs/说明文档.md) · [アーキテクチャ](docs/架构文档.md) · [MCP ガイド](docs/mcp-mock.md) · [プラグイン SDK](docs/plugin-sdk.md)

</div>

---

## iNet とは

iNet は macOS 開発者向けの**ローカルネットワークデバッグプロキシ**です。キャプチャ、HTTPS 中間者復号、リクエスト/レスポンス解析、ローカル/リモートマッピング、Mock データ、ブレークポイント、リプレイ、プラグイン拡張を 1 つのウィンドウで完結できます。さらに**内蔵 MCP サーバー**により、Claude Code や Codex などのエージェントがキャプチャデータを直接読み取り、Mock を生成・切り替えできます。

- 🖥 **ネイティブ体験**：SwiftUI + AppKit、Electron なし、サードパーティランタイム依存なし
- 🆓 **無料＆オープンソース**：MIT ライセンス。完全無料で課金・サブスク・アカウント不要、ソースとインストーラーをすべて公開
- 🧭 **ドラッグ可能なワークベンチ**：3 ペイン＋可変インスペクター、既定比率 21.6% / 25.7% / 52.7%
- 🔒 **HTTPS MITM 復号**：Root CA を自動生成し、ホストごとに動的サイト証明書を発行、QR コードでスマホに証明書を配布
- 📱 **スマホキャプチャがすぐ使える**：既定で `0.0.0.0:9090` を待受、IP とポートを設定するだけ。HTTP は証明書不要
- 🧪 **充実したデバッグツール**：Map Local / Map Remote / ネットワーク条件 / ブレークポイント / Compose & Replay / HAR 入出力
- 🤖 **MCP × Mock**：Streamable HTTP MCP サーバー内蔵。エージェントがキャプチャ検索、2 ファイル出力、パラメータスイッチ・循環・シナリオ設定を実行可能
- 🔌 **2 トラックのプラグインシステム**：内蔵 Swift プラグイン＋外部プロセスプラグイン（`plugin.json` + stdin/stdout JSON）、サンプルとテンプレートをワンクリック導入
- 🎨 **ダーク / システム追従**：既定はダーク。JSON コードビューは行番号・折りたたみ・検索・JSONPath 対応

---

## 画面プレビュー

| ワークベンチ（ダーク） | ワークベンチ（ライト） |
| --- | --- |
| ![Dark](docs/design/ui-mockup.png) | ![Light](docs/design/ui-mockup-light.png) |

| リクエスト / レスポンスインスペクター | JSON コードビュー |
| --- | --- |
| ![Detail](docs/design/detail-summary.png) | ![JSON](docs/design/json-body-editor.png) |

| プラグインセンターと MCP | MCP ガイド | プラグイン拡張ガイド |
| --- | --- | --- |
| ![Plugins](docs/design/mcp-plugin.png) | ![MCP Guide](docs/design/mcp-guide.png) | ![Plugin Guide](docs/design/plugin-extension-guide.png) |

全 36 枚のスクリーンショットは [`docs/design/`](docs/design/) にあります。

---

## 機能

### プロキシとキャプチャ

- ローカル HTTP/HTTPS プロキシ。既定で LAN 待受 `0.0.0.0:9090`、`127.0.0.1` やカスタムポートに変更可能（ツール → プロキシポートを変更… 実行中切替対応）
- HTTPS MITM：初回起動で PacketLens Root CA を生成し、CONNECT ホストごとに動的証明書を発行
- 上流 TLS はシステム信頼チェーンで検証（**サーバー証明書検証を無効化しません**）
- HTTP/1.1 の持続接続と上流接続の再利用
- ストリーミング転送：`Content-Length` / `Chunked` / `Connection-Close`、プレビュー上限（既定 512 KB）
- gzip / deflate の自動展開（表示とプラグイン入力用）
- CONNECT トンネルパススルーと SSL バイパスリスト（`*.example.com` など）
- WebSocket ハンドシェイクキャプチャと 101 後の双方向バイト転送
- `lsof` でクライアントアプリを識別、クライアントアドレスと上流 IP を記録
- アプリ、ドメイン/IP、パス、コンテンツタイプ、ステータスコードによる多次元フィルタ

### ワークベンチとインスペクター

- ドラッグ可能な 3 ペイン：サイドバー / フロー一覧＋選択サマリー / 詳細インスペクター
- ホストごとにグループ化。列：ステータスドット · ID · パス · クライアント · メソッド · 状態 · ステータス · 時刻 · 時間 · Request · Response
- 列ヘッダークリックでソート（既定は新しい順）。パス列は path のみ表示し幅に応じて伸縮、狭いときは横スクロール
- **最新フローの自動選択**：手動選択するまで最新を追従、選択でロック、クリア/フィルタ/削除で追従に復帰
- **複数選択と一括操作**：`⌘` クリック、`Shift` 連続選択、`⌘A` 全選択、`⌘⌫` 削除、`Esc` 解除、右クリックでエクスポート/削除
- 選択サマリー：メソッド/ステータス/スキームバッジ、ホスト:ポート、URL、クイック操作、時間/サイズ/クライアント/IP チップと項目グリッド
- Request インスペクター：`Header` / `Query` / `Body` / `Form` / `Raw` / `TreeView` / `Summary` / `Comment`
- Response インスペクターは既定で **Body**、`Header` / `Raw` / `TreeView` / `Summary` に切替可能
- フォームと multipart は標準のバウンダリ形式で表示。TreeView はフォーム型をキー・バリューテーブル表示に切替
- **JSON コードビュー**：行番号、構文ハイライト、既定で全展開、折りたたみ、增量描画、複数行自由選択と `⌘C` コピー、フィールド/値検索とジャンプ、下部のリアルタイム JSONPath バー
- キー・バリューテーブルと TreeView は右クリックでキー/値をコピー、オブジェクト/配列はサブツリー JSON をコピー
- サイドバー「固定」でホスト/IP と URL を固定可能。固定 URL は独立項目として表示し、サブパスは既定で折りたたみ
- サイドバー下部のドメイン/IP フィルタはドメイン、IPv4/IPv6、ポート、完全 URL に対応
- Compose & Replay：メソッドと URL、Header/Query/Body/Form/Raw の双方向同期、テンプレートメニュー、`⌘↩` で送信

### マッピング、Mock、ブレークポイント

- **Map Local**：ファイル / HTTP メッセージ / ディレクトリ / インライン本文。ディレクトリマッピングは `..`、URL エンコードのトラバーサル、シンボリックリンク脱出を拒否
- **Map Remote**：スキーム、ホスト、ポート、パス、クエリを書き換え。Host は既定で書き換え、元の Host ヘッダー保持も選択可能
- **ネットワーク条件**：100% ロス、不良/低速/中速ネットワーク、2G/3G/4G/Wi-Fi プリセットと帯域・遅延・ロス率のカスタム設定
- **ブレークポイント**：Request / Response フェーズ、ワイルドカード一致、リクエスト/レスポンスの編集、`Continue ⌘.` / `Abort ⌘\` / `Execute ⌘↩`
- **HAR 入出力**：全件/複数選択/パス範囲のエクスポート、HAR 1.2 インポーター内蔵で iNet と Chrome / Safari / Charles などの一般形式に対応。`.har` ドキュメントタイプを登録し Finder の「このアプリケーションで開く」から直接開けます

### MCP（Model Context Protocol）

内蔵の `MCP Server` プラグインが `http://127.0.0.1:9100/mcp` で Streamable HTTP MCP を提供します：

| カテゴリ | ツール |
| --- | --- |
| キャプチャデータ（4） | `capture_search`、`capture_stats`、`capture_get`、`capture_export` |
| Mock 設定（17） | `mock_status`、`mock_get_config`、`mock_set_enabled`、`mock_import_config`、`mock_upsert_endpoint`、`mock_delete_endpoint`、`mock_set_endpoint_enabled`、`mock_set_selection`、`mock_upsert_case`、`mock_delete_case`、`mock_upsert_parameter_route`、`mock_delete_parameter_route`、`mock_upsert_scenario`、`mock_activate_scenario`、`mock_delete_scenario`、`mock_reset_cycle`、`mock_preview_match` |

- エージェントはルールで検索し、完全なリクエスト/レスポンスを読み取り、`request.txt` + `response.txt` を「番号_日付 / エンドポイントパス」で出力し、MCP Resources として読み戻せます
- Mock の 3 つの典型的な使い方：**パラメータスイッチで新旧データを切替**、**マルチケースの固定/循環/ランダム/条件**、**複合シナリオ**（複数エンドポイントを同時に Mock）
- `127.0.0.1` のみ待受、プラグインの有効/無効と連動。ポートは `PACKETLENS_MCP_PORT` で上書き可能

接続例：

```bash
# Claude Code
claude mcp add --transport http inet http://127.0.0.1:9100/mcp
```

```json
{
  "mcpServers": {
    "inet": { "type": "http", "url": "http://127.0.0.1:9100/mcp" }
  }
}
```

### プラグインシステム

| 種類 | 統合方法 | 用途 |
| --- | --- | --- |
| 内蔵 Swift プラグイン | `PacketLensPlugin` を実装し `BuiltinPluginCatalog` に登録 | 高性能、コア機能アクセス |
| 外部プロセスプラグイン | `Plugins/<name>/plugin.json` + 実行可能エントリ、stdin/stdout JSON | 再ビルド不要で高速に反復 |

- 内蔵プラグイン：MCP Server、パフォーマンスと状態チェック、機密情報検出、セキュリティヘッダー監査
- 外部プロトコル：`flow.completed` イベント → stdout に `annotations` JSON、タイムアウト 5 秒、出力上限 1 MB
- プラグインセンター「プラグインを追加」：フォルダーからインストール、サンプル `json-audit` のインストール、`my-plugin` テンプレート作成、プラグインディレクトリを開く
- プラグインセンター内に「MCP 使用ガイドと例」「プラグイン拡張：内蔵と外部」の 2 つの専用ガイドウィンドウがあり、例をワンクリックコピー可能

---

## インストール

### DMG をダウンロード（推奨）

1. [`releases/0.3.54/`](releases/0.3.54/) から `iNet-0.3.54.dmg` をダウンロード（リポジトリ直下の同一インストーラーも利用可能）
2. 開いて **iNet.app** を **Applications** にドラッグ
3. 初回起動が Gatekeeper にブロックされた場合：**システム設定 → プライバシーとセキュリティ → このまま開く**

### ソースからビルド

macOS 14 以降と Xcode Command Line Tools（Swift 5.10 以降）が必要です。

```bash
git clone https://github.com/android0414/iNet.git
cd iNet

make build          # デバッグビルド
make test           # 全テスト実行（127 件）
make app            # dist/iNet.app を生成
make dmg            # dist/iNet-<version>.dmg を生成
```

---

## クイックスタート

1. **起動**：iNet を開くとダークテーマで起動し、LAN 待受（`0.0.0.0:9090`）とキャプチャを自動開始
2. **Mac の通信をキャプチャ**：ツールバーのネットワークアイコンでシステムプロキシを有効化（またはクライアントのプロキシを `127.0.0.1:9090` に指定）
3. **HTTPS をキャプチャ**：ツールバーのシールド → 「ルート証明書をインストールして信頼」
4. **スマホをキャプチャ**：同じ Wi-Fi に接続し、ステータスカプセルに表示される `IP:9090` を Wi-Fi プロキシに設定。HTTPS は `http://<IP>:9090/ssl` を開いて証明書をダウンロード
5. **Mock を設定**：ツール → プラグインセンター → Mock レスポンスを有効化、または MCP でエージェントに設定させる
6. **プラグインを拡張**：プラグインセンター → プラグインを追加 → フォルダーからインストール / テンプレート作成 / サンプルをインストール

---

## ドキュメント

| ドキュメント | 内容 |
| --- | --- |
| [使用説明](docs/使用说明.md) | 操作マニュアル：インストール、キャプチャ、複数選択、HAR、マッピング、ブレークポイント、スマホ、MCP、プラグイン |
| [仕様書](docs/说明文档.md) | 製品位置づけ、機能仕様、セキュリティ境界、既知の制限 |
| [アーキテクチャ](docs/架构文档.md) | レイヤー構成、モジュール責務、並行モデル、データフロー、拡張機構、ビルドとリリース |
| [設計メモ](docs/design.md) | バージョンごとの実装範囲と変更履歴 |
| [MCP ガイド](docs/mcp-mock.md) | MCP ツール一覧、フィルタールール、完全な Mock 例 |
| [プラグイン SDK](docs/plugin-sdk.md) | 外部プラグイン API v1、内蔵プラグイン開発と例 |
| [スマホキャプチャ](docs/mobile-capture.md) | LAN キャプチャ、iOS / Android の証明書設定とトラブルシュート |
| [ネットワーク条件](docs/network-conditions.md) | 帯域制限プリセットとカスタムパラメータ |
| [ブレークポイント](docs/breakpoints.md) | ブレークポイントルール、ウィンドウ、操作 |
| [画面設計](docs/design/) | オフスクリーン描画スクリーンショット 36 枚 |

> 詳細ドキュメントは主に中国語で書かれています。本ページとリポジトリのメタデータは多言語対応です。

---

## 技術スタック

| 領域 | 技術 |
| --- | --- |
| 言語 | Swift 5.10（Swift Package Manager） |
| UI | SwiftUI + AppKit（`NSTextView`、`NSSplitView`、`NSWindow`） |
| ネットワーク | POSIX ソケット、SecureTransport、自作 HTTP/1.1 パーサー |
| 並行処理 | GCD、Swift Concurrency、Combine、Actor |
| MCP | 自作 Streamable HTTP + JSON-RPC 2.0 サーバー（サードパーティ依存なし） |
| テスト | Swift Testing（127 件 / 21 スイート） |

リポジトリ構成：

```text
Sources/
├── PacketLensCore/              # コアライブラリ（プロキシ、TLS、マッピング、Mock、MCP、出力、モデル）
├── PacketLensBuiltinPlugins/    # 内蔵プラグイン
└── PacketLensApp/               # SwiftUI / AppKit UI と AppModel
Tests/PacketLensCoreTests/       # ユニット・統合テスト
plugin-examples/json-audit/      # 外部プラグインサンプル
scripts/                         # パッケージング、テスト、スクリーンショット生成
docs/                            # ドキュメントとスクリーンショット
```

---

## 現状の制限

- macOS 14 以降（arm64）のみ
- スマホ LAN キャプチャは IPv4 のみ。Android 7 以降の一部アプリはユーザー CA を信頼しない
- 復号しない CONNECT トンネルは対象とバイト数のみ記録
- WebSocket はハンドシェイクのみキャプチャし、フレームの構造解析は未実装
- HTTP/2 のフレームレベル解析とスクリプトによるレスポンス書き換えは未実装
- 外部プラグインはユーザー権限でサンドボックスなしに実行されるため、信頼できるプラグインのみ導入してください

---

## コントリビュート

Issue と PR を歓迎します！

1. リポジトリをフォークし機能ブランチを作成
2. 提出前に `make test` を実行（127 件すべて通過すること）
3. UI を変更した場合は `./scripts/generate-design-shots.sh` でスクリーンショットを更新
4. 変更の動機と検証方法を書いて PR を作成

---

## 作者

| 項目 | 情報 |
| --- | --- |
| 氏名 | 王文旭（Wang Wenxu） |
| 国籍 | 中国 |
| メール | [wwx2mail@163.com](mailto:wwx2mail@163.com) |
| リポジトリ | [android0414/iNet](https://github.com/android0414/iNet) |

---

## ライセンス

本プロジェクトは [MIT License](./LICENSE) で**無料＆オープンソース**公開されています：

- Copyright (c) 2026 王文旭 (Wang Wenxu)
- 著作権表示と本許諾表示を保持すれば、使用・変更・配布・商用利用が可能です

---

## 謝辞

- アイコンとブランド：iNet
- すべてのコントリビューターとユーザーに感謝します
