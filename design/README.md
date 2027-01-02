# ことは 設計資料

kotoha／ことはの製品要求、システム構造、データ・処理契約、受入項目を収める。

| 資料 | 内容 |
|---|---|
| [kotoha_design.md](kotoha_design.md) | 設計書の正本（製品要求・構造・受入項目） |
| [SQLCipher候補の監査](sqlcipher_audit.md) | sqlite3 3.9.0のネイティブ資産・プロバイダー・許諾根拠と未解決項目 |
| [メモリー限定テキスト取込みの監査](text_import_audit.md) | デスクトップのピッカー採用根拠、依存許諾、データフロー、未対応プラットフォームの前提 |
| [テキスト出力とワークスペース復元の監査](text_export_audit.md) | アプリ側の上書き確認、可逆v4形式（Kotoha旧形式は拒否）、全プラットフォームの復元と残る実機確認 |
| [Translation-route audit](translation_route_audit.md) | Current manual text workspace, the unadopted PLaMo candidate, and its unmet route gates |
| [PLaMo per-language quality screen](translation_quality_screen.md) | Pinned offline reference sample, native-runtime settings, per-language chrF++ reporting, and explicit license/run gates |
| [Speech recognition route](asr_route_audit.md) | Current iOS audio/video and macOS selected-audio transcription, and remaining media acceptance gates |
| [Document OCR route audit](ocr_route_audit.md) | Stockmark-OCR screening, the narrow iOS/macOS Apple Vision and Windows installed-language-pack text-import routes, an unadopted Android Play Services OCR candidate, and remaining quality, device and file-lifecycle evidence limits |
| [Distribution evidence gates](distribution_evidence.md) | F38 / §22 release-evidence requirements and current fail-closed boundary |
| [Resource-control audit](resource_control_audit.md) | F34 contract state and the measured, platform and artefact evidence still required for closure |
| [Signed model catalogue audit](model_catalogue_audit.md) | TUF as a bounded metadata-framework candidate, current provenance gap, and the integration decisions required before support |
| `specs/` | モデル、モード、イベント、依存方針、C ABI、保存構造、検査ツール |
| `examples/` | データ契約を確認するための合成データ |
| `appendices/acceptance_matrix.md` | 機能と受入確認の対応 |
| `appendices/validation_report.md` | 設計資料の検査記録 |
| `appendices/validation_results.json` | 検査ケースと結果 |

## 保管資料

| 資料 | 内容 |
|---|---|
| [エンジンプローブ監査（保管）](archive/engine_probe.md) | 固定した llama.cpp b12183 候補について、選択ソースのハッシュ、コンパイル／リンク入力、実行ファイルの直接 import、ライセンス候補と未解決項目をバイト単位の受領記録とともに残す。開発用プローブの証拠であり、エンジン採用、モデル権利、配布許諾の結論ではない。 |


## 設計の中心

利用者の端末で、多言語の入力・認識・翻訳・編集・出力を組み合わせる。UI、処理エンジン、モデル、OS接続は能力契約で分離する。Kotoha管理の推論用モデルは利用者が許諾を確認して別途導入し、OS提供機能は重みを同梱・取得しない別能力として個別に審査する。配布するコードは許諾型の依存方針に従って審査する。

UIの共通基盤はFlutter、処理との接続はC ABIとローカルIPCを採る。Linuxの埋込みホストは依存方針に合わせた実装・検証対象として設計する。

## 資料の扱い

JSON Schemaは構造、検査スクリプトは構造間の整合、Cヘッダーは呼出し契約、SQLは論理的な保存構造を表す。推論エンジン、OSホスト、配布用アプリの実装は工程表に従って作成・検証する。

合成データに含まれる名前、言語、容量、ハッシュは契約検査用である。モデル資産や実測値の配布は別に管理する。

## 検査

```sh
python -m pip install jsonschema
python specs/validate_specs.py
```

CとC++のコンパイラーがある環境でヘッダーの読込みも検査する。検査の範囲と実装時の受入項目は、付属の検査記録と受入マトリクスに記載する。
