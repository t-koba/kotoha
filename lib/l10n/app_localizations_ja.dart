// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get appTitle => 'ことは | Kotoha';

  @override
  String get workspaceTitle => 'テキスト作業';

  @override
  String get translationEditingNotice =>
      '訳文を手入力するか、利用可能な場合は端末上で翻訳できます。生成された訳文は使用前に確認してください。';

  @override
  String get manualEditingNotice => '原文と手入力した訳文を並べて作業できます。自動翻訳は行いません。';

  @override
  String get temporaryDraftNotice => 'この下書きは一時的なものです。このアプリには保存されません。';

  @override
  String get temporaryDraftSaveAvailableNotice => 'この下書きは、保存するまで一時的なものです。';

  @override
  String get inactiveDraftNotice => '下書きはメモリ内にのみ保持され、Kotohaが非アクティブの間は非表示です。';

  @override
  String get androidImePersonalizedLearning => 'Androidキーボードの個人学習を許可';

  @override
  String get androidImePersonalizedLearningDescription =>
      '各セッションの初期設定では無効です。設定変更は次にテキスト欄へフォーカスしたときに反映されます。有効にすると、Androidの入力方法に入力履歴やユーザー辞書などの個人データの更新を許可します。実際の動作はキーボード側で管理されます。';

  @override
  String get externalKeyboardPrivacyNotice =>
      'このプラットフォームでは、ことはからキーボードの学習を制御できません。入力方法のプライバシー設定をご確認ください。';

  @override
  String get sourceLanguage => '原文の言語';

  @override
  String get sourceLanguageHint => '例: ja';

  @override
  String get sourceText => '原文';

  @override
  String get translations => '訳文';

  @override
  String get clipboardNotice =>
      'コピーした訳文はOSのクリップボードに渡され、OSやクリップボード機能によって参照・保持・共有される場合があります。';

  @override
  String get exportTranslationNotice =>
      '書き出しでは、選択した訳文だけを選んだファイルに保存します。作業内容全体や他の下書きは保存されません。';

  @override
  String get addTranslation => '訳先を追加';

  @override
  String get targetLanguage => '訳先の言語';

  @override
  String get targetLanguageHint => '例: en';

  @override
  String targetLanguageNumber(int number) {
    return '$number件目の訳先の言語';
  }

  @override
  String translationNeedsReview(int number) {
    return '$number件目の訳文は要確認です';
  }

  @override
  String get f01EnJaReviewNote =>
      '限定的な評価の所見：英日テスト用例で固有名詞のパターンが照合できませんでした。名前を原文と照合してください。この所見はこの訳の誤りを示すものでも、全体品質を測るものでもありません。';

  @override
  String get f01JaEnReviewNote =>
      '限定的な評価の所見：日英テスト用例で比較表現と禁止表現のパターンが照合できませんでした。原文と照合してください。この所見はこの訳の誤りを示すものでも、全体品質を測るものでもありません。';

  @override
  String get segmentTranslationButton => '段落ごと';

  @override
  String get segmentTranslationTitle => '段落ごとに翻訳';

  @override
  String get segmentTranslationApply => '段落を反映';

  @override
  String segmentTranslationNumber(int number) {
    return '段落$number';
  }

  @override
  String get segmentTranslationUnaligned =>
      '現在の訳文は原文の段落に分けられませんでした。先頭の段落にそのまま残しています。';

  @override
  String get segmentTranslationSingle => '原文は1つの段落だけです。';

  @override
  String get segmentTranslationTooLarge => '原文が大きすぎるため、段落ごとの編集はできません。';

  @override
  String get segmentTranslationChanged =>
      '原文または訳文が変更されました。閉じる前に編集内容をコピーし、段落編集を開き直してください。';

  @override
  String get markReviewed => '確認済みにする';

  @override
  String get reviewOutputTitle => '訳文の確認が必要です';

  @override
  String get reviewOutputQuestion => '確認が必要な訳文を含めたまま続けますか？';

  @override
  String get continueAnyway => 'このまま続ける';

  @override
  String copyTranslationNumber(int number) {
    return '$number件目の訳文をコピー';
  }

  @override
  String exportTranslationNumber(int number) {
    return '$number件目の訳文を書き出す';
  }

  @override
  String removeTranslationNumber(int number) {
    return '$number件目の訳先を削除';
  }

  @override
  String get removeTranslationTitle => '訳文を削除しますか？';

  @override
  String get removeTranslationQuestion => 'この訳文の言語とテキストを作業スペースから削除しますか？';

  @override
  String get translationRemoved => '訳文を削除しました。';

  @override
  String get undoTranslationRemoval => '削除を元に戻す';

  @override
  String get dismissTranslationRemoval => '元に戻す操作を閉じる';

  @override
  String get removeTranslationConfirm => '削除';

  @override
  String get removeTranslationCancel => '保持する';

  @override
  String translationNumber(int number) {
    return '$number件目の訳文欄';
  }

  @override
  String get emptyTranslationNotice => 'コピーする訳文を入力してください';

  @override
  String get clipboardFailureNotice => 'クリップボードにコピーできませんでした';

  @override
  String get clipboardNulNotice =>
      'WindowsのクリップボードではNUL文字を貼り付けできません。訳文を書き出してください。';

  @override
  String get copiedTranslationNotice => '訳文をコピーしました';

  @override
  String get emptyTranslationExportNotice => '書き出す訳文を入力してください';

  @override
  String get exportFailureNotice => '訳文を書き出せませんでした';

  @override
  String get exportedTranslationNotice => '訳文を書き出しました';

  @override
  String get workspaceExportFailureNotice => '作業内容を書き出せませんでした';

  @override
  String get copyWorkspace => '作業内容をコピー';

  @override
  String get copyWorkspaceNotice =>
      'コピーすると原文とすべての訳文、用語集がOSのクリップボードに渡され、OSやクリップボード機能によって参照・保持・共有される場合があります。アプリ内の作業内容は一時的なままです。';

  @override
  String get emptyWorkspaceCopyNotice => 'コピーする原文または訳文を入力してください。';

  @override
  String get copiedWorkspaceNotice => '作業内容をコピーしました。';

  @override
  String get restoreWorkspace => '作業内容を復元';

  @override
  String get restoreWorkspaceNotice =>
      '復元すると現在のKotoha v4作業ファイルだけを読み込み、原文、訳文、用語集を置き換えます。';

  @override
  String get restoreWorkspaceTitle => '現在の作業内容を置き換えますか？';

  @override
  String get restoreWorkspaceQuestion =>
      '復元するとこのセッションの原文の言語、原文、すべての訳文が置き換わります。続けますか？';

  @override
  String get restoreWorkspaceReplace => '作業内容を置き換える';

  @override
  String get restoredWorkspaceNotice => '作業内容を復元しました。';

  @override
  String get restoreWorkspaceFailureNotice => '作業内容を復元できませんでした。';

  @override
  String get restoreWorkspaceUnsupportedNotice =>
      'このファイルは現在のKotoha v4作業エクスポートとして読み取れません。選択したファイルは変更していません。';

  @override
  String get restoreWorkspaceTooLargeNotice =>
      'このファイルは大きすぎて復元できません。小さい作業エクスポートを選んでください。';

  @override
  String get restoreWorkspaceUnsupportedTypeNotice =>
      '復元するには.txt、.md、.markdownファイルを選んでください。';

  @override
  String get restoreWorkspaceChangedNotice =>
      '復元中に作業内容が変更されました。編集内容は保持されています。もう一度「作業内容を復元」を選んで再試行してください。';

  @override
  String get restoreWorkspaceSurrogatesTitle => 'エクスポート内の孤立したサロゲート';

  @override
  String get restoreWorkspaceSurrogatesQuestion =>
      'このエクスポートには対になっていないUTF-16サロゲートが含まれています。編集前にU+FFFDへ置き換えます。エクスポートしたファイルは変更されません。続けますか？';

  @override
  String get exportWorkspace => '作業内容を書き出す';

  @override
  String get exportWorkspaceNotice =>
      '書き出しでは、原文とすべての訳文、用語集を選んだ一つのファイルに保存します。作業内容は一時的なままです。';

  @override
  String get emptyWorkspaceExportNotice => '書き出す原文または訳文を入力してください。';

  @override
  String get exportedWorkspaceNotice => '作業内容を書き出しました。';

  @override
  String get workspaceExportTooLargeTitle => '復元できないファイルを保存しますか？';

  @override
  String get workspaceExportTooLargeQuestion =>
      'この作業内容はKotohaで復元できるサイズを超えています。UTF-8テキストとしては保存できますが、復元では読み込めません。続けますか？';

  @override
  String get workspaceExportTooLargeContinue => 'それでも保存';

  @override
  String get exportedWorkspaceTooLargeNotice =>
      'テキストとして保存しましたが、Kotohaでは復元できません。';

  @override
  String get exportOverwriteTitle => '既存のファイルを上書きしますか？';

  @override
  String get exportOverwriteQuestion =>
      '選択した場所にはすでにファイルがあります。書き出すとそのファイルを上書きします。続けますか？';

  @override
  String get exportFileButton => '書き出す';

  @override
  String get licenses => 'ライセンス';

  @override
  String get uiLanguage => '表示言語';

  @override
  String get japanese => '日本語';

  @override
  String get english => 'English';

  @override
  String get importSource => 'テキストを読み込む';

  @override
  String get imageTextImportButton => '画像の文字を認識';

  @override
  String get replaceSourceTitle => '原文を置き換えますか？';

  @override
  String get replaceSourceQuestion => '現在の原文を読み込んだテキストで置き換えます。訳文は変更されません。';

  @override
  String get cancelImport => 'キャンセル';

  @override
  String get replaceSource => '置き換える';

  @override
  String get pdfReadingOrderTitle => 'PDFの読み順を確認';

  @override
  String get pdfReadingOrderDescription =>
      '推定された順序は誤っている場合があります。原文の文言は変更せず、ページ内のテキスト領域を並べ替えられます。画像だけのページはOCRで編集可能な文字を追加するまでマークされます。';

  @override
  String pdfReadingOrderPage(int number) {
    return '$numberページ';
  }

  @override
  String pdfReadingOrderRegion(int page, int region) {
    return '$pageページ、領域$region';
  }

  @override
  String get pdfReadingOrderOcrNeeded => 'テキスト層がありません。このページにはOCRが必要です。';

  @override
  String get pdfReadingOrderRecognizePage => 'この端末でページを認識';

  @override
  String get pdfReadingOrderOcrWorking => '認識中…';

  @override
  String get pdfReadingOrderOcrUnavailable => 'このワークフローではページのOCRを利用できません。';

  @override
  String get pdfReadingOrderOcrFailed => 'このページを認識できませんでした。原文は変更されていません。';

  @override
  String get pdfReadingOrderMoveUp => '領域を上へ移動';

  @override
  String get pdfReadingOrderMoveDown => '領域を下へ移動';

  @override
  String get pdfReadingOrderUse => 'この順序で読み込む';

  @override
  String get pdfTranslationNoTextLayer =>
      'このPDFには翻訳できるテキスト層がありません。画像だけのページにはOCRが必要ですが、この手順では利用できません。';

  @override
  String get importFailureNotice =>
      '読み込めませんでした。UTF-8の.txt、.md、.markdown、.srt、.vtt、.docx、.odt、.ods、.odp、.html、.htm、.epub、.pptx、.xlsx、.pdf、.json、.csv、.tsv、.xmlファイルを選択してください。';

  @override
  String get importSourceTooLargeNotice =>
      'この入力は大きすぎて読み込めません。小さいUTF-8テキストを選んでください。';

  @override
  String get importSourceChangedNotice =>
      '読み込み中に原文が変更されました。編集内容は保持されています。再度読み込んでください。';

  @override
  String get imageTextLanguageUnavailableNotice =>
      'このシステムにインストールされている画像認識の対応言語では、この原文言語コードを利用できません。';

  @override
  String get imageTextNoTextNotice => '文字を認識できませんでした。作業内容は変更されていません。';

  @override
  String get imageTextFailureNotice => '画像の文字を認識できませんでした。作業内容は変更されていません。';

  @override
  String get imageTextTooLargeNotice => 'この画像は大きすぎて認識できません。小さい画像を選んでください。';

  @override
  String get imageTextChangedNotice =>
      '認識中に原文または原文言語が変更されました。編集内容は保持されています。もう一度お試しください。';

  @override
  String get audioTextImportButton => '音声・動画を文字起こし';

  @override
  String get audioSubtitleImportButton => 'タイム付き字幕に文字起こし';

  @override
  String get audioSubtitleTimingUnavailableNotice =>
      '字幕に利用できる音声の時刻情報がありません。原文の下書きは変更されていません。「音声・動画を文字起こし」から通常のテキストとして取り込んでください。';

  @override
  String get audioFileTextImportButton => '音声ファイルを文字起こし';

  @override
  String get audioTextCancelButton => '文字起こしをキャンセル';

  @override
  String get audioTextLanguageUnavailableNotice =>
      'この端末の音声認識では、この原文言語コードを利用できません。';

  @override
  String get audioTextUnavailableNotice =>
      'この言語では端末上の音声認識を利用できません。ネットワーク認識には切り替えません。';

  @override
  String get audioTextPermissionNotice =>
      'このファイルの文字起こしには音声認識の許可が必要です。作業内容は変更されていません。';

  @override
  String get audioTextNoSpeechNotice => '音声を認識できませんでした。作業内容は変更されていません。';

  @override
  String get audioTextTooLargeNotice => '16 MiB以下、5分以内のファイルを選んでください。';

  @override
  String get audioTextFailureNotice => '音声を文字起こしできませんでした。作業内容は変更されていません。';

  @override
  String get audioTextChangedNotice =>
      '文字起こし中に原文または言語が変更されました。編集内容は保持されています。もう一度お試しください。';

  @override
  String get reviewModelTerms => 'モデルパッケージの利用条件を確認';

  @override
  String get modelFolderProviderNotice =>
      'Android が書き込みも許可する場合がありますが、ことははこのフォルダーを読み取るだけです。選択時や読み取り時にプロバイダーがファイルをダウンロードしたり一時保存したりすることがあります。';

  @override
  String get modelTrustUnavailable =>
      'このビルドには有効な信頼済みモデルmanifest署名鍵がないため、パッケージを確認できません。';

  @override
  String modelTermsTitle(Object name) {
    return '$name の利用条件';
  }

  @override
  String get modelRuntimeDisabled =>
      '利用条件に同意しても、モデルはインストールされません。翻訳には別途許可が必要です。';

  @override
  String get modelUserLocalProvenance =>
      'このローカルパッケージは、ことはでは個人利用に限ります。発行者の署名は検証していません。ハッシュの一致は発行者の身元、利用権、翻訳品質を保証しません。';

  @override
  String modelLocalDeclaredPublisher(String publisher) {
    return 'ローカルの利用条件ファイルが示す発行者（未認証）: $publisher';
  }

  @override
  String modelCoveredFiles(String id, int count) {
    return '$id の対象ファイルを表示（$count件）';
  }

  @override
  String modelCoveredFilesTitle(String id) {
    return '$id の対象として宣言されたファイル（パッケージ内の相対パス）';
  }

  @override
  String get modelUsageRequirements => '利用要件';

  @override
  String get modelAttributions => '必要な帰属表示';

  @override
  String get modelAccept => 'このセッションで同意';

  @override
  String get modelDecline => '同意しない';

  @override
  String get modelTermsDeclined => '利用条件に同意しませんでした。承認は記録されていません。';

  @override
  String get modelConsentSessionOnly => 'このセッションに限り利用条件に同意しました。翻訳には別途許可が必要です。';

  @override
  String get modelPackageFailure => 'パッケージを安全に検証できませんでした。';

  @override
  String get modelIntegrityOnly =>
      'SHA-256ハッシュは読み込んだファイルがマニフェストと一致することを確認します。署名検証により、配備時に信頼設定された鍵がマニフェストに署名したことを確認します。発行者の法的身元、ライセンス承認、利用権、実行準備状況、モデル品質を確認するものではありません。';

  @override
  String modelPackageId(String id) {
    return 'パッケージID: $id';
  }

  @override
  String modelDeclaredPublisher(String publisher) {
    return 'マニフェストの発行者申告（配備時の信頼鍵設定と一致）: $publisher';
  }

  @override
  String modelAllTermsVerified(int count) {
    return '宣言された利用条件ファイル$count件すべてを検証してから表示しています。';
  }

  @override
  String get modelDeclaredCapabilitiesTitle => '宣言された機能（未検証）';

  @override
  String modelDeclaredCapability(String id) {
    return '宣言された機能（未検証）: $id';
  }

  @override
  String modelDeclaredExecutor(String engine, String adapter) {
    return '宣言された実行エンジンとアダプター（未検証）: $engine / $adapter';
  }

  @override
  String modelDeclaredTaskTypes(String input, String output) {
    return '宣言された入出力の種類（未検証）: $input → $output';
  }

  @override
  String modelDeclaredTaskLanguages(String source, String target) {
    return '宣言された言語（未検証、所属だけでは経路にならない）: 入力 $source、出力 $target';
  }

  @override
  String modelDeclaredTaskScripts(String scripts) {
    return '宣言された文字体系（未検証）: $scripts';
  }

  @override
  String modelDeclaredRouteProvider(String source, String target) {
    return '宣言された経路（未検証、提供者申告）: $source → $target';
  }

  @override
  String modelDeclaredRouteEvaluation(String source, String target) {
    return '宣言された経路（未検証、評価申告・実測ではない）: $source → $target';
  }

  @override
  String modelDeclaredRouteUser(String source, String target) {
    return '宣言された経路（未検証、利用者申告）: $source → $target';
  }

  @override
  String get modelDeclaredCapabilitiesNote =>
      '宣言された機能はマニフェストの申告のみです。検証済みの対応、利用可能性、品質、実行認可を意味しません。';

  @override
  String get modelDeclaredResourcesTitle => '宣言されたリソース要件（未検証）';

  @override
  String modelDeclaredStorageBytes(int bytes) {
    return 'マニフェスト記載ファイルの申告合計: $bytes バイト';
  }

  @override
  String modelDeclaredPeakHostBytes(int bytes) {
    return 'マニフェスト申告のピークホストメモリ: $bytes バイト';
  }

  @override
  String modelDeclaredPeakAcceleratorBytes(int bytes) {
    return 'マニフェスト申告のピークアクセラレータメモリ: $bytes バイト';
  }

  @override
  String get modelDeclaredResourcesBasisDeclared =>
      'マニフェストのリソース基準: 宣言値（独自に検証していません）。';

  @override
  String get modelDeclaredResourcesBasisMeasured =>
      'マニフェストは実測に基づくと申告していますが、ことはは実測も検証もしていません。';

  @override
  String get modelDeclaredResourcesNote =>
      'リソース値はマニフェスト申告であり、独自に検証されておらず、端末適合性を示しません。容量はマニフェスト記載ファイルの合計です。マニフェスト、署名、アプリメタデータは含まないため、アプリ内コピー全体の容量ではありません。';

  @override
  String modelSessionActive(Object id) {
    return 'このセッションに限り、$id の利用条件に同意しました。';
  }

  @override
  String modelTranslationDirections(Object routes) {
    return '端末上の翻訳（原文 → 訳文）：$routes';
  }

  @override
  String get allowModelRuntimeUse => '端末上での翻訳を許可';

  @override
  String allowModelRuntimeUseBody(Object id) {
    return '翻訳を依頼したときに $id の使用を許可しますか？原文を端末上で処理します。用語集からは、翻訳する部分に含まれ（大文字と小文字は区別しません）、この翻訳方向の訳語がある項目だけを使用します。ネットワーク経由では送信しません。許可はいつでも取り消せます。このセッションが終了すると許可は失効します。';
  }

  @override
  String get revokeModelRuntimeUse => '翻訳の許可を取り消す';

  @override
  String get modelRuntimeUseActive =>
      'このセッションで確認済みのモデルによる端末上での翻訳が許可されています。下からいつでも取り消せます。';

  @override
  String get batterySaverPolicyTitle => 'バッテリー セーバー中は新しい翻訳呼び出しを一時停止';

  @override
  String get batterySaverPolicyDescription =>
      'オフの場合は、Androidのバッテリー セーバー中でも依頼した翻訳を実行できます。オンの場合は、バッテリー セーバーまたはこの設定をオフにするまで新しい呼び出しを止めます。実行中の呼び出しは完了まで続き、このセッション内の選択はモデルを変更せず、消費電力を測定するものではありません。';

  @override
  String get batterySaverPolicyEnforced =>
      'このビルドではAndroidのバッテリー セーバー中、新しい翻訳呼び出しを一時停止します。この設定は変更できません。';

  @override
  String get batterySaverTranslationPausedNotice =>
      'Androidのバッテリー セーバー中のため翻訳を一時停止しています。バッテリー セーバーをオフにするか、可能な場合はこの設定をオフにしてから、もう一度実行または再開してください。';

  @override
  String get replaceTranslationTitle => 'この訳文を置き換えますか？';

  @override
  String get replaceTranslationQuestion =>
      '翻訳が完了すると、このカードの現在の訳文は編集した部分も含めて新しい訳文に置き換わります。';

  @override
  String get translateOnDevice => '端末上で翻訳';

  @override
  String get cancelTranslation => '翻訳をキャンセル';

  @override
  String get translateInterrupted =>
      'Kotohaがバックグラウンドに移ったため、翻訳を中止しました。アプリを開いたまま、もう一度お試しください。';

  @override
  String get translateOutputIncomplete => 'モデルの出力が不完全か無効です。原文の表現を変えてお試しください。';

  @override
  String get translateOnDeviceTooLong =>
      '原文と用語集の合計が翻訳の上限を超えています。原文を短くするか用語を減らしてください。';

  @override
  String get translateModelReadFailed =>
      '保存済みモデルを開くか検証することができませんでした。繰り返し失敗する場合は、セッションの同意を解除し、コピーを削除して元のフォルダーから再度コピーしてください。';

  @override
  String get translateResourcesExhausted =>
      '端末のリソースが不足しています。他のアプリを閉じるか、原文を短くしてお試しください。';

  @override
  String get translateOnDeviceUnavailable => '端末上での翻訳は利用できません。';

  @override
  String get modelReleaseFailed =>
      '翻訳モデルを解放できませんでした。未保存の作業をコピーし、ことはを強制停止してから開き直すと、モデルを再び使用できます。';

  @override
  String get translateOnDeviceFailed => '端末上での翻訳に失敗しました。';

  @override
  String get batchTitle => '資料の一括処理';

  @override
  String get batchNotice =>
      '一括処理の資料、進捗、出力はメモリ内だけに保持され、ワークスペースとは一緒に保存されません。資料は原文の言語、1件目の訳文の訳先言語、用語集を使って1件ずつ順番に翻訳されます。';

  @override
  String get addBatchDocument => '資料を追加';

  @override
  String get clearBatch => '一括処理をクリア';

  @override
  String get startBatch => '一括処理を開始';

  @override
  String get stopBatch => '一括処理を停止';

  @override
  String get resumeBatch => '一括処理を再開';

  @override
  String batchProgress(int completed, int total) {
    return '$total件中$completed件完了';
  }

  @override
  String batchDocumentNumber(int number) {
    return '資料 $number';
  }

  @override
  String get batchStatusWaiting => '待機中';

  @override
  String get batchStatusTranslating => '翻訳中';

  @override
  String get batchStatusCompleted => '完了';

  @override
  String get batchStatusStopped => '停止中';

  @override
  String get batchStatusFailed => '失敗';

  @override
  String get batchOutputNeedsReview => '出力は要確認です';

  @override
  String get batchEmptyDocumentNotice => '選択した資料は空です。';

  @override
  String get batchIdentityChangedNotice =>
      '原文の言語、訳先の言語、用語集、またはモデルが変わりました。一括処理を再開するには元に戻すか、一括処理をクリアしてやり直してください。';

  @override
  String get exportedBatchDocumentNotice => '資料の出力を書き出しました。';

  @override
  String get clearModelConsent => 'セッションの同意を解除';

  @override
  String get modelConsentCleared => 'セッションの同意を解除しました。承認は保持されていません。';

  @override
  String get modelReleaseFailure => '一時フォルダーのアクセスを解除できませんでした。セッションの同意を解除しました。';

  @override
  String get copyModelPackage => 'モデルパッケージをコピー';

  @override
  String get modelCopyConsentTitle => 'このモデルパッケージをアプリにコピーしますか？';

  @override
  String modelCopyConsent(int bytes) {
    return '同じフォルダーをもう一度選んでください。ことははマニフェストと利用条件（署名付きの場合は署名も）を再確認し、パッケージ全体を検証して端末上のアプリ専用ストレージにコピーします。マニフェスト記載ファイルの申告合計: $bytes バイト。これは一覧にあるファイルのみの合計で、マニフェスト、署名、アプリメタデータを含みません。アプリ内コピー全体の容量や端末適合性を示すものではありません。コピーはセッション終了後も残りますが、同意は保持されません。コピーだけでは翻訳は許可されません。';
  }

  @override
  String get modelCopyChanged =>
      '選択したパッケージは、このセッションで同意したものと異なります。コピーは行われませんでした。';

  @override
  String get modelCopyPolicyUnavailable =>
      '現在のモデルファイルポリシーではコピーできません。フォルダーは選択されず、コピーも開始されていません。';

  @override
  String get modelCopyFailure => 'モデルのコピーに失敗したか、キャンセルされました。';

  @override
  String get modelCopySuccess =>
      'モデルパッケージをアプリ専用ストレージにコピーしました。翻訳の許可設定は変更されていません。';

  @override
  String get modelCopyReleaseFailure =>
      'パッケージはコピーされましたが、フォルダーへの一時アクセスを解除できませんでした。';

  @override
  String get storedModelPackages => '保存済みモデルパッケージ';

  @override
  String modelManifestDigest(String digest) {
    return 'マニフェスト SHA-256（パッケージ識別子のみ）: $digest';
  }

  @override
  String get modelStoredListFailure => '保存済みモデルパッケージの一覧を表示できませんでした。';

  @override
  String get modelStoredUnsupportedFormat =>
      '保存済みモデルパッケージは、サポートされていない以前の開発版形式です。データは変更していません。復旧を手配する前にアプリデータを消去しないでください。';

  @override
  String get modelStoredEmpty => '保存済みのモデルパッケージはありません。';

  @override
  String get modelStoredEnd => 'これ以上、保存済みのモデルパッケージはありません。';

  @override
  String get modelStoredFirstPage => '最初のページ';

  @override
  String get modelStoredNextPage => '次のページ';

  @override
  String get reviewStoredModel => '利用条件をオフラインで確認';

  @override
  String get deleteStoredModel => 'コピーを削除';

  @override
  String get modelDeleteTitle => '保存済みモデルパッケージを削除しますか？';

  @override
  String modelDeleteConfirmation(String id, String manifestDigest) {
    return 'モデル $id のマニフェスト SHA-256 $manifestDigest に該当するアプリ内コピーを削除しますか？元のフォルダーには影響しません。';
  }

  @override
  String get modelDeleteFailure => '保存済みモデルパッケージを削除できませんでした。';

  @override
  String get modelDeleteSuccess => '保存済みモデルパッケージを削除しました。';

  @override
  String get modelDeleteInUse =>
      'このモデルパッケージは使用中、またはジョブから参照されています。保存済みのコピーは削除されませんでした。';

  @override
  String get verifyModelFiles => 'モデルファイルを検証';

  @override
  String get modelIntegrityConsentTitle => '宣言されたモデルファイルを読み取ってハッシュ化しますか？';

  @override
  String get modelIntegrityConsent =>
      '続行すると、ことははパッケージフォルダーの選択を求め、マニフェストと利用条件を読み取り、宣言されたモデルファイルをその場でストリーミングしてSHA-256ハッシュを計算します。このセッションですでに確認したパッケージの場合は、マニフェストと利用条件をこのセッションの確認内容とも照合します。モデルファイルのバイト列はアプリにコピー・保存しません。この確認だけでは翻訳は許可されません。ハッシュが一致しても、出所・真正性・ライセンス上の権利を証明するものではありません。';

  @override
  String get modelIntegrityConfirm => '読み取ってハッシュ化';

  @override
  String get cancelModelCheck => 'モデルの検証をキャンセル';

  @override
  String get cancelModelCopy => 'モデルのコピーをキャンセル';

  @override
  String get modelIntegrityCancel => 'キャンセル';

  @override
  String get modelIntegritySuccess =>
      '申告されたモデルファイルのハッシュがマニフェストと一致しました。この確認だけでは翻訳は許可されません。';

  @override
  String get modelIntegrityFailure => 'モデルファイルの検証に失敗したか、検証がキャンセルされました。';

  @override
  String get modelBindingActive => '検証したファイルは、このセッションで確認したモデルと一致しました。';

  @override
  String get modelBindingFailed => '検証したファイルを、このセッションで確認したモデルに関連付けられませんでした。';

  @override
  String get modelBindingInUse =>
      'このモデルは使用中です。このセッションの同意内容は変更されていません。処理が終了してからもう一度お試しください。';

  @override
  String get documentOutline => '原文の構成';

  @override
  String get documentOutlineTruncated => '構成は原文の先頭のみを表示します。全文は引き続き編集できます。';

  @override
  String get documentOutlineEmpty => '原文にはまだブロックがありません。';

  @override
  String get documentOutlineUntitled => '（空のブロック）';

  @override
  String get documentOutlineSearch => '構成を検索';

  @override
  String get documentOutlineSearchHint => '構成の項目を絞り込む';

  @override
  String get documentOutlineNoMatches => '検索に一致する構成の項目はありません。';

  @override
  String get documentOutlineMatchesTruncated => '一致する構成の項目は最初の200件のみ表示します。';

  @override
  String get documentOutlineEntriesTruncated =>
      '構成の項目は最初の200件のみ表示します。全文は引き続き編集できます。';

  @override
  String get documentFormatSupport => 'テキスト形式の対応範囲';

  @override
  String get documentFormatSupportHandled => 'ローカルで認識: 見出し、段落、リスト項目、コードブロック。';

  @override
  String get documentFormatSupportPreserved =>
      '原文のテキストとブロックの正確な範囲は編集可能なまま維持し、出力はプレーンテキストです。';

  @override
  String get documentFormatSupportReview =>
      'インライン装飾、数字、リンク、プレースホルダーは変換しません。手動で確認してください。';

  @override
  String get documentReviewLabel => '確認:';

  @override
  String get documentReviewNumber => '数字';

  @override
  String get documentReviewLink => 'リンク';

  @override
  String get documentReviewPlaceholder => 'プレースホルダー';

  @override
  String get documentReviewCode => 'コード';

  @override
  String documentReviewNumberNamed(String token) {
    return '数字 $token';
  }

  @override
  String documentReviewLinkNamed(String token) {
    return 'リンク $token';
  }

  @override
  String documentReviewPlaceholderNamed(String token) {
    return 'プレースホルダー $token';
  }

  @override
  String documentReviewCodeNamed(String token) {
    return 'コード $token';
  }

  @override
  String documentReviewHeadingLevel(String level) {
    return '見出しレベル $level';
  }

  @override
  String get documentReviewListItem => 'リスト項目';

  @override
  String get documentReviewCodeBlock => 'コードブロック';

  @override
  String get documentReviewTabSeparator => 'タブ区切り';

  @override
  String structureReviewHint(String details) {
    return '確認: 原文にある $details が訳文にありません。';
  }

  @override
  String get documentOutlineReviewOnly => '確認が必要な項目のみ';

  @override
  String get documentOutlineNoReviewMatches => 'ローカルで確認が必要な構成の項目はありません。';

  @override
  String get findReplaceTitle => '検索と置換';

  @override
  String get findReplaceShortcut => 'Ctrl+F / ⌘+F';

  @override
  String get findTarget => '検索対象';

  @override
  String get findSourceTarget => '原文';

  @override
  String findTranslationTarget(int number) {
    return '$number件目の訳文';
  }

  @override
  String get findQuery => '検索語';

  @override
  String get findReplacement => '置換後の文字列';

  @override
  String get findLiteralNotice => '検索はリテラル一致で大文字と小文字を区別します。下書きはメモリ内に保持されます。';

  @override
  String get findNextButton => '次を検索';

  @override
  String get replaceButton => '置換';

  @override
  String get replaceAllButton => 'すべて置換';

  @override
  String get findMatchFound => '一致する文字列が見つかりました。';

  @override
  String get findNoMatch => '一致する文字列はありません。';

  @override
  String get findSelectionMismatch => '置換するには、一致する文字列を選択してください。';

  @override
  String findReplacedCount(int count) {
    return '$count件を置換しました。';
  }

  @override
  String get findLimitExceeded =>
      '置換後のテキストがエディターの上限を超えるため、置換しませんでした。テキストは変更されていません。';

  @override
  String get structuredJsonTitle => 'JSONの文字列値';

  @override
  String structuredJsonAvailable(int count) {
    return '$count件の文字列値が見つかりました。';
  }

  @override
  String get structuredJsonInvalid => '原文は有効なJSONではありません。値を編集する前に原文を修正してください。';

  @override
  String get structuredJsonTooLarge => '原文が大きすぎてJSONエディターで編集できません。短くしてください。';

  @override
  String get structuredJsonTooMany => '文字列値が多すぎるため、ここでは編集できません。原文を短くしてください。';

  @override
  String get structuredCsvTitle => '表のセル（CSV/TSV）';

  @override
  String structuredCsvAvailable(int count) {
    return '$count件のセルが見つかりました。';
  }

  @override
  String get structuredCsvInvalid => '原文が正しい表ではありません。セルを編集する前に引用符と列数を直してください。';

  @override
  String get structuredCsvTooLarge => '表の編集には原文が大きすぎます。短くしてからセルを編集してください。';

  @override
  String get structuredCsvTooMany =>
      'セルが多すぎるためここでは編集できません。原文を短くしてからセルを編集してください。';

  @override
  String structuredCsvCellLabel(int row, String name) {
    return '行 $row · $name';
  }

  @override
  String structuredCsvColumnLabel(int column) {
    return '列 $column';
  }

  @override
  String get structuredCsvOpen => '表として編集';

  @override
  String get structuredXmlTitle => 'XMLの値';

  @override
  String structuredXmlAvailable(int count) {
    return '$count件の値が見つかりました。';
  }

  @override
  String get structuredXmlInvalid => '原文が正しいXMLではありません。値を編集する前にマークアップを直してください。';

  @override
  String get structuredXmlTooLarge => 'XMLの編集には原文が大きすぎます。短くしてから値を編集してください。';

  @override
  String get structuredXmlTooMany => '値が多すぎるためここでは編集できません。原文を短くしてから値を編集してください。';

  @override
  String get structuredXmlOpen => 'XMLの値を編集';

  @override
  String get structuredEmptyHint => '訳文（空欄なら原文のまま）';

  @override
  String get structuredWriteFailed =>
      'このテキストは文書に書き戻せません。形式が表せない文字を削除してからやり直してください。';

  @override
  String get structuredApply => '訳文を適用';

  @override
  String get structuredApplied => '訳文を原文に適用しました。';

  @override
  String get saveWorkspace => '作業内容を保存';

  @override
  String get saveWorkspaceNotice =>
      '保存すると原文とすべての訳文をこのデバイスの保護ストアに暗号化して保存します。開けるのはこのデバイスのみです。';

  @override
  String get savedEarlierWorkspaceNotice =>
      '変更前の作業内容を保存しました。最新の編集内容を含めるには、もう一度保存してください。';

  @override
  String get savedWorkspaceNotice => '作業内容を保存しました。';

  @override
  String get saveWorkspaceFailureNotice => '作業内容を保存できませんでした。';

  @override
  String get draftSaveUnavailableNotice => '暗号化保存を利用できません。作業内容は一時的なままです。';

  @override
  String get draftRestoreFailureNotice => '保存された作業内容を復元できませんでした。';

  @override
  String get draftUnsupportedFormatNotice =>
      '保存された作業内容は、このビルドが対応していない形式です。保存データは変更していません。作成元のビルドでエクスポートしてください。';

  @override
  String get restoredDraftNotice => '保存された下書きから作業内容を復元しました。';

  @override
  String get clearEditedBatchTitle => '編集したバッチ結果をクリアしますか？';

  @override
  String get clearEditedBatchQuestion =>
      '編集したバッチ結果は一時的なデータです。クリアすると失われます。残す場合は、先に書き出してください。';

  @override
  String get batchOutputExitQuestion =>
      '編集したバッチ結果は保存済みの作業内容には含まれず、終了すると失われます。残す場合は、先に書き出してください。';

  @override
  String get saveWorkspaceDiscardBatchExit => '作業内容を保存し、バッチ編集を破棄して終了';

  @override
  String get discardWorkspaceBatchExit => '作業内容とバッチ編集を破棄';

  @override
  String get discardBatchAndExit => 'バッチ編集を破棄して終了';

  @override
  String get unsavedWorkspaceTitle => '未保存の編集があります';

  @override
  String get unsavedWorkspaceQuestion => '保存していない編集は、終了すると失われます。';

  @override
  String get saveAndExit => '保存して終了';

  @override
  String get discardWorkspace => '破棄して終了';

  @override
  String get draftLoadConflictTitle => '編集中の内容と保存済みの作業内容が見つかりました';

  @override
  String get draftLoadConflictQuestion =>
      '現在の編集内容を保持しますか、それとも保存済みの作業内容で置き換えますか？現在の編集内容を保持した場合、保存するまでは保存済みの内容は変わりません。';

  @override
  String get draftLoadConflictKeepCurrent => '現在の編集内容を保持';

  @override
  String get draftLoadConflictUseSaved => '保存済みの作業内容を使う';

  @override
  String get draftLoadConflictKeptNotice =>
      '現在の編集内容を保持しました。保存すると保存済みの内容を置き換えます。';

  @override
  String get draftPendingTitle => '未完了の保存があります';

  @override
  String get draftPendingQuestion =>
      '中断された保存が見つかりました。再開、破棄、または後で回復するために保持できます。';

  @override
  String get draftResumePending => '再開';

  @override
  String get draftDiscardPending => '破棄';

  @override
  String get draftPreservePending => '後で使うために保持';

  @override
  String get draftRecoveryFailureNotice => '未完了の保存を処理できませんでした。編集中の内容は保持されています。';

  @override
  String get exportBackup => '暗号化バックアップを書き出す';

  @override
  String get exportBackupNotice =>
      '暗号化バックアップをファイルに書き出します。作業内容は一時的なままです。パスフレーズは復旧できないため大切に保管してください。';

  @override
  String get restoreBackup => '暗号化バックアップを復元';

  @override
  String get restoreBackupNotice => '暗号化バックアップファイルを読み込み、現在の原文と訳文を置き換えます。';

  @override
  String get backupPassphraseTitle => 'バックアップのパスフレーズ';

  @override
  String get backupPassphraseQuestion => 'バックアップのパスフレーズを入力します。アプリには保存されません。';

  @override
  String get backupPassphraseLabel => 'パスフレーズ';

  @override
  String get backupPassphraseConfirm => '続ける';

  @override
  String get emptyBackupExportNotice => 'バックアップするには原文または訳文を入力してください。';

  @override
  String get exportedBackupNotice => '暗号化バックアップを書き出しました。';

  @override
  String get backupExportFailureNotice => '暗号化バックアップを書き出せませんでした。';

  @override
  String get restoredBackupNotice => '暗号化バックアップを復元しました。';

  @override
  String get restoreBackupFailureNotice => '暗号化バックアップを復元できませんでした。';

  @override
  String get backupUnavailableNotice => '暗号化バックアップはこのデバイスでは利用できません。';

  @override
  String get glossaryTitle => '用語集';

  @override
  String get glossaryAdd => '用語を追加';

  @override
  String get glossaryEdit => '用語を編集';

  @override
  String get glossaryEmpty => '用語はまだありません。用語を追加すると表記をそろえられます。';

  @override
  String get glossaryTerm => '用語';

  @override
  String get glossaryRendering => '優先する訳語';

  @override
  String get glossaryAnyLanguage => '指定なし';

  @override
  String get glossaryDelete => '用語を削除';

  @override
  String get glossarySave => '保存';

  @override
  String get glossaryCancel => 'キャンセル';

  @override
  String get glossaryPasteTerms => '用語を貼り付け';

  @override
  String get glossaryCopyTerms => '用語をコピー';

  @override
  String get glossaryPasteTitle => '用語集を貼り付け';

  @override
  String get glossaryPasteInput => '用語リスト';

  @override
  String get glossaryPasteHint =>
      '1行に1用語。用語、優先する訳語、原言語、訳先言語をタブで区切ります。末尾の空欄は省略できます。';

  @override
  String glossaryPasteSummary(int count) {
    return '追加できる用語: $count';
  }

  @override
  String glossaryPasteInvalid(int count) {
    return '読み取れない行: $count';
  }

  @override
  String get glossaryPasteAdd => '用語を追加';

  @override
  String get glossaryPasteNothingNew => '追加する新しい用語はありません。';

  @override
  String get glossaryCopied => '用語集をコピーしました。';

  @override
  String glossaryReviewHint(String details) {
    return '用語集: 訳文に $details がありません。';
  }

  @override
  String get importLocalPlamo => 'ローカルフォルダーから PLaMo を読み込む';

  @override
  String modelLocalImportDescription(String files) {
    return '個人利用のため、ご自身で用意した PLaMo のフォルダーを選択してください。利用条件を表示する前に、ことははモデルファイルの読み取りとハッシュ化について同意を求めます。\n$files';
  }

  @override
  String get modelLocalFilesTitle => '固定されたファイルのダイジェスト';

  @override
  String modelLocalFileBinding(String path, int bytes, String sha256) {
    return 'ファイル $path: $bytes バイト、SHA-256 $sha256';
  }

  @override
  String get modelLocalResourceLimitations =>
      '必要なピークメモリ量は不明です。この端末での実行性能は測定していません。';

  @override
  String get subtitleTimingButton => '字幕キューを編集';

  @override
  String get subtitleTimingTitle => '字幕キューを編集';

  @override
  String subtitleTimingCueNumber(int number, int total) {
    return '字幕$number / $total';
  }

  @override
  String get subtitleTimingStart => '開始時刻';

  @override
  String get subtitleTimingEnd => '終了時刻';

  @override
  String get subtitleTimingSpeaker => '話者（WebVTT）';

  @override
  String get subtitleTimingSpeakerInvalid => '話者名は1行で入力し、「&」「<」「>」は使用しないでください。';

  @override
  String get subtitleTimingSpeakerUnsupported =>
      'ここで編集できるのは、字幕全体を囲む単一の話者タグだけです。';

  @override
  String get subtitleTimingWidth => '字幕幅 (%)';

  @override
  String get subtitleTimingWidthHint => '0～100。小数を入力できます。空欄は既定の100%です。';

  @override
  String get subtitleTimingWidthInvalid =>
      '0～100で入力してください（小数も可）。形式不明または重複した幅設定は変更できません。';

  @override
  String get subtitleTimingPreviousCue => '前の字幕';

  @override
  String get subtitleTimingNextCue => '次の字幕';

  @override
  String get subtitleTimingSplitCue => '行の境目で分割';

  @override
  String get subtitleTimingMergeNextCue => '次の字幕と結合';

  @override
  String get subtitleTimingInvalid => 'このファイルの時刻形式で入力し、終了時刻を開始時刻より後にしてください。';

  @override
  String get subtitleTimingApply => '字幕の編集を反映';

  @override
  String get subtitleTimingChanged => '原文が変更されたため、字幕の編集は反映されませんでした。';

  @override
  String get subtitleTimingTooLarge => '編集後の字幕が対応サイズを超えるため、反映されませんでした。';
}
