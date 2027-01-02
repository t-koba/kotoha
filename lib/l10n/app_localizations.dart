import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ja.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ja'),
    Locale('en'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In ja, this message translates to:
  /// **'ことは | Kotoha'**
  String get appTitle;

  /// No description provided for @workspaceTitle.
  ///
  /// In ja, this message translates to:
  /// **'テキスト作業'**
  String get workspaceTitle;

  /// No description provided for @translationEditingNotice.
  ///
  /// In ja, this message translates to:
  /// **'訳文を手入力するか、利用可能な場合は端末上で翻訳できます。生成された訳文は使用前に確認してください。'**
  String get translationEditingNotice;

  /// No description provided for @manualEditingNotice.
  ///
  /// In ja, this message translates to:
  /// **'原文と手入力した訳文を並べて作業できます。自動翻訳は行いません。'**
  String get manualEditingNotice;

  /// このプラットフォームには保護された下書きストアがないため、保存できない場合に表示します。
  ///
  /// In ja, this message translates to:
  /// **'この下書きは一時的なものです。このアプリには保存されません。'**
  String get temporaryDraftNotice;

  /// 保護された下書きストアがあり、ワークスペースの保存を提供できる場合に表示します。
  ///
  /// In ja, this message translates to:
  /// **'この下書きは、保存するまで一時的なものです。'**
  String get temporaryDraftSaveAvailableNotice;

  /// No description provided for @inactiveDraftNotice.
  ///
  /// In ja, this message translates to:
  /// **'下書きはメモリ内にのみ保持され、Kotohaが非アクティブの間は非表示です。'**
  String get inactiveDraftNotice;

  /// No description provided for @androidImePersonalizedLearning.
  ///
  /// In ja, this message translates to:
  /// **'Androidキーボードの個人学習を許可'**
  String get androidImePersonalizedLearning;

  /// No description provided for @androidImePersonalizedLearningDescription.
  ///
  /// In ja, this message translates to:
  /// **'各セッションの初期設定では無効です。設定変更は次にテキスト欄へフォーカスしたときに反映されます。有効にすると、Androidの入力方法に入力履歴やユーザー辞書などの個人データの更新を許可します。実際の動作はキーボード側で管理されます。'**
  String get androidImePersonalizedLearningDescription;

  /// No description provided for @externalKeyboardPrivacyNotice.
  ///
  /// In ja, this message translates to:
  /// **'このプラットフォームでは、ことはからキーボードの学習を制御できません。入力方法のプライバシー設定をご確認ください。'**
  String get externalKeyboardPrivacyNotice;

  /// No description provided for @sourceLanguage.
  ///
  /// In ja, this message translates to:
  /// **'原文の言語'**
  String get sourceLanguage;

  /// No description provided for @sourceLanguageHint.
  ///
  /// In ja, this message translates to:
  /// **'例: ja'**
  String get sourceLanguageHint;

  /// No description provided for @sourceText.
  ///
  /// In ja, this message translates to:
  /// **'原文'**
  String get sourceText;

  /// No description provided for @translations.
  ///
  /// In ja, this message translates to:
  /// **'訳文'**
  String get translations;

  /// No description provided for @clipboardNotice.
  ///
  /// In ja, this message translates to:
  /// **'コピーした訳文はOSのクリップボードに渡され、OSやクリップボード機能によって参照・保持・共有される場合があります。'**
  String get clipboardNotice;

  /// No description provided for @exportTranslationNotice.
  ///
  /// In ja, this message translates to:
  /// **'書き出しでは、選択した訳文だけを選んだファイルに保存します。作業内容全体や他の下書きは保存されません。'**
  String get exportTranslationNotice;

  /// No description provided for @addTranslation.
  ///
  /// In ja, this message translates to:
  /// **'訳先を追加'**
  String get addTranslation;

  /// No description provided for @targetLanguage.
  ///
  /// In ja, this message translates to:
  /// **'訳先の言語'**
  String get targetLanguage;

  /// No description provided for @targetLanguageHint.
  ///
  /// In ja, this message translates to:
  /// **'例: en'**
  String get targetLanguageHint;

  /// Accessible label for the numbered target language field.
  ///
  /// In ja, this message translates to:
  /// **'{number}件目の訳先の言語'**
  String targetLanguageNumber(int number);

  /// No description provided for @translationNeedsReview.
  ///
  /// In ja, this message translates to:
  /// **'{number}件目の訳文は要確認です'**
  String translationNeedsReview(int number);

  /// 確認が必要な英日訳の横に表示する、方向別の限定的なテスト所見。この訳が誤りだという主張や全体品質スコアではない。
  ///
  /// In ja, this message translates to:
  /// **'限定的な評価の所見：英日テスト用例で固有名詞のパターンが照合できませんでした。名前を原文と照合してください。この所見はこの訳の誤りを示すものでも、全体品質を測るものでもありません。'**
  String get f01EnJaReviewNote;

  /// 確認が必要な日英訳の横に表示する、方向別の限定的なテスト所見。この訳が誤りだという主張や全体品質スコアではない。
  ///
  /// In ja, this message translates to:
  /// **'限定的な評価の所見：日英テスト用例で比較表現と禁止表現のパターンが照合できませんでした。原文と照合してください。この所見はこの訳の誤りを示すものでも、全体品質を測るものでもありません。'**
  String get f01JaEnReviewNote;

  /// 原文の段落ごとに訳す編集画面を開くボタン。
  ///
  /// In ja, this message translates to:
  /// **'段落ごと'**
  String get segmentTranslationButton;

  /// 段落ごとの訳文編集画面のタイトル。
  ///
  /// In ja, this message translates to:
  /// **'段落ごとに翻訳'**
  String get segmentTranslationTitle;

  /// 編集した段落の訳文を訳文欄に反映するボタン。
  ///
  /// In ja, this message translates to:
  /// **'段落を反映'**
  String get segmentTranslationApply;

  /// 段落の入力欄のラベル。
  ///
  /// In ja, this message translates to:
  /// **'段落{number}'**
  String segmentTranslationNumber(int number);

  /// 訳文を原文の段落に合わせられないときの編集画面の案内。
  ///
  /// In ja, this message translates to:
  /// **'現在の訳文は原文の段落に分けられませんでした。先頭の段落にそのまま残しています。'**
  String get segmentTranslationUnaligned;

  /// 原文に複数の段落がないときの通知。
  ///
  /// In ja, this message translates to:
  /// **'原文は1つの段落だけです。'**
  String get segmentTranslationSingle;

  /// 原文が段落編集の上限を超えているときの通知。
  ///
  /// In ja, this message translates to:
  /// **'原文が大きすぎるため、段落ごとの編集はできません。'**
  String get segmentTranslationTooLarge;

  /// No description provided for @segmentTranslationChanged.
  ///
  /// In ja, this message translates to:
  /// **'原文または訳文が変更されました。閉じる前に編集内容をコピーし、段落編集を開き直してください。'**
  String get segmentTranslationChanged;

  /// No description provided for @markReviewed.
  ///
  /// In ja, this message translates to:
  /// **'確認済みにする'**
  String get markReviewed;

  /// No description provided for @reviewOutputTitle.
  ///
  /// In ja, this message translates to:
  /// **'訳文の確認が必要です'**
  String get reviewOutputTitle;

  /// No description provided for @reviewOutputQuestion.
  ///
  /// In ja, this message translates to:
  /// **'確認が必要な訳文を含めたまま続けますか？'**
  String get reviewOutputQuestion;

  /// No description provided for @continueAnyway.
  ///
  /// In ja, this message translates to:
  /// **'このまま続ける'**
  String get continueAnyway;

  /// 番号付き訳文のコピー操作ラベル。
  ///
  /// In ja, this message translates to:
  /// **'{number}件目の訳文をコピー'**
  String copyTranslationNumber(int number);

  /// 番号付き訳文の書き出し操作ラベル。
  ///
  /// In ja, this message translates to:
  /// **'{number}件目の訳文を書き出す'**
  String exportTranslationNumber(int number);

  /// 番号付き訳先の削除操作ラベル。
  ///
  /// In ja, this message translates to:
  /// **'{number}件目の訳先を削除'**
  String removeTranslationNumber(int number);

  /// 入力済みの訳文を削除する確認ダイアログのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'訳文を削除しますか？'**
  String get removeTranslationTitle;

  /// 訳文の削除前の確認。
  ///
  /// In ja, this message translates to:
  /// **'この訳文の言語とテキストを作業スペースから削除しますか？'**
  String get removeTranslationQuestion;

  /// 削除した位置で読み上げる通知。
  ///
  /// In ja, this message translates to:
  /// **'訳文を削除しました。'**
  String get translationRemoved;

  /// 直前に削除した訳文を復元するボタン。
  ///
  /// In ja, this message translates to:
  /// **'削除を元に戻す'**
  String get undoTranslationRemoval;

  /// 削除通知を閉じるボタンの説明。
  ///
  /// In ja, this message translates to:
  /// **'元に戻す操作を閉じる'**
  String get dismissTranslationRemoval;

  /// 訳文の削除を確定するボタン。
  ///
  /// In ja, this message translates to:
  /// **'削除'**
  String get removeTranslationConfirm;

  /// 訳文を削除せずに保持するボタン。
  ///
  /// In ja, this message translates to:
  /// **'保持する'**
  String get removeTranslationCancel;

  /// Accessible label for the numbered translation field.
  ///
  /// In ja, this message translates to:
  /// **'{number}件目の訳文欄'**
  String translationNumber(int number);

  /// No description provided for @emptyTranslationNotice.
  ///
  /// In ja, this message translates to:
  /// **'コピーする訳文を入力してください'**
  String get emptyTranslationNotice;

  /// No description provided for @clipboardFailureNotice.
  ///
  /// In ja, this message translates to:
  /// **'クリップボードにコピーできませんでした'**
  String get clipboardFailureNotice;

  /// WindowsでNUL文字を含む訳文をコピーできないときの案内。
  ///
  /// In ja, this message translates to:
  /// **'WindowsのクリップボードではNUL文字を貼り付けできません。訳文を書き出してください。'**
  String get clipboardNulNotice;

  /// No description provided for @copiedTranslationNotice.
  ///
  /// In ja, this message translates to:
  /// **'訳文をコピーしました'**
  String get copiedTranslationNotice;

  /// No description provided for @emptyTranslationExportNotice.
  ///
  /// In ja, this message translates to:
  /// **'書き出す訳文を入力してください'**
  String get emptyTranslationExportNotice;

  /// No description provided for @exportFailureNotice.
  ///
  /// In ja, this message translates to:
  /// **'訳文を書き出せませんでした'**
  String get exportFailureNotice;

  /// No description provided for @exportedTranslationNotice.
  ///
  /// In ja, this message translates to:
  /// **'訳文を書き出しました'**
  String get exportedTranslationNotice;

  /// テキスト作業全体を選んだファイルへ書き出せなかったときの案内。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を書き出せませんでした'**
  String get workspaceExportFailureNotice;

  /// テキスト作業全体をOSのクリップボードにコピーする操作のラベル。
  ///
  /// In ja, this message translates to:
  /// **'作業内容をコピー'**
  String get copyWorkspace;

  /// 作業内容全体のコピーでOSのクリップボードを使い、作業内容自体は保存しない旨の案内。
  ///
  /// In ja, this message translates to:
  /// **'コピーすると原文とすべての訳文、用語集がOSのクリップボードに渡され、OSやクリップボード機能によって参照・保持・共有される場合があります。アプリ内の作業内容は一時的なままです。'**
  String get copyWorkspaceNotice;

  /// テキストがない状態で作業内容全体のコピーを求められたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'コピーする原文または訳文を入力してください。'**
  String get emptyWorkspaceCopyNotice;

  /// 作業内容全体のコピーが完了したことを伝える案内。
  ///
  /// In ja, this message translates to:
  /// **'作業内容をコピーしました。'**
  String get copiedWorkspaceNotice;

  /// 以前エクスポートした作業全体を復元する操作のラベル。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を復元'**
  String get restoreWorkspace;

  /// 復元時に原文・訳文・用語集が置き換わることを示す案内。
  ///
  /// In ja, this message translates to:
  /// **'復元すると現在のKotoha v4作業ファイルだけを読み込み、原文、訳文、用語集を置き換えます。'**
  String get restoreWorkspaceNotice;

  /// 作業内容の置き換え前に表示する確認ダイアログのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'現在の作業内容を置き換えますか？'**
  String get restoreWorkspaceTitle;

  /// 作業内容の置き換え確認ダイアログの本文。
  ///
  /// In ja, this message translates to:
  /// **'復元するとこのセッションの原文の言語、原文、すべての訳文が置き換わります。続けますか？'**
  String get restoreWorkspaceQuestion;

  /// 作業内容の置き換えを確定するボタン。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を置き換える'**
  String get restoreWorkspaceReplace;

  /// 作業内容の復元が完了したことを伝える案内。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を復元しました。'**
  String get restoredWorkspaceNotice;

  /// ファイルの読み取りや選択に失敗したときの案内。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を復元できませんでした。'**
  String get restoreWorkspaceFailureNotice;

  /// 有効な現在のKotoha v4作業エクスポートではないファイルを選択したときの案内。
  ///
  /// In ja, this message translates to:
  /// **'このファイルは現在のKotoha v4作業エクスポートとして読み取れません。選択したファイルは変更していません。'**
  String get restoreWorkspaceUnsupportedNotice;

  /// 作業ファイルがサイズ上限を超えたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'このファイルは大きすぎて復元できません。小さい作業エクスポートを選んでください。'**
  String get restoreWorkspaceTooLargeNotice;

  /// 拡張子が対象外の作業ファイルを選んだときの案内。
  ///
  /// In ja, this message translates to:
  /// **'復元するには.txt、.md、.markdownファイルを選んでください。'**
  String get restoreWorkspaceUnsupportedTypeNotice;

  /// 復元中に作業内容が変更されたときの案内。編集内容は保持され、再試行を促す。
  ///
  /// In ja, this message translates to:
  /// **'復元中に作業内容が変更されました。編集内容は保持されています。もう一度「作業内容を復元」を選んで再試行してください。'**
  String get restoreWorkspaceChangedNotice;

  /// 編集用に対になっていないUTF-16サロゲートを正規化する前に表示する注意書きのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'エクスポート内の孤立したサロゲート'**
  String get restoreWorkspaceSurrogatesTitle;

  /// 編集時のみU+FFFDへ置き換えることと、エクスポートしたファイルは変更されないことを説明する確認文。
  ///
  /// In ja, this message translates to:
  /// **'このエクスポートには対になっていないUTF-16サロゲートが含まれています。編集前にU+FFFDへ置き換えます。エクスポートしたファイルは変更されません。続けますか？'**
  String get restoreWorkspaceSurrogatesQuestion;

  /// テキスト作業全体を一つのファイルに書き出す操作のラベル。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を書き出す'**
  String get exportWorkspace;

  /// 作業内容全体の書き出しで一つのファイルに保存し、作業内容自体は保存しない旨の案内。
  ///
  /// In ja, this message translates to:
  /// **'書き出しでは、原文とすべての訳文、用語集を選んだ一つのファイルに保存します。作業内容は一時的なままです。'**
  String get exportWorkspaceNotice;

  /// テキストがない状態で作業内容全体の書き出しを求められたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'書き出す原文または訳文を入力してください。'**
  String get emptyWorkspaceExportNotice;

  /// 作業内容全体の書き出しが完了したことを伝える案内。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を書き出しました。'**
  String get exportedWorkspaceNotice;

  /// 復元可能なサイズを超える作業エクスポートを保存する前の警告タイトル。
  ///
  /// In ja, this message translates to:
  /// **'復元できないファイルを保存しますか？'**
  String get workspaceExportTooLargeTitle;

  /// サイズ超過の作業エクスポートを保存する前の案内。
  ///
  /// In ja, this message translates to:
  /// **'この作業内容はKotohaで復元できるサイズを超えています。UTF-8テキストとしては保存できますが、復元では読み込めません。続けますか？'**
  String get workspaceExportTooLargeQuestion;

  /// 復元できない作業テキストの保存を確定するボタン。
  ///
  /// In ja, this message translates to:
  /// **'それでも保存'**
  String get workspaceExportTooLargeContinue;

  /// サイズ超過の作業テキストを保存した後の案内。
  ///
  /// In ja, this message translates to:
  /// **'テキストとして保存しましたが、Kotohaでは復元できません。'**
  String get exportedWorkspaceTooLargeNotice;

  /// 選択した場所に既存のファイルがあるとき、書き出しの前に表示する確認のタイトル。
  ///
  /// In ja, this message translates to:
  /// **'既存のファイルを上書きしますか？'**
  String get exportOverwriteTitle;

  /// 選択した場所に既存のファイルがあるとき、書き出しの前に表示する確認の文。
  ///
  /// In ja, this message translates to:
  /// **'選択した場所にはすでにファイルがあります。書き出すとそのファイルを上書きします。続けますか？'**
  String get exportOverwriteQuestion;

  /// No description provided for @exportFileButton.
  ///
  /// In ja, this message translates to:
  /// **'書き出す'**
  String get exportFileButton;

  /// No description provided for @licenses.
  ///
  /// In ja, this message translates to:
  /// **'ライセンス'**
  String get licenses;

  /// No description provided for @uiLanguage.
  ///
  /// In ja, this message translates to:
  /// **'表示言語'**
  String get uiLanguage;

  /// No description provided for @japanese.
  ///
  /// In ja, this message translates to:
  /// **'日本語'**
  String get japanese;

  /// No description provided for @english.
  ///
  /// In ja, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @importSource.
  ///
  /// In ja, this message translates to:
  /// **'テキストを読み込む'**
  String get importSource;

  /// iOSのシステム画像ピッカーまたはmacOS・Windowsの画像ファイル選択画面で選んだ静止画像から文字を認識し、編集可能なテキストとして読み込む。
  ///
  /// In ja, this message translates to:
  /// **'画像の文字を認識'**
  String get imageTextImportButton;

  /// No description provided for @replaceSourceTitle.
  ///
  /// In ja, this message translates to:
  /// **'原文を置き換えますか？'**
  String get replaceSourceTitle;

  /// No description provided for @replaceSourceQuestion.
  ///
  /// In ja, this message translates to:
  /// **'現在の原文を読み込んだテキストで置き換えます。訳文は変更されません。'**
  String get replaceSourceQuestion;

  /// No description provided for @cancelImport.
  ///
  /// In ja, this message translates to:
  /// **'キャンセル'**
  String get cancelImport;

  /// No description provided for @replaceSource.
  ///
  /// In ja, this message translates to:
  /// **'置き換える'**
  String get replaceSource;

  /// PDFのページに複数のテキスト領域がある場合に表示する確認画面のタイトル。
  ///
  /// In ja, this message translates to:
  /// **'PDFの読み順を確認'**
  String get pdfReadingOrderTitle;

  /// PDFの推定読順の制約と手動修正について説明する。
  ///
  /// In ja, this message translates to:
  /// **'推定された順序は誤っている場合があります。原文の文言は変更せず、ページ内のテキスト領域を並べ替えられます。画像だけのページはOCRで編集可能な文字を追加するまでマークされます。'**
  String get pdfReadingOrderDescription;

  /// PDF読み順の確認画面に表示するページ見出し。
  ///
  /// In ja, this message translates to:
  /// **'{number}ページ'**
  String pdfReadingOrderPage(int number);

  /// PDF読み順の確認画面で使うページと領域の識別表示。
  ///
  /// In ja, this message translates to:
  /// **'{page}ページ、領域{region}'**
  String pdfReadingOrderRegion(int page, int region);

  /// スキャンまたは画像だけのPDFページに編集可能なテキスト領域がない理由を示す。
  ///
  /// In ja, this message translates to:
  /// **'テキスト層がありません。このページにはOCRが必要です。'**
  String get pdfReadingOrderOcrNeeded;

  /// 画像だけのPDFページを端末上でOCRする。
  ///
  /// In ja, this message translates to:
  /// **'この端末でページを認識'**
  String get pdfReadingOrderRecognizePage;

  /// 画像だけのPDFページを端末上で認識している間の進行表示。
  ///
  /// In ja, this message translates to:
  /// **'認識中…'**
  String get pdfReadingOrderOcrWorking;

  /// iOSのページ認識機能がない端末で、画像だけのページがOCR待ちのままになる理由を説明する。
  ///
  /// In ja, this message translates to:
  /// **'このワークフローではページのOCRを利用できません。'**
  String get pdfReadingOrderOcrUnavailable;

  /// PDFページの端末上OCRが失敗したときに表示する一般的でプライバシーに配慮したエラー。
  ///
  /// In ja, this message translates to:
  /// **'このページを認識できませんでした。原文は変更されていません。'**
  String get pdfReadingOrderOcrFailed;

  /// PDFのテキスト領域を同じページ内で前へ移動する操作のアクセシブルなラベル。
  ///
  /// In ja, this message translates to:
  /// **'領域を上へ移動'**
  String get pdfReadingOrderMoveUp;

  /// PDFのテキスト領域を同じページ内で後ろへ移動する操作のアクセシブルなラベル。
  ///
  /// In ja, this message translates to:
  /// **'領域を下へ移動'**
  String get pdfReadingOrderMoveDown;

  /// 修正したPDFのテキスト順序を読み込みに使うボタン。
  ///
  /// In ja, this message translates to:
  /// **'この順序で読み込む'**
  String get pdfReadingOrderUse;

  /// 読み込んだPDFに端末内翻訳できるテキスト層がない場合の案内。
  ///
  /// In ja, this message translates to:
  /// **'このPDFには翻訳できるテキスト層がありません。画像だけのページにはOCRが必要ですが、この手順では利用できません。'**
  String get pdfTranslationNoTextLayer;

  /// No description provided for @importFailureNotice.
  ///
  /// In ja, this message translates to:
  /// **'読み込めませんでした。UTF-8の.txt、.md、.markdown、.srt、.vtt、.docx、.odt、.ods、.odp、.html、.htm、.epub、.pptx、.xlsx、.pdf、.json、.csv、.tsv、.xmlファイルを選択してください。'**
  String get importFailureNotice;

  /// 読み込むテキストがサイズ上限を超えたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'この入力は大きすぎて読み込めません。小さいUTF-8テキストを選んでください。'**
  String get importSourceTooLargeNotice;

  /// No description provided for @importSourceChangedNotice.
  ///
  /// In ja, this message translates to:
  /// **'読み込み中に原文が変更されました。編集内容は保持されています。再度読み込んでください。'**
  String get importSourceChangedNotice;

  /// インストール済みApple VisionまたはWindows OCR言語パックの対応言語として選択したコードが報告されなかったときの案内。作業内容は変更しない。
  ///
  /// In ja, this message translates to:
  /// **'このシステムにインストールされている画像認識の対応言語では、この原文言語コードを利用できません。'**
  String get imageTextLanguageUnavailableNotice;

  /// 端末内の画像認識で文字が返らなかったときの案内。
  ///
  /// In ja, this message translates to:
  /// **'文字を認識できませんでした。作業内容は変更されていません。'**
  String get imageTextNoTextNotice;

  /// Notice shown when on-device image recognition cannot process a selected image; the draft is unchanged.
  ///
  /// In ja, this message translates to:
  /// **'画像の文字を認識できませんでした。作業内容は変更されていません。'**
  String get imageTextFailureNotice;

  /// 選択した画像が既存の原文ファイル容量上限を超えたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'この画像は大きすぎて認識できません。小さい画像を選んでください。'**
  String get imageTextTooLargeNotice;

  /// 画像認識中に原文またはその言語を編集したため、認識テキストを反映しなかったときの案内。
  ///
  /// In ja, this message translates to:
  /// **'認識中に原文または原文言語が変更されました。編集内容は保持されています。もう一度お試しください。'**
  String get imageTextChangedNotice;

  /// iOSのファイル選択画面で選んだ音声または音声トラックが1つの動画を、端末上で文字起こしする。
  ///
  /// In ja, this message translates to:
  /// **'音声・動画を文字起こし'**
  String get audioTextImportButton;

  /// ユーザーが選んだファイルをApple Speechで認識し、最終セグメントの時刻から編集可能なWebVTT字幕を作成する。
  ///
  /// In ja, this message translates to:
  /// **'タイム付き字幕に文字起こし'**
  String get audioSubtitleImportButton;

  /// 端末上の音声認識の最終セグメントから編集可能な字幕を安全に作成できない場合に表示する。
  ///
  /// In ja, this message translates to:
  /// **'字幕に利用できる音声の時刻情報がありません。原文の下書きは変更されていません。「音声・動画を文字起こし」から通常のテキストとして取り込んでください。'**
  String get audioSubtitleTimingUnavailableNotice;

  /// macOSのファイル選択画面で選んだ1つの音声ファイルを、端末上で文字起こしする。
  ///
  /// In ja, this message translates to:
  /// **'音声ファイルを文字起こし'**
  String get audioFileTextImportButton;

  /// 選択した音声または動画の文字起こしを停止し、原文の下書きを変更しない。
  ///
  /// In ja, this message translates to:
  /// **'文字起こしをキャンセル'**
  String get audioTextCancelButton;

  /// インストール済みのApple Speechが一致するロケールを報告しなかったときの案内。
  ///
  /// In ja, this message translates to:
  /// **'この端末の音声認識では、この原文言語コードを利用できません。'**
  String get audioTextLanguageUnavailableNotice;

  /// Apple Speechが選択した言語の端末上での認識に対応しない場合、選択ファイルの処理を行わないことを説明する。
  ///
  /// In ja, this message translates to:
  /// **'この言語では端末上の音声認識を利用できません。ネットワーク認識には切り替えません。'**
  String get audioTextUnavailableNotice;

  /// Apple Speechの許可が拒否または制限されたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'このファイルの文字起こしには音声認識の許可が必要です。作業内容は変更されていません。'**
  String get audioTextPermissionNotice;

  /// 端末上の音声認識から確定テキストが返らなかったときの案内。
  ///
  /// In ja, this message translates to:
  /// **'音声を認識できませんでした。作業内容は変更されていません。'**
  String get audioTextNoSpeechNotice;

  /// 選択メディアの容量と再生時間の共通上限を示す。
  ///
  /// In ja, this message translates to:
  /// **'16 MiB以下、5分以内のファイルを選んでください。'**
  String get audioTextTooLargeNotice;

  /// 選択ファイルの文字起こしで失敗したときの一般的な案内。パスは表示しない。
  ///
  /// In ja, this message translates to:
  /// **'音声を文字起こしできませんでした。作業内容は変更されていません。'**
  String get audioTextFailureNotice;

  /// 音声または動画の認識中に原文または原文言語が変更されたため、認識テキストを反映しなかったときの案内。
  ///
  /// In ja, this message translates to:
  /// **'文字起こし中に原文または言語が変更されました。編集内容は保持されています。もう一度お試しください。'**
  String get audioTextChangedNotice;

  /// No description provided for @reviewModelTerms.
  ///
  /// In ja, this message translates to:
  /// **'モデルパッケージの利用条件を確認'**
  String get reviewModelTerms;

  /// モデルフォルダー確認ボタンの横および検証・コピー確認内に表示する静的案内：フォルダー選択や読取時にプロバイダー側のダウンロードやステージングが生じる場合があるが、ことはは制御しない。
  ///
  /// In ja, this message translates to:
  /// **'Android が書き込みも許可する場合がありますが、ことははこのフォルダーを読み取るだけです。選択時や読み取り時にプロバイダーがファイルをダウンロードしたり一時保存したりすることがあります。'**
  String get modelFolderProviderNotice;

  /// 配置側の署名鍵設定が空または不正で、フォルダー選択の前にパッケージを確認できない場合に表示する。パッケージファイルは読み取らない。
  ///
  /// In ja, this message translates to:
  /// **'このビルドには有効な信頼済みモデルmanifest署名鍵がないため、パッケージを確認できません。'**
  String get modelTrustUnavailable;

  /// 確認するモデル利用条件のタイトル。
  ///
  /// In ja, this message translates to:
  /// **'{name} の利用条件'**
  String modelTermsTitle(Object name);

  /// No description provided for @modelRuntimeDisabled.
  ///
  /// In ja, this message translates to:
  /// **'利用条件に同意しても、モデルはインストールされません。翻訳には別途許可が必要です。'**
  String get modelRuntimeDisabled;

  /// No description provided for @modelUserLocalProvenance.
  ///
  /// In ja, this message translates to:
  /// **'このローカルパッケージは、ことはでは個人利用に限ります。発行者の署名は検証していません。ハッシュの一致は発行者の身元、利用権、翻訳品質を保証しません。'**
  String get modelUserLocalProvenance;

  /// No description provided for @modelLocalDeclaredPublisher.
  ///
  /// In ja, this message translates to:
  /// **'ローカルの利用条件ファイルが示す発行者（未認証）: {publisher}'**
  String modelLocalDeclaredPublisher(String publisher);

  /// No description provided for @modelCoveredFiles.
  ///
  /// In ja, this message translates to:
  /// **'{id} の対象ファイルを表示（{count}件）'**
  String modelCoveredFiles(String id, int count);

  /// No description provided for @modelCoveredFilesTitle.
  ///
  /// In ja, this message translates to:
  /// **'{id} の対象として宣言されたファイル（パッケージ内の相対パス）'**
  String modelCoveredFilesTitle(String id);

  /// No description provided for @modelUsageRequirements.
  ///
  /// In ja, this message translates to:
  /// **'利用要件'**
  String get modelUsageRequirements;

  /// No description provided for @modelAttributions.
  ///
  /// In ja, this message translates to:
  /// **'必要な帰属表示'**
  String get modelAttributions;

  /// No description provided for @modelAccept.
  ///
  /// In ja, this message translates to:
  /// **'このセッションで同意'**
  String get modelAccept;

  /// No description provided for @modelDecline.
  ///
  /// In ja, this message translates to:
  /// **'同意しない'**
  String get modelDecline;

  /// No description provided for @modelTermsDeclined.
  ///
  /// In ja, this message translates to:
  /// **'利用条件に同意しませんでした。承認は記録されていません。'**
  String get modelTermsDeclined;

  /// No description provided for @modelConsentSessionOnly.
  ///
  /// In ja, this message translates to:
  /// **'このセッションに限り利用条件に同意しました。翻訳には別途許可が必要です。'**
  String get modelConsentSessionOnly;

  /// No description provided for @modelPackageFailure.
  ///
  /// In ja, this message translates to:
  /// **'パッケージを安全に検証できませんでした。'**
  String get modelPackageFailure;

  /// No description provided for @modelIntegrityOnly.
  ///
  /// In ja, this message translates to:
  /// **'SHA-256ハッシュは読み込んだファイルがマニフェストと一致することを確認します。署名検証により、配備時に信頼設定された鍵がマニフェストに署名したことを確認します。発行者の法的身元、ライセンス承認、利用権、実行準備状況、モデル品質を確認するものではありません。'**
  String get modelIntegrityOnly;

  /// 選択したモデルパッケージに記載された未検証の識別子。
  ///
  /// In ja, this message translates to:
  /// **'パッケージID: {id}'**
  String modelPackageId(String id);

  /// 署名を検証した公開鍵に配備設定で対応付けられた発行者名。
  ///
  /// In ja, this message translates to:
  /// **'マニフェストの発行者申告（配備時の信頼鍵設定と一致）: {publisher}'**
  String modelDeclaredPublisher(String publisher);

  /// 表示前に宣言された利用条件ファイルをすべて検証した旨。
  ///
  /// In ja, this message translates to:
  /// **'宣言された利用条件ファイル{count}件すべてを検証してから表示しています。'**
  String modelAllTermsVerified(int count);

  /// No description provided for @modelDeclaredCapabilitiesTitle.
  ///
  /// In ja, this message translates to:
  /// **'宣言された機能（未検証）'**
  String get modelDeclaredCapabilitiesTitle;

  /// 同意前に表示するマニフェスト申告のタスク機能。検証済みの対応ではない。
  ///
  /// In ja, this message translates to:
  /// **'宣言された機能（未検証）: {id}'**
  String modelDeclaredCapability(String id);

  /// 同意前に表示するマニフェスト申告の実行エンジンとアダプター識別子。
  ///
  /// In ja, this message translates to:
  /// **'宣言された実行エンジンとアダプター（未検証）: {engine} / {adapter}'**
  String modelDeclaredExecutor(String engine, String adapter);

  /// 同意前に表示するタスクの入出力の種類。
  ///
  /// In ja, this message translates to:
  /// **'宣言された入出力の種類（未検証）: {input} → {output}'**
  String modelDeclaredTaskTypes(String input, String output);

  /// 同意前に表示するタスクの宣言言語。所属は経路ではない。
  ///
  /// In ja, this message translates to:
  /// **'宣言された言語（未検証、所属だけでは経路にならない）: 入力 {source}、出力 {target}'**
  String modelDeclaredTaskLanguages(String source, String target);

  /// 同意前に表示するタスクの宣言文字体系。
  ///
  /// In ja, this message translates to:
  /// **'宣言された文字体系（未検証）: {scripts}'**
  String modelDeclaredTaskScripts(String scripts);

  /// 同意前に表示する提供者申告のマニフェスト言語経路。検証済みの対応ではない。
  ///
  /// In ja, this message translates to:
  /// **'宣言された経路（未検証、提供者申告）: {source} → {target}'**
  String modelDeclaredRouteProvider(String source, String target);

  /// 同意前に表示する評価申告のマニフェスト言語経路。申告された評価参照であり、実測の対応結果ではない。
  ///
  /// In ja, this message translates to:
  /// **'宣言された経路（未検証、評価申告・実測ではない）: {source} → {target}'**
  String modelDeclaredRouteEvaluation(String source, String target);

  /// 同意前に表示する利用者申告のマニフェスト言語経路。検証済みの対応ではない。
  ///
  /// In ja, this message translates to:
  /// **'宣言された経路（未検証、利用者申告）: {source} → {target}'**
  String modelDeclaredRouteUser(String source, String target);

  /// No description provided for @modelDeclaredCapabilitiesNote.
  ///
  /// In ja, this message translates to:
  /// **'宣言された機能はマニフェストの申告のみです。検証済みの対応、利用可能性、品質、実行認可を意味しません。'**
  String get modelDeclaredCapabilitiesNote;

  /// No description provided for @modelDeclaredResourcesTitle.
  ///
  /// In ja, this message translates to:
  /// **'宣言されたリソース要件（未検証）'**
  String get modelDeclaredResourcesTitle;

  /// 同意前に表示するマニフェスト記載ファイルの合計申告。アプリ内コピー全体の容量ではない。
  ///
  /// In ja, this message translates to:
  /// **'マニフェスト記載ファイルの申告合計: {bytes} バイト'**
  String modelDeclaredStorageBytes(int bytes);

  /// 同意前に表示するマニフェスト申告のホストメモリのピーク。独自に検証した端末適合性の証拠ではない。
  ///
  /// In ja, this message translates to:
  /// **'マニフェスト申告のピークホストメモリ: {bytes} バイト'**
  String modelDeclaredPeakHostBytes(int bytes);

  /// 同意前に表示するマニフェスト申告のアクセラレータメモリのピーク。独自に検証した端末適合性の証拠ではない。
  ///
  /// In ja, this message translates to:
  /// **'マニフェスト申告のピークアクセラレータメモリ: {bytes} バイト'**
  String modelDeclaredPeakAcceleratorBytes(int bytes);

  /// 同意前に表示するマニフェスト申告のリソース根拠。独自に検証したものではない。
  ///
  /// In ja, this message translates to:
  /// **'マニフェストのリソース基準: 宣言値（独自に検証していません）。'**
  String get modelDeclaredResourcesBasisDeclared;

  /// 同意前に表示する実測申告のリソース根拠。ことはは実測も検証もしていない。
  ///
  /// In ja, this message translates to:
  /// **'マニフェストは実測に基づくと申告していますが、ことはは実測も検証もしていません。'**
  String get modelDeclaredResourcesBasisMeasured;

  /// No description provided for @modelDeclaredResourcesNote.
  ///
  /// In ja, this message translates to:
  /// **'リソース値はマニフェスト申告であり、独自に検証されておらず、端末適合性を示しません。容量はマニフェスト記載ファイルの合計です。マニフェスト、署名、アプリメタデータは含まないため、アプリ内コピー全体の容量ではありません。'**
  String get modelDeclaredResourcesNote;

  /// 同意したモデルを識別して表示する。
  ///
  /// In ja, this message translates to:
  /// **'このセッションに限り、{id} の利用条件に同意しました。'**
  String modelSessionActive(Object id);

  /// Configured directions for this package, not all declared pairs.
  ///
  /// In ja, this message translates to:
  /// **'端末上の翻訳（原文 → 訳文）：{routes}'**
  String modelTranslationDirections(Object routes);

  /// No description provided for @allowModelRuntimeUse.
  ///
  /// In ja, this message translates to:
  /// **'端末上での翻訳を許可'**
  String get allowModelRuntimeUse;

  /// Names the model allowed to translate on-device for this session.
  ///
  /// In ja, this message translates to:
  /// **'翻訳を依頼したときに {id} の使用を許可しますか？原文を端末上で処理します。用語集からは、翻訳する部分に含まれ（大文字と小文字は区別しません）、この翻訳方向の訳語がある項目だけを使用します。ネットワーク経由では送信しません。許可はいつでも取り消せます。このセッションが終了すると許可は失効します。'**
  String allowModelRuntimeUseBody(Object id);

  /// No description provided for @revokeModelRuntimeUse.
  ///
  /// In ja, this message translates to:
  /// **'翻訳の許可を取り消す'**
  String get revokeModelRuntimeUse;

  /// No description provided for @modelRuntimeUseActive.
  ///
  /// In ja, this message translates to:
  /// **'このセッションで確認済みのモデルによる端末上での翻訳が許可されています。下からいつでも取り消せます。'**
  String get modelRuntimeUseActive;

  /// No description provided for @batterySaverPolicyTitle.
  ///
  /// In ja, this message translates to:
  /// **'バッテリー セーバー中は新しい翻訳呼び出しを一時停止'**
  String get batterySaverPolicyTitle;

  /// No description provided for @batterySaverPolicyDescription.
  ///
  /// In ja, this message translates to:
  /// **'オフの場合は、Androidのバッテリー セーバー中でも依頼した翻訳を実行できます。オンの場合は、バッテリー セーバーまたはこの設定をオフにするまで新しい呼び出しを止めます。実行中の呼び出しは完了まで続き、このセッション内の選択はモデルを変更せず、消費電力を測定するものではありません。'**
  String get batterySaverPolicyDescription;

  /// No description provided for @batterySaverPolicyEnforced.
  ///
  /// In ja, this message translates to:
  /// **'このビルドではAndroidのバッテリー セーバー中、新しい翻訳呼び出しを一時停止します。この設定は変更できません。'**
  String get batterySaverPolicyEnforced;

  /// No description provided for @batterySaverTranslationPausedNotice.
  ///
  /// In ja, this message translates to:
  /// **'Androidのバッテリー セーバー中のため翻訳を一時停止しています。バッテリー セーバーをオフにするか、可能な場合はこの設定をオフにしてから、もう一度実行または再開してください。'**
  String get batterySaverTranslationPausedNotice;

  /// No description provided for @replaceTranslationTitle.
  ///
  /// In ja, this message translates to:
  /// **'この訳文を置き換えますか？'**
  String get replaceTranslationTitle;

  /// No description provided for @replaceTranslationQuestion.
  ///
  /// In ja, this message translates to:
  /// **'翻訳が完了すると、このカードの現在の訳文は編集した部分も含めて新しい訳文に置き換わります。'**
  String get replaceTranslationQuestion;

  /// No description provided for @translateOnDevice.
  ///
  /// In ja, this message translates to:
  /// **'端末上で翻訳'**
  String get translateOnDevice;

  /// No description provided for @cancelTranslation.
  ///
  /// In ja, this message translates to:
  /// **'翻訳をキャンセル'**
  String get cancelTranslation;

  /// No description provided for @translateInterrupted.
  ///
  /// In ja, this message translates to:
  /// **'Kotohaがバックグラウンドに移ったため、翻訳を中止しました。アプリを開いたまま、もう一度お試しください。'**
  String get translateInterrupted;

  /// No description provided for @translateOutputIncomplete.
  ///
  /// In ja, this message translates to:
  /// **'モデルの出力が不完全か無効です。原文の表現を変えてお試しください。'**
  String get translateOutputIncomplete;

  /// No description provided for @translateOnDeviceTooLong.
  ///
  /// In ja, this message translates to:
  /// **'原文と用語集の合計が翻訳の上限を超えています。原文を短くするか用語を減らしてください。'**
  String get translateOnDeviceTooLong;

  /// No description provided for @translateModelReadFailed.
  ///
  /// In ja, this message translates to:
  /// **'保存済みモデルを開くか検証することができませんでした。繰り返し失敗する場合は、セッションの同意を解除し、コピーを削除して元のフォルダーから再度コピーしてください。'**
  String get translateModelReadFailed;

  /// No description provided for @translateResourcesExhausted.
  ///
  /// In ja, this message translates to:
  /// **'端末のリソースが不足しています。他のアプリを閉じるか、原文を短くしてお試しください。'**
  String get translateResourcesExhausted;

  /// No description provided for @translateOnDeviceUnavailable.
  ///
  /// In ja, this message translates to:
  /// **'端末上での翻訳は利用できません。'**
  String get translateOnDeviceUnavailable;

  /// No description provided for @modelReleaseFailed.
  ///
  /// In ja, this message translates to:
  /// **'翻訳モデルを解放できませんでした。未保存の作業をコピーし、ことはを強制停止してから開き直すと、モデルを再び使用できます。'**
  String get modelReleaseFailed;

  /// No description provided for @translateOnDeviceFailed.
  ///
  /// In ja, this message translates to:
  /// **'端末上での翻訳に失敗しました。'**
  String get translateOnDeviceFailed;

  /// Heading for the in-memory text-document batch workflow.
  ///
  /// In ja, this message translates to:
  /// **'資料の一括処理'**
  String get batchTitle;

  /// Static notice explaining the batch workflow settings and that it is memory-only.
  ///
  /// In ja, this message translates to:
  /// **'一括処理の資料、進捗、出力はメモリ内だけに保持され、ワークスペースとは一緒に保存されません。資料は原文の言語、1件目の訳文の訳先言語、用語集を使って1件ずつ順番に翻訳されます。'**
  String get batchNotice;

  /// Button that imports one text document into the in-memory batch.
  ///
  /// In ja, this message translates to:
  /// **'資料を追加'**
  String get addBatchDocument;

  /// Button that discards all batch documents, progress and outputs.
  ///
  /// In ja, this message translates to:
  /// **'一括処理をクリア'**
  String get clearBatch;

  /// Button that starts sequential on-device translation of waiting batch documents.
  ///
  /// In ja, this message translates to:
  /// **'一括処理を開始'**
  String get startBatch;

  /// Button that cancels the active batch document and preserves earlier completed outputs.
  ///
  /// In ja, this message translates to:
  /// **'一括処理を停止'**
  String get stopBatch;

  /// Button that restarts the paused batch document after rechecking eligibility.
  ///
  /// In ja, this message translates to:
  /// **'一括処理を再開'**
  String get resumeBatch;

  /// Batch progress count of completed documents.
  ///
  /// In ja, this message translates to:
  /// **'{total}件中{completed}件完了'**
  String batchProgress(int completed, int total);

  /// Fixed label for a numbered batch document; no file name is shown.
  ///
  /// In ja, this message translates to:
  /// **'資料 {number}'**
  String batchDocumentNumber(int number);

  /// Batch document status before translation starts.
  ///
  /// In ja, this message translates to:
  /// **'待機中'**
  String get batchStatusWaiting;

  /// Batch document status while translation is running.
  ///
  /// In ja, this message translates to:
  /// **'翻訳中'**
  String get batchStatusTranslating;

  /// Batch document status after translation completed.
  ///
  /// In ja, this message translates to:
  /// **'完了'**
  String get batchStatusCompleted;

  /// Batch document status after cancellation or an interrupted run.
  ///
  /// In ja, this message translates to:
  /// **'停止中'**
  String get batchStatusStopped;

  /// Batch document status after translation failed.
  ///
  /// In ja, this message translates to:
  /// **'失敗'**
  String get batchStatusFailed;

  /// Review reminder shown above a completed batch output.
  ///
  /// In ja, this message translates to:
  /// **'出力は要確認です'**
  String get batchOutputNeedsReview;

  /// Notice when a document decoded to empty text and was not added to the batch.
  ///
  /// In ja, this message translates to:
  /// **'選択した資料は空です。'**
  String get batchEmptyDocumentNotice;

  /// Notice when batch resume is refused because the recorded settings or model identity changed.
  ///
  /// In ja, this message translates to:
  /// **'原文の言語、訳先の言語、用語集、またはモデルが変わりました。一括処理を再開するには元に戻すか、一括処理をクリアしてやり直してください。'**
  String get batchIdentityChangedNotice;

  /// Notice confirming one completed batch output was exported.
  ///
  /// In ja, this message translates to:
  /// **'資料の出力を書き出しました。'**
  String get exportedBatchDocumentNotice;

  /// No description provided for @clearModelConsent.
  ///
  /// In ja, this message translates to:
  /// **'セッションの同意を解除'**
  String get clearModelConsent;

  /// No description provided for @modelConsentCleared.
  ///
  /// In ja, this message translates to:
  /// **'セッションの同意を解除しました。承認は保持されていません。'**
  String get modelConsentCleared;

  /// No description provided for @modelReleaseFailure.
  ///
  /// In ja, this message translates to:
  /// **'一時フォルダーのアクセスを解除できませんでした。セッションの同意を解除しました。'**
  String get modelReleaseFailure;

  /// No description provided for @copyModelPackage.
  ///
  /// In ja, this message translates to:
  /// **'モデルパッケージをコピー'**
  String get copyModelPackage;

  /// No description provided for @modelCopyConsentTitle.
  ///
  /// In ja, this message translates to:
  /// **'このモデルパッケージをアプリにコピーしますか？'**
  String get modelCopyConsentTitle;

  /// モデルパッケージをコピーする個別同意。マニフェスト記載ファイルの合計と、メタデータを含まず端末適合性を示さない注意を含む。
  ///
  /// In ja, this message translates to:
  /// **'同じフォルダーをもう一度選んでください。ことははマニフェストと利用条件（署名付きの場合は署名も）を再確認し、パッケージ全体を検証して端末上のアプリ専用ストレージにコピーします。マニフェスト記載ファイルの申告合計: {bytes} バイト。これは一覧にあるファイルのみの合計で、マニフェスト、署名、アプリメタデータを含みません。アプリ内コピー全体の容量や端末適合性を示すものではありません。コピーはセッション終了後も残りますが、同意は保持されません。コピーだけでは翻訳は許可されません。'**
  String modelCopyConsent(int bytes);

  /// No description provided for @modelCopyChanged.
  ///
  /// In ja, this message translates to:
  /// **'選択したパッケージは、このセッションで同意したものと異なります。コピーは行われませんでした。'**
  String get modelCopyChanged;

  /// No description provided for @modelCopyPolicyUnavailable.
  ///
  /// In ja, this message translates to:
  /// **'現在のモデルファイルポリシーではコピーできません。フォルダーは選択されず、コピーも開始されていません。'**
  String get modelCopyPolicyUnavailable;

  /// No description provided for @modelCopyFailure.
  ///
  /// In ja, this message translates to:
  /// **'モデルのコピーに失敗したか、キャンセルされました。'**
  String get modelCopyFailure;

  /// No description provided for @modelCopySuccess.
  ///
  /// In ja, this message translates to:
  /// **'モデルパッケージをアプリ専用ストレージにコピーしました。翻訳の許可設定は変更されていません。'**
  String get modelCopySuccess;

  /// No description provided for @modelCopyReleaseFailure.
  ///
  /// In ja, this message translates to:
  /// **'パッケージはコピーされましたが、フォルダーへの一時アクセスを解除できませんでした。'**
  String get modelCopyReleaseFailure;

  /// No description provided for @storedModelPackages.
  ///
  /// In ja, this message translates to:
  /// **'保存済みモデルパッケージ'**
  String get storedModelPackages;

  /// No description provided for @modelManifestDigest.
  ///
  /// In ja, this message translates to:
  /// **'マニフェスト SHA-256（パッケージ識別子のみ）: {digest}'**
  String modelManifestDigest(String digest);

  /// No description provided for @modelStoredListFailure.
  ///
  /// In ja, this message translates to:
  /// **'保存済みモデルパッケージの一覧を表示できませんでした。'**
  String get modelStoredListFailure;

  /// No description provided for @modelStoredUnsupportedFormat.
  ///
  /// In ja, this message translates to:
  /// **'保存済みモデルパッケージは、サポートされていない以前の開発版形式です。データは変更していません。復旧を手配する前にアプリデータを消去しないでください。'**
  String get modelStoredUnsupportedFormat;

  /// No description provided for @modelStoredEmpty.
  ///
  /// In ja, this message translates to:
  /// **'保存済みのモデルパッケージはありません。'**
  String get modelStoredEmpty;

  /// No description provided for @modelStoredEnd.
  ///
  /// In ja, this message translates to:
  /// **'これ以上、保存済みのモデルパッケージはありません。'**
  String get modelStoredEnd;

  /// No description provided for @modelStoredFirstPage.
  ///
  /// In ja, this message translates to:
  /// **'最初のページ'**
  String get modelStoredFirstPage;

  /// No description provided for @modelStoredNextPage.
  ///
  /// In ja, this message translates to:
  /// **'次のページ'**
  String get modelStoredNextPage;

  /// No description provided for @reviewStoredModel.
  ///
  /// In ja, this message translates to:
  /// **'利用条件をオフラインで確認'**
  String get reviewStoredModel;

  /// No description provided for @deleteStoredModel.
  ///
  /// In ja, this message translates to:
  /// **'コピーを削除'**
  String get deleteStoredModel;

  /// No description provided for @modelDeleteTitle.
  ///
  /// In ja, this message translates to:
  /// **'保存済みモデルパッケージを削除しますか？'**
  String get modelDeleteTitle;

  /// No description provided for @modelDeleteConfirmation.
  ///
  /// In ja, this message translates to:
  /// **'モデル {id} のマニフェスト SHA-256 {manifestDigest} に該当するアプリ内コピーを削除しますか？元のフォルダーには影響しません。'**
  String modelDeleteConfirmation(String id, String manifestDigest);

  /// No description provided for @modelDeleteFailure.
  ///
  /// In ja, this message translates to:
  /// **'保存済みモデルパッケージを削除できませんでした。'**
  String get modelDeleteFailure;

  /// No description provided for @modelDeleteSuccess.
  ///
  /// In ja, this message translates to:
  /// **'保存済みモデルパッケージを削除しました。'**
  String get modelDeleteSuccess;

  /// No description provided for @modelDeleteInUse.
  ///
  /// In ja, this message translates to:
  /// **'このモデルパッケージは使用中、またはジョブから参照されています。保存済みのコピーは削除されませんでした。'**
  String get modelDeleteInUse;

  /// No description provided for @verifyModelFiles.
  ///
  /// In ja, this message translates to:
  /// **'モデルファイルを検証'**
  String get verifyModelFiles;

  /// No description provided for @modelIntegrityConsentTitle.
  ///
  /// In ja, this message translates to:
  /// **'宣言されたモデルファイルを読み取ってハッシュ化しますか？'**
  String get modelIntegrityConsentTitle;

  /// No description provided for @modelIntegrityConsent.
  ///
  /// In ja, this message translates to:
  /// **'続行すると、ことははパッケージフォルダーの選択を求め、マニフェストと利用条件を読み取り、宣言されたモデルファイルをその場でストリーミングしてSHA-256ハッシュを計算します。このセッションですでに確認したパッケージの場合は、マニフェストと利用条件をこのセッションの確認内容とも照合します。モデルファイルのバイト列はアプリにコピー・保存しません。この確認だけでは翻訳は許可されません。ハッシュが一致しても、出所・真正性・ライセンス上の権利を証明するものではありません。'**
  String get modelIntegrityConsent;

  /// No description provided for @modelIntegrityConfirm.
  ///
  /// In ja, this message translates to:
  /// **'読み取ってハッシュ化'**
  String get modelIntegrityConfirm;

  /// No description provided for @cancelModelCheck.
  ///
  /// In ja, this message translates to:
  /// **'モデルの検証をキャンセル'**
  String get cancelModelCheck;

  /// No description provided for @cancelModelCopy.
  ///
  /// In ja, this message translates to:
  /// **'モデルのコピーをキャンセル'**
  String get cancelModelCopy;

  /// No description provided for @modelIntegrityCancel.
  ///
  /// In ja, this message translates to:
  /// **'キャンセル'**
  String get modelIntegrityCancel;

  /// No description provided for @modelIntegritySuccess.
  ///
  /// In ja, this message translates to:
  /// **'申告されたモデルファイルのハッシュがマニフェストと一致しました。この確認だけでは翻訳は許可されません。'**
  String get modelIntegritySuccess;

  /// No description provided for @modelIntegrityFailure.
  ///
  /// In ja, this message translates to:
  /// **'モデルファイルの検証に失敗したか、検証がキャンセルされました。'**
  String get modelIntegrityFailure;

  /// No description provided for @modelBindingActive.
  ///
  /// In ja, this message translates to:
  /// **'検証したファイルは、このセッションで確認したモデルと一致しました。'**
  String get modelBindingActive;

  /// No description provided for @modelBindingFailed.
  ///
  /// In ja, this message translates to:
  /// **'検証したファイルを、このセッションで確認したモデルに関連付けられませんでした。'**
  String get modelBindingFailed;

  /// No description provided for @modelBindingInUse.
  ///
  /// In ja, this message translates to:
  /// **'このモデルは使用中です。このセッションの同意内容は変更されていません。処理が終了してからもう一度お試しください。'**
  String get modelBindingInUse;

  /// 原文から解析したブロック一覧の見出し。
  ///
  /// In ja, this message translates to:
  /// **'原文の構成'**
  String get documentOutline;

  /// 構成が解析対象の先頭または表示件数の上限を超えた原文の一部を省略したときの案内。
  ///
  /// In ja, this message translates to:
  /// **'構成は原文の先頭のみを表示します。全文は引き続き編集できます。'**
  String get documentOutlineTruncated;

  /// 原文に表示できるブロックがないときの案内。
  ///
  /// In ja, this message translates to:
  /// **'原文にはまだブロックがありません。'**
  String get documentOutlineEmpty;

  /// 解析した文字列が空のブロックに付ける代替ラベル。
  ///
  /// In ja, this message translates to:
  /// **'（空のブロック）'**
  String get documentOutlineUntitled;

  /// 原文の構成をローカルで絞り込む入力欄のラベル。
  ///
  /// In ja, this message translates to:
  /// **'構成を検索'**
  String get documentOutlineSearch;

  /// 原文の構成をローカルで絞り込む入力欄のヒント。
  ///
  /// In ja, this message translates to:
  /// **'構成の項目を絞り込む'**
  String get documentOutlineSearchHint;

  /// 空でない検索語に一致する構成の項目がないときの案内。
  ///
  /// In ja, this message translates to:
  /// **'検索に一致する構成の項目はありません。'**
  String get documentOutlineNoMatches;

  /// 検索に一致する構成の項目が表示件数の上限を超えたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'一致する構成の項目は最初の200件のみ表示します。'**
  String get documentOutlineMatchesTruncated;

  /// 解析範囲は全文だが構成の項目が表示件数の上限を超えたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'構成の項目は最初の200件のみ表示します。全文は引き続き編集できます。'**
  String get documentOutlineEntriesTruncated;

  /// ローカルのテキスト形式に関する対応範囲の見出し。
  ///
  /// In ja, this message translates to:
  /// **'テキスト形式の対応範囲'**
  String get documentFormatSupport;

  /// ローカルのテキストリーダーが認識するブロックの種類。
  ///
  /// In ja, this message translates to:
  /// **'ローカルで認識: 見出し、段落、リスト項目、コードブロック。'**
  String get documentFormatSupportHandled;

  /// ローカルのテキストリーダーが保持するものと出力形式。
  ///
  /// In ja, this message translates to:
  /// **'原文のテキストとブロックの正確な範囲は編集可能なまま維持し、出力はプレーンテキストです。'**
  String get documentFormatSupportPreserved;

  /// ローカルのテキストリーダーが変換しないため利用者が確認する項目。
  ///
  /// In ja, this message translates to:
  /// **'インライン装飾、数字、リンク、プレースホルダーは変換しません。手動で確認してください。'**
  String get documentFormatSupportReview;

  /// 構成の項目に表示するローカルの確認案内接頭辞。
  ///
  /// In ja, this message translates to:
  /// **'確認:'**
  String get documentReviewLabel;

  /// 数字を含む原文に対する確認案内。
  ///
  /// In ja, this message translates to:
  /// **'数字'**
  String get documentReviewNumber;

  /// ウェブまたはメールのリンクを含む原文に対する確認案内。
  ///
  /// In ja, this message translates to:
  /// **'リンク'**
  String get documentReviewLink;

  /// プレースホルダーを含む原文に対する確認案内。
  ///
  /// In ja, this message translates to:
  /// **'プレースホルダー'**
  String get documentReviewPlaceholder;

  /// インラインのコード表記を含む原文に対する確認案内。
  ///
  /// In ja, this message translates to:
  /// **'コード'**
  String get documentReviewCode;

  /// 訳文に残っていない数字を、その値とともに示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'数字 {token}'**
  String documentReviewNumberNamed(String token);

  /// 訳文に残っていないリンクを、その値とともに示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'リンク {token}'**
  String documentReviewLinkNamed(String token);

  /// 訳文に残っていないプレースホルダーを、その値とともに示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'プレースホルダー {token}'**
  String documentReviewPlaceholderNamed(String token);

  /// 訳文に残っていないコード表記を、その値とともに示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'コード {token}'**
  String documentReviewCodeNamed(String token);

  /// 訳文に残っていない見出しレベルを示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'見出しレベル {level}'**
  String documentReviewHeadingLevel(String level);

  /// 原文のリスト項目が訳文に残っていないことを示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'リスト項目'**
  String get documentReviewListItem;

  /// 原文のコードブロックが訳文に残っていないことを示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'コードブロック'**
  String get documentReviewCodeBlock;

  /// 原文のタブ文字が訳文に残っていないことを示す確認案内。
  ///
  /// In ja, this message translates to:
  /// **'タブ区切り'**
  String get documentReviewTabSeparator;

  /// 訳文にない原文の保持対象トークンや文書ブロック記号を示すローカルの案内。
  ///
  /// In ja, this message translates to:
  /// **'確認: 原文にある {details} が訳文にありません。'**
  String structureReviewHint(String details);

  /// ローカルの確認案内がある構成の項目だけを表示する切り替え。
  ///
  /// In ja, this message translates to:
  /// **'確認が必要な項目のみ'**
  String get documentOutlineReviewOnly;

  /// 確認のみの絞り込みで構成の項目がすべて隠れたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'ローカルで確認が必要な構成の項目はありません。'**
  String get documentOutlineNoReviewMatches;

  /// No description provided for @findReplaceTitle.
  ///
  /// In ja, this message translates to:
  /// **'検索と置換'**
  String get findReplaceTitle;

  /// No description provided for @findReplaceShortcut.
  ///
  /// In ja, this message translates to:
  /// **'Ctrl+F / ⌘+F'**
  String get findReplaceShortcut;

  /// No description provided for @findTarget.
  ///
  /// In ja, this message translates to:
  /// **'検索対象'**
  String get findTarget;

  /// No description provided for @findSourceTarget.
  ///
  /// In ja, this message translates to:
  /// **'原文'**
  String get findSourceTarget;

  /// 検索と置換の対象となる番号付き訳文のラベル。
  ///
  /// In ja, this message translates to:
  /// **'{number}件目の訳文'**
  String findTranslationTarget(int number);

  /// No description provided for @findQuery.
  ///
  /// In ja, this message translates to:
  /// **'検索語'**
  String get findQuery;

  /// No description provided for @findReplacement.
  ///
  /// In ja, this message translates to:
  /// **'置換後の文字列'**
  String get findReplacement;

  /// No description provided for @findLiteralNotice.
  ///
  /// In ja, this message translates to:
  /// **'検索はリテラル一致で大文字と小文字を区別します。下書きはメモリ内に保持されます。'**
  String get findLiteralNotice;

  /// No description provided for @findNextButton.
  ///
  /// In ja, this message translates to:
  /// **'次を検索'**
  String get findNextButton;

  /// No description provided for @replaceButton.
  ///
  /// In ja, this message translates to:
  /// **'置換'**
  String get replaceButton;

  /// No description provided for @replaceAllButton.
  ///
  /// In ja, this message translates to:
  /// **'すべて置換'**
  String get replaceAllButton;

  /// No description provided for @findMatchFound.
  ///
  /// In ja, this message translates to:
  /// **'一致する文字列が見つかりました。'**
  String get findMatchFound;

  /// No description provided for @findNoMatch.
  ///
  /// In ja, this message translates to:
  /// **'一致する文字列はありません。'**
  String get findNoMatch;

  /// No description provided for @findSelectionMismatch.
  ///
  /// In ja, this message translates to:
  /// **'置換するには、一致する文字列を選択してください。'**
  String get findSelectionMismatch;

  /// 検索と置換で置換した件数。
  ///
  /// In ja, this message translates to:
  /// **'{count}件を置換しました。'**
  String findReplacedCount(int count);

  /// 置換結果がエディターの上限を超えるためすべて置換を拒否したときに表示する検索ステータスのメッセージ。
  ///
  /// In ja, this message translates to:
  /// **'置換後のテキストがエディターの上限を超えるため、置換しませんでした。テキストは変更されていません。'**
  String get findLimitExceeded;

  /// JSON原文の文字列値を編集する折りたたみパネルのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'JSONの文字列値'**
  String get structuredJsonTitle;

  /// JSON原文に含まれる文字列値の件数を示すステータス。
  ///
  /// In ja, this message translates to:
  /// **'{count}件の文字列値が見つかりました。'**
  String structuredJsonAvailable(int count);

  /// JSON原文を編集用に解析できないときの案内。
  ///
  /// In ja, this message translates to:
  /// **'原文は有効なJSONではありません。値を編集する前に原文を修正してください。'**
  String get structuredJsonInvalid;

  /// 原文がサイズ上限を超えたため解析せずに表示する案内。
  ///
  /// In ja, this message translates to:
  /// **'原文が大きすぎてJSONエディターで編集できません。短くしてください。'**
  String get structuredJsonTooLarge;

  /// 文字列値が表示上限を超えたときに表示する案内。
  ///
  /// In ja, this message translates to:
  /// **'文字列値が多すぎるため、ここでは編集できません。原文を短くしてください。'**
  String get structuredJsonTooMany;

  /// CSV/TSV原文の表のセルを編集するパネルのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'表のセル（CSV/TSV）'**
  String get structuredCsvTitle;

  /// CSV/TSV原文に含まれるセルの件数を示すステータス。
  ///
  /// In ja, this message translates to:
  /// **'{count}件のセルが見つかりました。'**
  String structuredCsvAvailable(int count);

  /// 表の原文を編集用に解析できないときに表示する通知。
  ///
  /// In ja, this message translates to:
  /// **'原文が正しい表ではありません。セルを編集する前に引用符と列数を直してください。'**
  String get structuredCsvInvalid;

  /// 表の原文がエディタのサイズ上限を超え、解析されないときに表示する通知。
  ///
  /// In ja, this message translates to:
  /// **'表の編集には原文が大きすぎます。短くしてからセルを編集してください。'**
  String get structuredCsvTooLarge;

  /// 表の原文にパネルが表示できる以上のセルがあるときに表示する通知。
  ///
  /// In ja, this message translates to:
  /// **'セルが多すぎるためここでは編集できません。原文を短くしてからセルを編集してください。'**
  String get structuredCsvTooMany;

  /// 編集できる表のセル1つの、行と列を示すラベル。
  ///
  /// In ja, this message translates to:
  /// **'行 {row} · {name}'**
  String structuredCsvCellLabel(int row, String name);

  /// 表の見出しがない列に使う列名。
  ///
  /// In ja, this message translates to:
  /// **'列 {column}'**
  String structuredCsvColumnLabel(int column);

  /// CSV/TSVの表エディタを開くボタンのラベル。
  ///
  /// In ja, this message translates to:
  /// **'表として編集'**
  String get structuredCsvOpen;

  /// XML原文のテキストと属性値を編集するパネルのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'XMLの値'**
  String get structuredXmlTitle;

  /// XML原文に含まれる値の件数を示すステータス。
  ///
  /// In ja, this message translates to:
  /// **'{count}件の値が見つかりました。'**
  String structuredXmlAvailable(int count);

  /// XML原文を編集用に解析できないときに表示する通知。
  ///
  /// In ja, this message translates to:
  /// **'原文が正しいXMLではありません。値を編集する前にマークアップを直してください。'**
  String get structuredXmlInvalid;

  /// XML原文がエディタのサイズ上限を超え、解析されないときに表示する通知。
  ///
  /// In ja, this message translates to:
  /// **'XMLの編集には原文が大きすぎます。短くしてから値を編集してください。'**
  String get structuredXmlTooLarge;

  /// XML原文にパネルが表示できる以上の値があるときに表示する通知。
  ///
  /// In ja, this message translates to:
  /// **'値が多すぎるためここでは編集できません。原文を短くしてから値を編集してください。'**
  String get structuredXmlTooMany;

  /// XMLの値エディタを開くボタンのラベル。
  ///
  /// In ja, this message translates to:
  /// **'XMLの値を編集'**
  String get structuredXmlOpen;

  /// 空欄の訳文は原文の値を保持することを示す、各値の入力欄のヒント。
  ///
  /// In ja, this message translates to:
  /// **'訳文（空欄なら原文のまま）'**
  String get structuredEmptyHint;

  /// 訳文を原文の文書に書き戻せないときに表示する通知。
  ///
  /// In ja, this message translates to:
  /// **'このテキストは文書に書き戻せません。形式が表せない文字を削除してからやり直してください。'**
  String get structuredWriteFailed;

  /// 空でない訳文を原文に書き戻すボタンのラベル。
  ///
  /// In ja, this message translates to:
  /// **'訳文を適用'**
  String get structuredApply;

  /// 訳文を原文に書き戻した後に表示するステータス。
  ///
  /// In ja, this message translates to:
  /// **'訳文を原文に適用しました。'**
  String get structuredApplied;

  /// 暗号化保存で作業内容を保存するボタンのラベル。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を保存'**
  String get saveWorkspace;

  /// 保存がデバイス上で暗号化されることを説明する案内。
  ///
  /// In ja, this message translates to:
  /// **'保存すると原文とすべての訳文をこのデバイスの保護ストアに暗号化して保存します。開けるのはこのデバイスのみです。'**
  String get saveWorkspaceNotice;

  /// A successful save did not include edits made while saving.
  ///
  /// In ja, this message translates to:
  /// **'変更前の作業内容を保存しました。最新の編集内容を含めるには、もう一度保存してください。'**
  String get savedEarlierWorkspaceNotice;

  /// 作業内容を保存したことを伝える案内。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を保存しました。'**
  String get savedWorkspaceNotice;

  /// 作業内容の保存に失敗したときの案内。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を保存できませんでした。'**
  String get saveWorkspaceFailureNotice;

  /// 暗号化保存が利用できない場合の案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化保存を利用できません。作業内容は一時的なままです。'**
  String get draftSaveUnavailableNotice;

  /// 保存された作業内容の読み込みに失敗したときの固定案内。
  ///
  /// In ja, this message translates to:
  /// **'保存された作業内容を復元できませんでした。'**
  String get draftRestoreFailureNotice;

  /// 暗号化された保存済み作業内容が未対応のKotoha形式だったときに表示します。保存データは変更されません。
  ///
  /// In ja, this message translates to:
  /// **'保存された作業内容は、このビルドが対応していない形式です。保存データは変更していません。作成元のビルドでエクスポートしてください。'**
  String get draftUnsupportedFormatNotice;

  /// 保存された下書きから作業内容を復元したことを伝える案内。
  ///
  /// In ja, this message translates to:
  /// **'保存された下書きから作業内容を復元しました。'**
  String get restoredDraftNotice;

  /// 編集した一時的なバッチ結果をクリアする前に表示する確認ダイアログのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'編集したバッチ結果をクリアしますか？'**
  String get clearEditedBatchTitle;

  /// バッチをクリアすると、保存済みの作業内容に含まれない編集済みの結果が破棄されることを説明する。
  ///
  /// In ja, this message translates to:
  /// **'編集したバッチ結果は一時的なデータです。クリアすると失われます。残す場合は、先に書き出してください。'**
  String get clearEditedBatchQuestion;

  /// 編集したバッチ結果はメモリ内だけに保持され、通常の作業内容の下書きには含まれないことを説明する。
  ///
  /// In ja, this message translates to:
  /// **'編集したバッチ結果は保存済みの作業内容には含まれず、終了すると失われます。残す場合は、先に書き出してください。'**
  String get batchOutputExitQuestion;

  /// 通常の作業内容を保存する一方、メモリ内だけのバッチ結果を明示的に破棄して終了する操作。
  ///
  /// In ja, this message translates to:
  /// **'作業内容を保存し、バッチ編集を破棄して終了'**
  String get saveWorkspaceDiscardBatchExit;

  /// 通常の未保存編集とメモリ内だけのバッチ結果を両方破棄して終了する操作。
  ///
  /// In ja, this message translates to:
  /// **'作業内容とバッチ編集を破棄'**
  String get discardWorkspaceBatchExit;

  /// 通常の作業内容は保存済みの場合に、メモリ内だけのバッチ結果を明示的に破棄して終了する操作。
  ///
  /// In ja, this message translates to:
  /// **'バッチ編集を破棄して終了'**
  String get discardBatchAndExit;

  /// 未保存の編集を残したまま終了しようとしたときの確認ダイアログのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'未保存の編集があります'**
  String get unsavedWorkspaceTitle;

  /// 未保存の編集を残して終了しようとしたときの確認ダイアログの説明。ボタンで保存・破棄・取り消しを選ぶ。
  ///
  /// In ja, this message translates to:
  /// **'保存していない編集は、終了すると失われます。'**
  String get unsavedWorkspaceQuestion;

  /// 未保存の編集を保存してから終了する確認ダイアログのボタン。暗号化された下書きストアがある場合だけ表示する。
  ///
  /// In ja, this message translates to:
  /// **'保存して終了'**
  String get saveAndExit;

  /// 未保存の編集を破棄して終了する確認ダイアログのボタン。
  ///
  /// In ja, this message translates to:
  /// **'破棄して終了'**
  String get discardWorkspace;

  /// Title of the dialog shown when startup draft loading completes after the user has edited the workspace.
  ///
  /// In ja, this message translates to:
  /// **'編集中の内容と保存済みの作業内容が見つかりました'**
  String get draftLoadConflictTitle;

  /// Explains the two explicit choices when an asynchronously loaded draft conflicts with live edits.
  ///
  /// In ja, this message translates to:
  /// **'現在の編集内容を保持しますか、それとも保存済みの作業内容で置き換えますか？現在の編集内容を保持した場合、保存するまでは保存済みの内容は変わりません。'**
  String get draftLoadConflictQuestion;

  /// Keeps live edits after startup draft loading finds a different saved workspace.
  ///
  /// In ja, this message translates to:
  /// **'現在の編集内容を保持'**
  String get draftLoadConflictKeepCurrent;

  /// Replaces live edits with the committed workspace found during startup loading.
  ///
  /// In ja, this message translates to:
  /// **'保存済みの作業内容を使う'**
  String get draftLoadConflictUseSaved;

  /// Notice after the user keeps live edits over a different committed workspace.
  ///
  /// In ja, this message translates to:
  /// **'現在の編集内容を保持しました。保存すると保存済みの内容を置き換えます。'**
  String get draftLoadConflictKeptNotice;

  /// 中断された保存の回復ダイアログのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'未完了の保存があります'**
  String get draftPendingTitle;

  /// 中断された保存の回復ダイアログの質問。
  ///
  /// In ja, this message translates to:
  /// **'中断された保存が見つかりました。再開、破棄、または後で回復するために保持できます。'**
  String get draftPendingQuestion;

  /// 中断された保存を再開するボタン。
  ///
  /// In ja, this message translates to:
  /// **'再開'**
  String get draftResumePending;

  /// 中断された保存を破棄するボタン。
  ///
  /// In ja, this message translates to:
  /// **'破棄'**
  String get draftDiscardPending;

  /// 中断された保存を後で使うために保持するボタン。
  ///
  /// In ja, this message translates to:
  /// **'後で使うために保持'**
  String get draftPreservePending;

  /// 未完了の保存の処理に失敗したときの案内。
  ///
  /// In ja, this message translates to:
  /// **'未完了の保存を処理できませんでした。編集中の内容は保持されています。'**
  String get draftRecoveryFailureNotice;

  /// 作業内容を暗号化バックアップとして書き出す操作のラベル。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップを書き出す'**
  String get exportBackup;

  /// バックアップの書き出しが選択した暗号化ファイルを書き出すこととパスフレーズ保管を説明する案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップをファイルに書き出します。作業内容は一時的なままです。パスフレーズは復旧できないため大切に保管してください。'**
  String get exportBackupNotice;

  /// 暗号化バックアップから作業内容を復元する操作のラベル。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップを復元'**
  String get restoreBackup;

  /// バックアップの復元が現在の作業内容を置き換えることを説明する案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップファイルを読み込み、現在の原文と訳文を置き換えます。'**
  String get restoreBackupNotice;

  /// バックアップのパスフレーズ入力ダイアログのタイトル。
  ///
  /// In ja, this message translates to:
  /// **'バックアップのパスフレーズ'**
  String get backupPassphraseTitle;

  /// バックアップのパスフレーズ入力ダイアログの質問。
  ///
  /// In ja, this message translates to:
  /// **'バックアップのパスフレーズを入力します。アプリには保存されません。'**
  String get backupPassphraseQuestion;

  /// バックアップのパスフレーズ入力欄のラベル。
  ///
  /// In ja, this message translates to:
  /// **'パスフレーズ'**
  String get backupPassphraseLabel;

  /// 入力したバックアップのパスフレーズを確定するボタン。
  ///
  /// In ja, this message translates to:
  /// **'続ける'**
  String get backupPassphraseConfirm;

  /// 内容がないのに暗号化バックアップを求められたときの案内。
  ///
  /// In ja, this message translates to:
  /// **'バックアップするには原文または訳文を入力してください。'**
  String get emptyBackupExportNotice;

  /// 暗号化バックアップの書き出し完了を伝える案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップを書き出しました。'**
  String get exportedBackupNotice;

  /// 暗号化バックアップの書き出しに失敗したときの案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップを書き出せませんでした。'**
  String get backupExportFailureNotice;

  /// 暗号化バックアップの復元完了を伝える案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップを復元しました。'**
  String get restoredBackupNotice;

  /// 暗号化バックアップの読み込みや復元に失敗したときの案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップを復元できませんでした。'**
  String get restoreBackupFailureNotice;

  /// 暗号化バックアップの提供元がこの端末で利用できないときの案内。
  ///
  /// In ja, this message translates to:
  /// **'暗号化バックアップはこのデバイスでは利用できません。'**
  String get backupUnavailableNotice;

  /// 利用者が管理する用語一覧の見出し。
  ///
  /// In ja, this message translates to:
  /// **'用語集'**
  String get glossaryTitle;

  /// 用語を1件追加するダイアログを開きます。
  ///
  /// In ja, this message translates to:
  /// **'用語を追加'**
  String get glossaryAdd;

  /// 既存の用語を変更するときのダイアログ見出し。
  ///
  /// In ja, this message translates to:
  /// **'用語を編集'**
  String get glossaryEdit;

  /// 用語がないときの表示。
  ///
  /// In ja, this message translates to:
  /// **'用語はまだありません。用語を追加すると表記をそろえられます。'**
  String get glossaryEmpty;

  /// 原文側の用語欄のラベル。
  ///
  /// In ja, this message translates to:
  /// **'用語'**
  String get glossaryTerm;

  /// 訳文で使いたい表記のラベル。
  ///
  /// In ja, this message translates to:
  /// **'優先する訳語'**
  String get glossaryRendering;

  /// 訳先言語が空のときの案内。用語はすべての訳先言語に適用されます。
  ///
  /// In ja, this message translates to:
  /// **'指定なし'**
  String get glossaryAnyLanguage;

  /// 用語の削除ボタンのツールチップ。
  ///
  /// In ja, this message translates to:
  /// **'用語を削除'**
  String get glossaryDelete;

  /// 用語ダイアログを保存します。
  ///
  /// In ja, this message translates to:
  /// **'保存'**
  String get glossarySave;

  /// 用語ダイアログを破棄します。
  ///
  /// In ja, this message translates to:
  /// **'キャンセル'**
  String get glossaryCancel;

  /// 用語集へまとめて貼り付けるダイアログを開きます。
  ///
  /// In ja, this message translates to:
  /// **'用語を貼り付け'**
  String get glossaryPasteTerms;

  /// 現在の用語集をタブ区切りでクリップボードへコピーします。
  ///
  /// In ja, this message translates to:
  /// **'用語をコピー'**
  String get glossaryCopyTerms;

  /// 用語リストを貼り付けるダイアログの見出し。
  ///
  /// In ja, this message translates to:
  /// **'用語集を貼り付け'**
  String get glossaryPasteTitle;

  /// 貼り付ける用語リストの入力欄のラベル。
  ///
  /// In ja, this message translates to:
  /// **'用語リスト'**
  String get glossaryPasteInput;

  /// 貼り付ける形式の説明。
  ///
  /// In ja, this message translates to:
  /// **'1行に1用語。用語、優先する訳語、原言語、訳先言語をタブで区切ります。末尾の空欄は省略できます。'**
  String get glossaryPasteHint;

  /// 読み取れた用語の件数。
  ///
  /// In ja, this message translates to:
  /// **'追加できる用語: {count}'**
  String glossaryPasteSummary(int count);

  /// 読み取れなかった行の件数。
  ///
  /// In ja, this message translates to:
  /// **'読み取れない行: {count}'**
  String glossaryPasteInvalid(int count);

  /// 読み取った用語を用語集へ追加します。
  ///
  /// In ja, this message translates to:
  /// **'用語を追加'**
  String get glossaryPasteAdd;

  /// 貼り付けた用語がすべて既存と同じときの案内。
  ///
  /// In ja, this message translates to:
  /// **'追加する新しい用語はありません。'**
  String get glossaryPasteNothingNew;

  /// 用語集をコピーした後の案内。
  ///
  /// In ja, this message translates to:
  /// **'用語集をコピーしました。'**
  String get glossaryCopied;

  /// 原文の用語に対応する訳語が訳文にないことを示すローカルの案内。details は用語と訳語を示します。
  ///
  /// In ja, this message translates to:
  /// **'用語集: 訳文に {details} がありません。'**
  String glossaryReviewHint(String details);

  /// No description provided for @importLocalPlamo.
  ///
  /// In ja, this message translates to:
  /// **'ローカルフォルダーから PLaMo を読み込む'**
  String get importLocalPlamo;

  /// No description provided for @modelLocalImportDescription.
  ///
  /// In ja, this message translates to:
  /// **'個人利用のため、ご自身で用意した PLaMo のフォルダーを選択してください。利用条件を表示する前に、ことははモデルファイルの読み取りとハッシュ化について同意を求めます。\n{files}'**
  String modelLocalImportDescription(String files);

  /// No description provided for @modelLocalFilesTitle.
  ///
  /// In ja, this message translates to:
  /// **'固定されたファイルのダイジェスト'**
  String get modelLocalFilesTitle;

  /// No description provided for @modelLocalFileBinding.
  ///
  /// In ja, this message translates to:
  /// **'ファイル {path}: {bytes} バイト、SHA-256 {sha256}'**
  String modelLocalFileBinding(String path, int bytes, String sha256);

  /// No description provided for @modelLocalResourceLimitations.
  ///
  /// In ja, this message translates to:
  /// **'必要なピークメモリ量は不明です。この端末での実行性能は測定していません。'**
  String get modelLocalResourceLimitations;

  /// Action that opens the manual subtitle cue editor.
  ///
  /// In ja, this message translates to:
  /// **'字幕キューを編集'**
  String get subtitleTimingButton;

  /// Title of the manual subtitle cue editor.
  ///
  /// In ja, this message translates to:
  /// **'字幕キューを編集'**
  String get subtitleTimingTitle;

  /// Current cue number and total cues in the subtitle cue editor.
  ///
  /// In ja, this message translates to:
  /// **'字幕{number} / {total}'**
  String subtitleTimingCueNumber(int number, int total);

  /// Start timestamp field in the subtitle timing editor.
  ///
  /// In ja, this message translates to:
  /// **'開始時刻'**
  String get subtitleTimingStart;

  /// End timestamp field in the subtitle timing editor.
  ///
  /// In ja, this message translates to:
  /// **'終了時刻'**
  String get subtitleTimingEnd;

  /// WebVTT whole-cue speaker name field; not present for SRT.
  ///
  /// In ja, this message translates to:
  /// **'話者（WebVTT）'**
  String get subtitleTimingSpeaker;

  /// Validation feedback for an invalid WebVTT speaker name.
  ///
  /// In ja, this message translates to:
  /// **'話者名は1行で入力し、「&」「<」「>」は使用しないでください。'**
  String get subtitleTimingSpeakerInvalid;

  /// Explanation when voice markup is not a single whole-cue span.
  ///
  /// In ja, this message translates to:
  /// **'ここで編集できるのは、字幕全体を囲む単一の話者タグだけです。'**
  String get subtitleTimingSpeakerUnsupported;

  /// WebVTT subtitle cue box width percentage field.
  ///
  /// In ja, this message translates to:
  /// **'字幕幅 (%)'**
  String get subtitleTimingWidth;

  /// Allowed WebVTT cue width range and the default for an empty field.
  ///
  /// In ja, this message translates to:
  /// **'0～100。小数を入力できます。空欄は既定の100%です。'**
  String get subtitleTimingWidthHint;

  /// Validation feedback for a WebVTT cue width outside the supported percentage range.
  ///
  /// In ja, this message translates to:
  /// **'0～100で入力してください（小数も可）。形式不明または重複した幅設定は変更できません。'**
  String get subtitleTimingWidthInvalid;

  /// Tooltip for moving to the previous subtitle cue.
  ///
  /// In ja, this message translates to:
  /// **'前の字幕'**
  String get subtitleTimingPreviousCue;

  /// Tooltip for moving to the next subtitle cue.
  ///
  /// In ja, this message translates to:
  /// **'次の字幕'**
  String get subtitleTimingNextCue;

  /// Tooltip for splitting a two-line cue at its existing line break.
  ///
  /// In ja, this message translates to:
  /// **'行の境目で分割'**
  String get subtitleTimingSplitCue;

  /// Tooltip for merging the current cue with the following compatible cue.
  ///
  /// In ja, this message translates to:
  /// **'次の字幕と結合'**
  String get subtitleTimingMergeNextCue;

  /// Validation feedback for invalid timestamp syntax or when the end time is not later than the start time.
  ///
  /// In ja, this message translates to:
  /// **'このファイルの時刻形式で入力し、終了時刻を開始時刻より後にしてください。'**
  String get subtitleTimingInvalid;

  /// Applies the cue edits from the subtitle editor.
  ///
  /// In ja, this message translates to:
  /// **'字幕の編集を反映'**
  String get subtitleTimingApply;

  /// Notice when the source changes before cue edits can be applied.
  ///
  /// In ja, this message translates to:
  /// **'原文が変更されたため、字幕の編集は反映されませんでした。'**
  String get subtitleTimingChanged;

  /// Notice when canonical subtitle output would exceed the supported source size.
  ///
  /// In ja, this message translates to:
  /// **'編集後の字幕が対応サイズを超えるため、反映されませんでした。'**
  String get subtitleTimingTooLarge;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ja'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ja':
      return AppLocalizationsJa();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
