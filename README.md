# Kotoha (ことは) — development-build user guide

> **For the current development build only.** This is not release documentation.
> Do not treat it as release documentation until it has been checked against an
> exact retained artifact (see [Distribution evidence gates](design/distribution_evidence.md)).
> Development builds may carry toolchain debug or ad-hoc signatures; none is
> publisher-signed or notarised, and none is a consumer release. See
> [Builds](#builds-development-signing-status) below.

## Read this first

- **Manual workspace and limited Android local translation.** Enter a source
  text, add target languages, and type translations yourself. Manual editing,
  import and export remain installable at the app's existing Android minimum
  API level, including 32-bit ARM devices. **Translate on device** appears only
  when the native runtime reports API 35+ and a 64-bit `arm64-v8a` or `x86_64`
  process; other Android versions and ABIs have no local translation route. The
  route uses only the exact user-supplied PLaMo 3 Translate 0.8B Q4_K_M package
  and English ↔ Japanese directions. Review the package terms and grant separate
  runtime consent for each session; inference runs on-device without a remote
  translation service, and Kotoha never bundles or downloads the model. Other
  models and directions, and non-Android platforms, have no local translation
  route. Generated text stays in memory and starts pending review; check it
  against the source before explicitly saving. Kotoha makes no general
  translation-quality claim. The route retries truncated passages in smaller
  pieces and leaves the card unchanged if translation cannot finish. See
  [Translation-route audit](design/translation_route_audit.md).
- **Unsaved edits live in memory only** (masked while inactive; see
  [Privacy and platform limits](#privacy-and-platform-limits)). Back, window
  close and quit ask before unsaved edits are lost; where an encrypted draft
  store is available, the prompt can save them and then exit. If you edit
  while saving, Kotoha stays open and asks you to save again. Explicit
  **Save workspace** in development builds writes an authenticated encrypted
  draft through the platform protected-key store where one is selected and
  available (Windows DPAPI/CNG, Apple Keychain+CommonCrypto, Android
  Keystore); the saved draft is restored at startup. Older Kotoha draft
  formats are unsupported: this build leaves their stored bytes unchanged
  and does not migrate them. Export an older draft from the build that created
  it before switching. If a current-format saved workspace finishes loading
  after editing begins, Kotoha asks whether to keep current edits or use the
  saved workspace; the stored copy's contents are not replaced until an
  explicit save. Where no store is available, saving is unavailable and fails
  closed.
  There is no plaintext draft persistence and no plaintext fallback.
- **Encrypted portable backup** (passphrase, production profile
  `argon2id13-interactive-v1`) is a separate development-build route on
  macOS/Windows (desktop picker), Android (system document flow,
  emulator-proven), and iOS (native document flow; export-to-restore byte
  round trip simulator-tested at the plugin boundary with a simulated
  picker — the Files UI itself is unproven; no physical-device claim).
- Plaintext export and clipboard copy stay separate user-initiated actions
  (see below) and do not change the encrypted-draft behaviour above.
- **Do not enter sensitive text** in this development build.

## Write a translation

1. In the **Text workspace**, fill in **Source language** (for example `ja`) and
   type or paste into **Source text**. On Android, you can also choose Kotoha
   from another app’s Share menu for plain text; if the source already has
   content, Kotoha asks before replacing it. Sharing never starts translation.
2. Choose **Add translation**, fill in **Target language** (for example `en`),
   and type into **Translation text**.

**Translate on device (supported Android only).** On API 35+ 64-bit
`arm64-v8a` or `x86_64` devices, activate the user-supplied PLaMo package and
separately allow runtime use for the current session (see
[Android model setup](#model-package-review-and-storage-controls-android-flow)).
Then use the card’s **Translate on device** action for English → Japanese or
Japanese → English. Kotoha asks before replacing non-empty text. The result
stays in the draft, starts pending review, and is not saved until you explicitly
choose **Save workspace**. On unsupported Android devices and other platforms,
enter translations manually.

3. Use **Copy translation {N}** to copy one translation to the OS clipboard, or
   **Remove translation {N}** to discard a card. Removing a non-empty card asks
   **Remove translation?** first; **Keep** cancels. After confirming, choose
   **Undo removal** at the former card position to restore the language, text
   and review status. If the source changed meanwhile, restored text needs
   review. The option has no timer and lasts only in memory until used,
   dismissed, another card is removed (even an empty one), or a workspace is
   restored.
4. **Copy workspace** copies the source and all translations as one document to
   the OS clipboard. Copied text may be accessed, retained, or shared by the OS
   or clipboard features; copying neither saves nor deletes an explicitly
   saved encrypted draft.

Changing the source text or language flags populated translations for review.
Confirming a source import does this even if the new file has identical text.
A new card starts with no
reminder when you first enter text. Clearing a translation hides the reminder
while the card is empty. Undoing the clear or typing new text brings back any
pending reminder. Check the translation against the current source and choose
**Mark reviewed**. This approves only the current wording. Any change to the
translation text, including Undo or Redo, requires another review, even if you
return to the approved wording. Moving the cursor or selecting text does not.

**Segments.** The **Segments** action on a card edits its translation as one
field per source block, each shown with its source segment. Applying joins the
fields with a blank line between them, so an empty field keeps its segment's
place. It opens even when the current translation does not split into that many
blank-line-separated parts; the whole text is then kept in the first field.
If the source or translation changes while you edit, **Apply segments** keeps
the dialog open so you can copy your edits without overwriting newer work.

**Subtitle cues.** On Android's supported local translation route, valid SRT
and WebVTT cue text is translated without sending timestamps, identifiers,
settings or WebVTT header metadata to the model; those fields are rebuilt from
the source, and empty cues stay empty. When the source is an SRT or WebVTT
subtitle, the same **Segments** action edits one cue at a time, with each
field labelled by source timing and text. **Edit subtitle cues** adjusts cue
times, splits a two-line cue at its existing line break, or merges a cue with
the following cue when their settings match and neither has a WebVTT identifier.
A split divides the original duration at its midpoint; adjust either half's
times afterward if needed. Ambiguous identifier or setting changes are refused
rather than discarded. Applying preserves the format, WebVTT header, and
remaining cue metadata, so the card holds a translated subtitle ready to copy
or export.
A previous translation that parses as a subtitle with the same cue count is
split back by cue; otherwise blank-line-separated text is tried, and
unassignable text is kept in the first field as above. Unsupported WebVTT
NOTE, STYLE or REGION blocks leave the source as ordinary text, and a
malformed cue anywhere rejects the whole subtitle. Subtitle files are imported
like any text
document (.srt and .vtt included) or pasted into the source field. Exporting a
subtitle translation suggests `translation.srt` or `translation.vtt` to match
the format.
On iOS and macOS, the optional **Transcribe as timed subtitles** action uses
Apple Speech on the selected file, requires on-device recognition, and creates
editable WebVTT cues from final segment timing. Recognized sentence punctuation
sets cue breaks when available; otherwise cues close at segment boundaries
before they would exceed five seconds. The converter never invents timing
inside a segment; if one segment exceeds five seconds, the draft stays
unchanged. iOS also accepts a video with exactly one audio track; macOS accepts
audio files only. Plain-text transcription remains available separately.

Copying or exporting a flagged translation or
the whole workspace asks you to cancel or **Continue anyway** without marking
anything reviewed. Workspace copy and export (v4) preserve each reminder on
restore, not the history of approvals. An unflagged restored translation edits
like a new draft. Only current Kotoha v4 workspace exports restore; older
Kotoha export formats are rejected without changing the selected file.

Each non-empty translation is also checked locally against the source: when
source numbers, links, inline code spans, placeholder tokens such as `{name}`
or `%COUNT%`, Markdown heading/list/code-block markers, or tab separators are missing, the card shows a **Review:** line naming them.
The check reads a bounded prefix of long documents, never rewrites text, and is
a preservation hint only: it does not judge translation quality or block
copying, saving or exporting.

**Glossary.** Add terms under **Glossary**, each with an optional preferred
rendering and language direction. Terms belong to the workspace: they are
stored with the encrypted draft when you save one and are never sent anywhere.
The list is a reference while you translate; nothing in your text is rewritten
automatically. **Paste terms** adds a tab-separated list at once (term, preferred
rendering, source language, target language; trailing empty columns may be
omitted), and **Copy terms** writes the current list in the same form to the OS
clipboard. When a source term occurs in the source text and a translation
lacks its preferred rendering, that card shows a **Glossary:** hint naming the
term - a hint only, matched case-insensitively over a bounded prefix.

## Bring text in: Import text documents

Choose **Import text** to pick a UTF-8 `.txt`, `.md`, `.markdown`, `.srt`,
`.vtt`, `.docx`, `.odt`, `.ods`, `.odp`, `.html`, `.htm`, `.epub`, `.pptx`, `.xlsx`, `.pdf`,
`.json`, `.csv`, `.tsv` or `.xml` file
through the system picker (macOS, Windows, Android, iOS). A `.json` file is
ordinary text here, so the **Structured JSON values** tile below works on it; a
`.csv` or `.tsv` file is ordinary text too, so **Edit as table** understands it,
and an `.xml` file is ordinary text that **Edit XML values** understands. Subtitle files are ordinary
text here: the cue editor below understands SRT and WebVTT source. A `.docx`
or `.odt` file contributes its body text, an `.html` file its page text, an
`.epub` book its chapters, a `.pptx` or `.odp` presentation its slides and
notes, and an `.xlsx` or `.ods` spreadsheet its sheets, in document order.
For supported structured formats, recognized headings, list items, table rows,
links and paragraph breaks keep their document order.
A `.pdf` contributes text-layer paragraph blocks in the extractor's
heuristic reading-order suggestion, with each page introduced by a `# Page N`
heading. When a page has multiple blocks, an accessible review dialog lets you
move text regions within that page; the extracted wording is unchanged. A page
without text blocks keeps its heading with a `(no text layer; OCR needed)` marker
instead of being dropped. On iOS and macOS, the review can explicitly recognize
one image-only page at a time with Apple Vision and add its plain text to the
editable source; the user can review and reorder the resulting regions. Android,
Windows and web keep image-only pages marked as needing OCR. Annotations, form
fields and PDF reconstruction are not imported.

**Recognize text in image (iOS, macOS and Windows).** Choose this action beneath
**Import text** and select one still image. Kotoha uses Apple's on-device Vision
service on iOS and macOS and the Windows-provided `Windows.Media.Ocr` service on
Windows, then returns plain text to **Source text**. On Windows, only OCR
language packs already installed on the OS are used: Kotoha does not install or
download language packs or bundle recognition weights. The Windows route accepts
the current **Source language** only when the runtime-reported installed OCR
languages contain an exact or unique base-language match; otherwise it leaves
the draft unchanged. The Apple app `Info.plist` sets the
`KotohaImageTextRecognitionLevel` policy: `accurate` on iOS and `fast` on macOS
because the accurate request failed on the measured macOS CI host. Each Apple
platform checks the installed Vision revision's reported languages before
recognition; macOS may report a narrower set, so unsupported source languages
leave the draft unchanged. Image orientation metadata is applied before
recognition. The route does not translate or preserve image positions, columns
or other layout. Edit the result in the source field like any other text. If
the source text or language changes during recognition, Kotoha discards the
result. Replacing existing source text uses the same confirmation as document
import; translation text is retained, though a changed source may mark it for
review. Image OCR is not available on Android or web; PDF-page OCR remains
available on iOS and macOS only, and camera/live capture is not provided. The
Apple default raster limit is 16 megapixels per image or rendered PDF page, and
a deployment can set it in its platform `Info.plist`. The Windows decoded-raster
limit defaults to 16 megapixels and can be set with the Windows CMake cache
variable `KOTOHA_IMAGE_TEXT_MAX_PIXELS`; larger edges are scaled to the Windows
OCR engine's reported maximum image dimension before recognition. Kotoha keeps
the selected bytes in memory only while importing; recognized text becomes the
normal editable source. The system file provider may stage or download a
selected file outside the app. Canceling, unsupported language, no recognized
text, an oversized input or recognition failure leaves the draft unchanged.
These routes are not a claim of natural-image quality, general multilingual
coverage or physical-device behavior.

- Document import replaces only **Source text**, after the **Replace source
  text?** confirmation. Translation text is retained; a changed source may
  mark it for review.
- The document is decoded into the in-memory draft. Kotoha keeps no separate
  saved copy of the picked file (this does not change the explicit encrypted
  **Save workspace** behaviour above), but the **OS or provider may download
  or stage the file** outside the app.
- Oversized documents, unsupported types or read failures leave the current
  draft intact and show a notice. Cancelling the system picker leaves the draft
  unchanged and shows no cancellation notice.
- Data flow and hosted-runner boundaries:
  [Text-import audit](design/text_import_audit.md).

## Process documents in a batch

On supported Android builds, **Document batch** appears below the translations
and keeps an in-memory list of text documents for sequential on-device
translation. It uses the same user-supplied package, session terms, separate
runtime consent, direction policy and review-required output as a card. This is
a small batch workflow, not folder watching or background scheduling.

- **Add document** uses the same import picker, validation, PDF reading-order
  review and decoding as **Import text**, but appends the decoded text to the
  batch without changing the source text or translations. Documents are shown
  as numbered entries; file names and separate copies of the files are not
  kept.
- **Start batch** processes entries one at a time through the same on-device
  translation route, model, session consent and resource controls as a card's
  **Translate on device** action. Each document uses the current source
  language, the first translation card's target language and the workspace
  glossary. Progress and each completed output appear in the batch list.
  Completed outputs are marked for review before export.
- **Stop batch** cancels the active document and discards any partial output
  from it; earlier completed outputs stay in memory. **Resume batch** restarts
  that current document from the beginning after checking that the source
  language, target language, glossary and model identity still match the
  started batch and that the current route, session consent and resource
  state are eligible. If they changed, resume is refused with a notice until
  they are restored or the batch is cleared.
- **Clear batch** discards the batch documents and completed outputs.
- Batch documents, progress and generated outputs stay in memory only; they
  are not saved with the workspace, backup or encrypted draft. If you edit a
  completed output, leaving asks you to confirm its loss; saving the ordinary
  workspace does not save batch results. On macOS and Windows, each completed
  output offers **Export translation {N}** through the
  same explicit export path (including overwrite and unreviewed-output
  confirmations) as a single translation; mobile builds show outputs for
  review without adding a save path.

## Navigate a long source: Document outline

Typed or imported source text gets a local **Document outline** of headings,
paragraphs, list items, and fenced code blocks.

- **Search outline** filters the cached entries without changing the source;
  choosing an entry selects that block in the editor.
- Entries containing digits, links, placeholders, or inline code carry a local
  **Review:** hint. **Review only** shows just those entries. Hints are navigation aids and
  never rewrite text.
- The outline is bounded (a prefix of the source plus a small boundary
  lookahead, at most 200 entries or matches). A notice says when the bound
  hides content. The full text stays editable, and export/restore always use
  the full text.
- A short on-screen note explains which blocks are recognised; the outline is
  only a navigation aid. Formatting, numbers, links, placeholders, and code still
  need manual review.

## Edit JSON string values: Structured JSON values

Expand the collapsed **Structured JSON values** tile when the source is valid
JSON. It lists each string value with a **Translation (leave empty to keep the
original)** field; **Apply translations** writes non-empty entries back into
the source, preserving formatting and caret position.

- Works only on small documents (bounded source size and value count); larger
  sources show a notice and are edited as plain text instead.
- Changing indentation keeps pending translations if the JSON stays valid and
  within the panel limits. Changing the paths, decoded text or order of string
  values clears **all** pending translations, as does making the JSON invalid
  or exceeding a limit, even briefly. Importing or restoring a source clears
  them even if the text is identical.

## Edit table cells: CSV and TSV

Choose **Edit as table** to open the table editor for comma- or tab-separated
text. It lists each cell under its row and column heading with a
**Translation (leave empty to keep the original)** field; **Apply
translations** writes non-empty entries back into the source, preserving the
delimiter, line endings, every other field, and the quoting each replaced cell
needs.

- The delimiter is detected outside quotes: a comma or a tab (a tab wins a
  tie).
- The editor never opens by itself, because ordinary prose with commas also
  parses as a table.
- Records must agree on their field count and quotes must be balanced;
  otherwise the source shows a notice and stays plain text.
- Works only on small documents (bounded source size and cell count); larger
  sources show a notice and are edited as plain text instead.
- Pending cell translations survive edits that keep every cell value in
  order, and are cleared when a cell changes, the table becomes invalid, or
  another document is imported or restored.

## Edit XML values: text and attributes

Choose **Edit XML values** to open the editor for well-formed XML. It lists
every non-empty element text and attribute value under its element path (for
example `catalog/item[2]/name` or `catalog/item@id`) with a
**Translation (leave empty to keep the original)** field; **Apply
translations** writes non-empty entries back into the source, preserving the
markup, comments, CDATA sections, the prolog, and every other byte.

- Translations are escaped for their context: `&`, `<` and `>` in element
  text, and `&`, `<` plus the attribute's own quote in attributes, so a
  translation can never introduce markup.
- Entity and character references (`&amp;`, `&#x1F34E;`) are shown decoded.
- The editor never opens by itself, because HTML and other tag-shaped text is
  not necessarily well-formed XML.

## Find and replace

Choose **Find and replace** (or Ctrl+F / ⌘+F) to open one panel covering the
source field and every translation field.

- Pick **Source** or **Translation {N}**, enter **Find** and **Replace with**,
  then **Find next** (Enter in Find repeats the search; Shift+Enter inserts a
  line break), **Replace** (only when the selection exactly equals the query),
  or **Replace all**. Escape closes the panel.
- Search is literal and case-sensitive. Only the chosen field changes;
  language fields, import/export, and restore are untouched.
- Very large Replace-all results are refused without changing text; the status
  reports the refusal. The budget is build-time policy with a default of
  8,388,608 UTF-16 code units.

## Take text out: export and restore

| Action | Where | What it writes or reads |
|---|---|---|
| **Export translation {N}** | macOS, Windows only | Only that translation (or the matching completed batch document output), as UTF-8 text, to a file you choose. |
| **Export workspace** | macOS, Windows only | Source language, source text, and every translation and the glossary as one reversible **v4** document (LF endings). Mobile builds have no export action. Batch documents and outputs are not included. |
| **Restore workspace** | All platforms | Reads only the current v4 export through the text picker (`.txt`, `.md`, `.markdown`) and replaces the in-memory source, translations and glossary. Older Kotoha exports are rejected; the file is left unchanged. |

- Removing a translation while its save picker is open cancels that export.
- Export asks its own in-app **Replace existing file?** confirmation when the
  chosen path already exists; **Cancel** writes nothing.
- A workspace whose UTF-8 v4 bytes exceed what Restore accepts (8 MiB) is
  disclosed before saving: the file can still be saved as text with **Save
  anyway**, but the success notice says Kotoha cannot restore it.
- If the current workspace holds text or a card, **Restore workspace** first
  asks **Replace the current workspace?** (**Replace workspace** continues).
- Restoring a workspace file containing unpaired UTF-16 code units triggers an
  **Unpaired characters in export** disclosure: editable fields will show
  U+FFFD, the selected file stays unchanged, and cancelling keeps the current
  workspace.
- Cancelling the system picker leaves the current workspace unchanged and
  shows no cancellation notice. A wrong type, oversized or malformed file,
  read failure, or edits during the pick leave drafts intact with a notice.
  If a glossary or segment editor is open when the file is ready, finish
  editing and retry the restore.
  Restore replaces only the in-memory workspace, does not itself save, and
  never modifies the file you picked; a different restored workspace remains
  unsaved and exit asks whether to save it or discard it. The older v1 format
  is neither produced nor restorable.
- Format and overwrite evidence:
  [Text-export audit](design/text_export_audit.md).

## Keyboard

- Tab / Shift+Tab move between controls; Space/Enter activate buttons.
- With a toolbar button focused, Page Up / Page Down reveal lazy-loaded cards
  before Tab reaches their fields. Text fields keep their standard editing
  keys. Ctrl+F / ⌘+F focuses the Find query; Escape closes the panel.
- Native key-delivery and save-panel behaviour depend on runners and assistive
  settings the hosted checks do not cover; see
  [Evidence and contributors](#evidence-and-contributors).

## Privacy and platform limits

- Unsaved edits stay in memory only; an explicitly saved draft is stored only
  as an authenticated encrypted draft (no plaintext draft persistence, no
  plaintext fallback). The UI masks drafts, including open dialogs,
  while Kotoha is inactive;
  editing is rejected until resume. Kotoha removes the in-app mask on resume.
  Whether ordinary foreground screenshots show the content is not established.
- Screen readers may speak source and translation text using platform voices.
  Kotoha attaches a language hint when it recognizes the matching language
  field as a locale tag; spoken output and available voices follow OS settings.
- On macOS, the native accessibility tree currently omits the localized names
  of the source-language, source-text, target-language and translation editors.
  Visible labels do not establish that VoiceOver can identify the editors by
  name; the native check fails before its later interactions. See the
  [text-export audit](design/text_export_audit.md) for the measured boundary.
- Task-switcher handling is platform-limited and partly unverified: on
  Android 13+ the app requests that the system not use its screenshot for the
  Recents representation; this setting has no public getter. On all Android
  versions it sets the secure-window flag while paused (on Android API 24–32
  this is the only mechanism and its Recents effect is unverified); on iOS an
  opaque cover is added while the scene is inactive. The latest Android API 35
  window-screenshot probe failed its unsecured synthetic-marker assertion, so
  neither foreground screenshot availability nor secure suppression is
  verified. OS-generated Recents thumbnails have not been observed. Behaviour
  on physical devices, OEM launchers, every OS version, external
  cameras/keyboards, and screen-sharing is not established.
- On Android, **Allow Android keyboard learning** is off by default each
  session and applies on next focus, including in glossary dialogs. When on,
  the input method may update personal typing data. Backup passphrase fields
  always request no learning, no suggestions and no autocorrection.
  For workspace text the switch controls personalized learning only, not
  autocorrection, suggestions or smart punctuation; Kotoha uses platform text
  input defaults, so a keyboard may change entered text. Other platforms offer
  no equivalent learning control, and input methods control their own behaviour
  — check their privacy settings and review text before output.
- Kotoha declares OS autofill disabled for its text fields; there are no
  account or login fields. This is separate from keyboard learning above: it
  only asks the framework not to offer autofill for these fields. Whether the
  OS or keyboard offers autofill, suggestions, or learning remains outside
  Kotoha's control — check their privacy settings and review text before output.
- Kotoha does not record microphone audio. On iOS, users can select an audio
  file or a video with exactly one audio track; macOS accepts selected AIFF,
  CAF, M4A, MP3 and WAV audio files. Each route accepts one file up to 16 MiB
  and five minutes, requires Speech authorization and a matching Apple Speech
  locale that reports on-device support, sets `requiresOnDeviceRecognition`,
  and fails closed rather than falling back to network recognition. Kotoha
  does not bundle or download speech weights or retain the selected file after
  the operation; macOS stages only bounded bytes in an app-private temporary
  directory, while iOS video audio is extracted from a bounded temporary
  snapshot. A file provider may stage or download a selection independently.
  Plain-text import returns final text; timed-subtitle import uses final
  segment ranges and timestamps to create editable cues, without speaker labels
  or synchronized playback. The iOS Simulator synthetic-audio test checks the
  final segment payload when its authorization, voice and on-device route are
  available; macOS synthetic recognition is gated by runner authorization and
  service availability. Recognition accuracy,
  locale coverage and physical-device behavior are not established. Audio/video
  capture and live transcription are not provided.
- System keyboards may separately offer dictation. If used, capture and
  processing are controlled by the OS or input method, and the resulting text
  is ordinary user input to Kotoha.
- Android and iOS text-selection toolbars may offer Share. Android may also
  offer text-processing actions from installed apps; iOS may offer Look Up and
  Search Web. Choosing an action sends selected text outside Kotoha. Supported
  iOS devices may also offer Live Text camera input from the keyboard; iOS
  performs that OCR as an OS feature. Kotoha separately provides the
  user-selected still-image or image-only PDF page recognition described
  above; neither path translates images or reconstructs a PDF. An Android
  text-processing app may return text that
  replaces the selection.
  Kotoha does not control the recipient or service.
- Copy, cut, and export move text to the clipboard or files the OS and other
  apps can see. The OS or clipboard manager controls clipboard retention;
  Kotoha does not clear the clipboard after Copy or Cut. Text fields check
  whether clipboard text is available to offer Paste; on some platforms this
  check may inspect clipboard contents. The built-in Paste action inserts text
  only when you choose it. The interface follows the OS light/dark appearance
  and does not persist a theme choice. Linux is intentionally unscaffolded.
- Privacy and bidi boundaries:
  [Text-import audit](design/text_import_audit.md),
  [Unicode-bidi audit](design/unicode_bidi_audit.md).

## Model-package review and storage controls (Android flow)

The Android model controls are above **Source text**. For a new local PLaMo
package, choose **Import PLaMo from a local folder**, select the `PLaMo` folder
below, and accept its displayed terms. Then choose **Copy model package**,
confirm, and select the same folder again; Kotoha verifies it again and stores
an app-private, no-backup copy. A copy already stored by Kotoha can instead be
activated through **Stored model packages** → **Review terms offline** and
acceptance for the current session. Finally choose **Allow on-device
translation** and confirm its separate runtime permission. That permission
expires with the session. Only after these steps is the card action available
for the configured English ↔ Japanese directions. The model is user-supplied;
Kotoha does not bundle or download its weights.

Terms review, file verification, copying, and runtime permission are separate
actions. The displayed publisher and file digests do not establish model origin,
authenticity, license approval, or redistribution rights. Publisher-signed
package review requires deployment-configured trusted manifest keys through
`KOTOHA_MODEL_MANIFEST_TRUSTED_KEYS_JSON`; its default is `[]`, so that review
fails closed before opening the provider folder picker or reading package
files. A separate pinned PLaMo 3 Translate 0.8B user-local path is available
without publisher authentication; it only accepts the exact locally selected
model and license bytes described below.

**Review model package terms** reads a selected package's
`model_manifest.json` and declared terms files, shows the declared (unverified)
publisher and usage/attribution terms, and offers **Accept for this session**.

For **Import PLaMo from a local folder**, use the [pinned PLaMo distribution](https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF/tree/437115d67f543bcf630eac1cdc0735f8cdee4b2e)
for personal use. Prepare a folder on your device, for example `PLaMo`,
with this layout:

```text
PLaMo/
  plamo-3-translate-0.8b-Q4_K_M.gguf
  LICENSE/
    en
    ja
```

Select `PLaMo`, not `LICENSE` or the folder above `PLaMo`. Android may offer
write access too. Kotoha only reads from the selected folder and does not
save the grant for future sessions. No manifest or
signature is needed. If verification fails, check the exact names and case
(`en` and `ja` have no extension), the model variant and the
[file sizes and SHA-256 digests](tools/engine_probe/model/plamo_fixtures.json).
Use the actual files, not Git LFS pointers or saved web pages. Before
showing both full license texts, Kotoha verifies the exact model and license
sizes and SHA-256 digests. The screen shows each file digest; only explicit
acceptance creates an in-memory authorization. Stored local records are marked
`user_local` and carry no signature. The displayed publisher name is a package
claim, not authenticated identity. The importer neither downloads nor bundles
model bytes, and acceptance does not determine legal rights or runtime
readiness. It is intentionally specific to this PLaMo distribution, not a
general unsigned-package trust path.

In both this review and **Review terms offline**, choose **View files covered by…**
under a terms ID to see the paths the manifest lists for that entry, relative
to the package root. Viewing the list neither opens model weights nor grants consent.
Acceptance records a session-scoped authorization and digest metadata in
volatile memory. **Clear session consent** withdraws that authorization when no
active binding or lease prevents it; it does not remove a separately stored
package copy.

**Verify model files** re-asks for the package folder, streams the declared
files in place, and compares SHA-256 hashes with the manifest. A match proves
only that the bytes read matched those digests — not origin, authenticity,
license approval, or runtime support. Verification alone does not copy the
files or make them available for translation.

After session acceptance, **Copy model package** is a separate action that
requires separate confirmation and a fresh package selection, then rechecks
the package identity before storing an app-private, no-backup copy.
While Kotoha checks or copies the model files, the same button lets you
cancel. Cancellation does not undo a copy already committed to storage.
After a successful copy and folder release, the reviewed package is active
for this session. To use it in another session without the original folder,
choose **Stored model packages** → **Review terms offline** and accept the
terms again. Neither action grants translation permission. The supported
Android profile offers **Allow on-device translation** only for the pinned
PLaMo package and its English ↔ Japanese directions; unsupported packages and
directions remain unavailable. Clearing session consent does not delete stored
bytes. Stored files are not read by an engine outside the configured route,
and review and storage actions do not by themselves enable translation.
Opening or streaming
selected SAF files may cause the OS or provider to download or stage them
outside Kotoha. Kotoha cannot observe or control those provider-managed
transfers; use a source/provider whose transfer behavior you trust. Details:
[Model-terms import](design/model_terms_import.md).

## Builds (development signing status)

- No Android release keystore, Apple publisher-signing or notarisation
  identity, or Windows code-signing certificate is available. This does not
  mean every validation build is literally unsigned: the Android CI debug APK
  uses the standard debug-signing path, while Apple CI bundles may carry
  ad-hoc signatures. An Apple ad-hoc signature has no signing identity;
  neither it nor Android debug signing establishes a publisher identity or
  notarisation. Apple CI preserves ad-hoc signatures only when it can
  establish that there is no authority or team identity, and the artifact
  manifest records
  `unsigned_or_adhoc` rather than claiming a fully unsigned app.
- Before debug and unsigned release APK builds, CI checks the NDK revision
  selected by Flutter and its `ndk-build` executable. If needed, `sdkmanager`
  installs that revision using existing SDK licenses. Only the SDK ZIP
  channel read error permits another install attempt (`KOTOHA_NDK_INSTALL_ATTEMPTS`
  defaults to two total in CI); this does not retry the APK build.
- Android release APKs are configured unsigned and require user-supplied
  signing before installation. Debug builds are validation artifacts only; no
  release APK is supplied here.
- No exact artifact/hash/source-revision record is included here. Do not claim
  publisher signing, notarisation, publisher verification, or release status
  without exact evidence; debug/ad-hoc signatures do not establish those
  properties.
- Gate record: [Distribution evidence gates](design/distribution_evidence.md).

## Evidence and contributors

Product behaviour above is what a user can rely on. Everything below is a
contributor/evidence pointer, not a product feature:

### Android local generation budget

Each Android local translation job carries an explicit generation budget.
Defaults are 2048 prompt tokens, 128 minimum output tokens, and 8 output tokens
per prompt token; override them at build time with
`--dart-define=KOTOHA_TRANSLATION_MAX_PROMPT_TOKENS=<count>`,
`--dart-define=KOTOHA_TRANSLATION_MINIMUM_OUTPUT_TOKENS=<count>`, and
`--dart-define=KOTOHA_TRANSLATION_OUTPUT_TOKENS_PER_PROMPT_TOKEN=<count>`.
Values must be positive 32-bit integers; a caller can also override one job
with a `GenerationBudget`. The native runtime still tokenizes prompts and
clamps output to available model context. These settings do not add model
support, change the supported directions, or establish translation quality.

- Design index and contracts: [design/README.md](design/README.md),
  [Acceptance matrix](design/appendices/acceptance_matrix.md).
- Translation-route and engine status:
  [Translation-route audit](design/translation_route_audit.md).
- Developer engine probes (not product support):
  [path-scoped workflow](.github/workflows/engine-probe.yml) contains Windows
  CPU, Ubuntu x64 host (PLaMo 3 Translate model smoke) and Android API 35
  x86_64 emulator/CPU jobs. These feasibility probes do not establish selected
  product builds, physical-device support, model adoption, or licensing.
- Import, export/restore, bidi, resources, saved-storage candidates:
  [Text-import audit](design/text_import_audit.md),
  [Text-export audit](design/text_export_audit.md),
  [Unicode-bidi audit](design/unicode_bidi_audit.md),
  [Resource-control audit](design/resource_control_audit.md),
  [SQLCipher candidate audit](design/sqlcipher_audit.md).
- Local checks:
  `flutter pub get --enforce-lockfile`,
  `dart format --output=none --set-exit-if-changed lib test`,
  `flutter analyze --no-pub`, `flutter test --no-pub`,
  `python3 design/specs/validate_specs.py`.
  Full and native suites run in CI; see the workflow files and the audits for
  which profiles and checks are CI-gated and which behaviours remain
  unestablished.
