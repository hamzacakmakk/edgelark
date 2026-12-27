import AppKit
import SwiftUI

// MARK: - Boş durum

/// Notlar panelinin boş not metinleri.
///
/// Boş editör hiçbir şey söylemiyordu: yazılan kaydediliyor mu, ⌘↩ ne yapıyor?
/// İkisinin de cevabı ilk harfe kadar ekranda durur.
nonisolated public enum NotesEmptyState {
    /// Not dosyası boş.
    /// - Parameter hasFile: Yazılanın gideceği dosya açıldı mı? Notun hangi projeye
    ///   ait olduğu panel başlığında, dosya adı alt çubukta zaten yazıyor; ikisi de
    ///   burada tekrarlanmaz.
    public static func emptyNote(hasFile: Bool) -> EdgelarkEmptyStateContent {
        guard hasFile else {
            // Dosya yokken otomatik kaydetme hiç çalışmıyor; yazmaya çağırmak yazık olur.
            return EdgelarkEmptyStateContent(
                title: String(localized: "Couldn't open the note file"),
                symbol: "note.text",
                description: String(localized: "What you type can't be saved. Choose a notes folder in Settings › Modules."),
                status: EdgelarkEmptyStateStatus(String(localized: "Saving is off"), isLive: false)
            )
        }
        return EdgelarkEmptyStateContent(
            title: String(localized: "This note is empty"),
            symbol: "note.text",
            description: String(localized: "Start typing; it's written to disk as you go."),
            status: EdgelarkEmptyStateStatus(String(localized: "Saves as you type"), isLive: true),
            hint: EdgelarkEmptyStateHint(String(localized: "turns the line into a checkbox"), keys: "⌘↩")
        )
    }
}

// MARK: - Panel

/// Notlar panelinin tamamı: başlık, editör, erişilebilir görev listesi, durum çubuğu.
public struct NotesPanel: View {
    private let module: NotesModule

    /// Panel açıldığı an imleç metinde olsun diye. `focusToken` her arttığında
    /// odak yeniden istenir (bağlam değişimi, komut paleti, kısayol).
    @FocusState private var isEditorFocused: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(module: NotesModule) {
        self.module = module
    }

    public var body: some View {
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            subtitle: module.scopeTitle
        ) {
            VStack(alignment: .leading, spacing: Metrics.grid) {
                NotesEditor(
                    text: module.text,
                    focusToken: module.focusToken,
                    onTextChange: { module.editorDidChangeText($0) },
                    onEscape: { module.requestDismiss() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .focused($isEditorFocused)
                .onAppear { isEditorFocused = true }
                .onChange(of: module.focusToken) { isEditorFocused = true }
                // Üstte duruyor, imleç altında: ilk harfte kaybolur, tıklamayı yutmaz.
                .overlay { emptyHint }

                if EdgelarkSettings.shared.notesShowsTaskList, !module.tasks.isEmpty {
                    NotesTaskList(module: module)
                        .transition(.opacity)
                }
            }
            .animation(Motion.value, value: module.tasks.count)
            .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: module.text.isEmpty)
        } actions: {
            statusLabel
            Spacer(minLength: Metrics.grid)
            Button {
                module.revealInFinder()
            } label: {
                Image(systemName: "folder")
            }
            .help("Show the note file in Finder")
            .accessibilityLabel("Show the note file in Finder")
            .disabled(module.noteURL == nil)
        }
        .onExitCommand { module.requestDismiss() }
    }

    @ViewBuilder
    private var emptyHint: some View {
        if module.text.isEmpty {
            EdgelarkEmptyState(NotesEmptyState.emptyNote(hasFile: module.noteURL != nil))
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        if let errorMessage = module.errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
                .font(.edgelarkCaption)
                .foregroundStyle(.red)
                .accessibilityLabel("Error: \(errorMessage)")
        } else if module.isDirty {
            Label("Not saved", systemImage: "pencil")
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
        } else if module.lastSavedAt != nil {
            Label("Saved", systemImage: "checkmark")
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
        } else {
            Text(module.noteURL?.lastPathComponent ?? "")
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: - Görev listesi

/// Nottaki checkbox'ların erişilebilir karşılığı: gerçek `Toggle`'lar.
/// VoiceOver ve klavye navigasyonu buradan yürür; editördeki işaretler de
/// tıklanabilir ama metin içi işaretlere ekran okuyucu tutamağı takılamaz.
struct NotesTaskList: View {
    let module: NotesModule

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EdgelarkSectionHeader(String(localized: "Tasks")) {
                EdgelarkBadge(remainingText)
            }
            .accessibilityLabel(headerText)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(module.tasks) { task in
                        Toggle(isOn: binding(for: task)) {
                            Text(task.title.isEmpty ? String(localized: "Empty task") : task.title)
                                .font(.edgelarkRowTitle)
                                .strikethrough(task.isDone)
                                .foregroundStyle(task.isDone ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .toggleStyle(.checkbox)
                        .frame(minHeight: Metrics.rowHeight, alignment: .leading)
                        .accessibilityLabel(task.accessibilityLabel)
                        .accessibilityValue(task.accessibilityValue)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: Metrics.rowHeight * 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tasks")
    }

    private var headerText: String {
        let unfinished = module.unfinishedTaskCount
        return unfinished == 0 ? String(localized: "Tasks — all done") : String(localized: "Tasks — \(unfinished) left")
    }

    private var remainingText: String {
        let unfinished = module.unfinishedTaskCount
        return unfinished == 0 ? String(localized: "all done") : String(localized: "\(unfinished) left")
    }

    private func binding(for task: NoteTask) -> Binding<Bool> {
        Binding(
            get: { task.isDone },
            set: { module.setTask(task, done: $0) }
        )
    }
}

// MARK: - Editör

/// Markdown editörü.
///
/// `TextEditor` yerine `NSTextView` kullanılır: sözdizimi vurgusu, tıklanabilir
/// checkbox'lar, Escape ve ⌘↩ kısayolları SwiftUI'nin metin görünümüyle yapılamaz.
///
/// Davranış sözleşmesi:
/// - Panel açıldığı an imleç metinde (`focusToken` her arttığında odak istenir).
/// - Escape → `onEscape` (modül kaydeder, Shell'den kapanma ister).
/// - ⌘↩ → imlecin bulunduğu satır(lar)ı checkbox'a çevirir / geri alır.
/// - Checkbox işaretine tıklamak görevi işaretler.
public struct NotesEditor: NSViewRepresentable {
    private let text: String
    private let focusToken: Int
    private let onTextChange: (String) -> Void
    private let onEscape: () -> Void

    public init(
        text: String,
        focusToken: Int,
        onTextChange: @escaping (String) -> Void,
        onEscape: @escaping () -> Void
    ) {
        self.text = text
        self.focusToken = focusToken
        self.onTextChange = onTextChange
        self.onEscape = onEscape
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onTextChange: onTextChange, onEscape: onEscape)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let textView = EdgelarkTextView()
        textView.delegate = context.coordinator
        textView.commands = context.coordinator
        textView.allowsUndo = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        // Metin panelin gutter'ıyla hizalı başlar: iç boşluk ve satır parçası payı sıfır.
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel(String(localized: "Note text"))
        textView.setAccessibilityHelp(
            String(localized: "Markdown note. Escape saves and closes the panel, Command-Return turns the line into a checkbox.")
        )

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.setText(text)
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onTextChange = onTextChange
        coordinator.onEscape = onEscape
        guard let textView = coordinator.textView else { return }

        if textView.string != text {
            coordinator.setText(text)
        }
        if coordinator.appliedFocusToken != focusToken {
            coordinator.appliedFocusToken = focusToken
            // Pencere key olmadan first responder atanamaz; bir çalışma döngüsü beklenir.
            Task { @MainActor in
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    // MARK: Coordinator

    /// `NSTextView` ile SwiftUI arasındaki köprü: vurgulama, kısayollar, tıklama.
    public final class Coordinator: NSObject, NSTextViewDelegate, EdgelarkTextViewCommands {
        // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
        nonisolated deinit {}

        var textView: EdgelarkTextView?
        var onTextChange: (String) -> Void
        var onEscape: () -> Void
        var appliedFocusToken = -1
        private var isApplyingProgrammaticChange = false

        init(onTextChange: @escaping (String) -> Void, onEscape: @escaping () -> Void) {
            self.onTextChange = onTextChange
            self.onEscape = onEscape
        }

        /// Metni dışarıdan (dosya yüklemesi, çakışma birleştirmesi) tazeler.
        func setText(_ text: String) {
            guard let textView else { return }
            isApplyingProgrammaticChange = true
            let previousSelection = textView.selectedRange()
            textView.string = text
            let length = (text as NSString).length
            textView.setSelectedRange(
                NSRange(location: min(previousSelection.location, length), length: 0)
            )
            applyHighlighting()
            isApplyingProgrammaticChange = false
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            applyHighlighting()
            guard !isApplyingProgrammaticChange else { return }
            onTextChange(textView.string)
        }

        // MARK: EdgelarkTextViewCommands

        func textViewDidRequestDismiss() {
            onEscape()
        }

        func textViewDidRequestCheckboxConversion() {
            guard let textView else { return }
            guard let edit = NoteMarkdown.toggleCheckboxConversion(
                in: textView.string,
                selection: textView.selectedRange()
            ) else { return }
            apply(edit, preservingSelection: false)
        }

        func textViewDidClickCheckbox(atOffset offset: Int) -> Bool {
            guard let textView,
                  let task = NoteMarkdown.task(atMarkerOffset: offset, in: textView.string)
            else { return false }
            apply(NoteMarkdown.setDone(!task.isDone, for: task, in: textView.string), preservingSelection: true)
            return true
        }

        // MARK: Düzenleme

        /// Düzenlemeyi `NSTextView` üzerinden uygular; geri alma zinciri korunur.
        private func apply(_ edit: NoteTextEdit, preservingSelection: Bool) {
            guard let textView else { return }
            let previousSelection = textView.selectedRange()
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
            textView.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
            let target = preservingSelection ? previousSelection : edit.selection
            textView.setSelectedRange(clamped(target, in: textView))
        }

        private func clamped(_ range: NSRange, in textView: NSTextView) -> NSRange {
            let length = (textView.string as NSString).length
            let location = min(max(range.location, 0), length)
            return NSRange(location: location, length: min(max(range.length, 0), length - location))
        }

        // MARK: Vurgulama

        private func applyHighlighting() {
            guard let textView, let storage = textView.textStorage else { return }
            // Girdi yöntemi (IME) beste hâlindeyken nitelikleri değiştirmek
            // bileşimi bozar; vurgulama bir sonraki değişiklikte yetişir.
            guard !textView.hasMarkedText() else { return }
            let text = storage.string
            let full = NSRange(location: 0, length: (text as NSString).length)

            storage.beginEditing()
            storage.setAttributes(Self.baseAttributes, range: full)
            for highlight in NoteMarkdown.highlights(in: text) {
                let range = NSIntersectionRange(highlight.range, full)
                guard range.length > 0 else { continue }
                storage.addAttributes(Self.attributes(for: highlight.kind), range: range)
            }
            storage.endEditing()
            textView.typingAttributes = Self.baseAttributes
        }

        /// Gövde metni — semantik `.body` ölçeği.
        static var bodyFont: NSFont { .preferredFont(forTextStyle: .body) }
        /// Kod için SF Mono, gövdeyle aynı punto (`Font.edgelarkMono` karşılığı).
        static var monoFont: NSFont {
            .monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        }

        static var baseAttributes: [NSAttributedString.Key: Any] {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = Metrics.grid / 2
            return [
                .font: bodyFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
        }

        static func attributes(for kind: NoteHighlight.Kind) -> [NSAttributedString.Key: Any] {
            switch kind {
            case .headingMarker:
                [.foregroundColor: NSColor.tertiaryLabelColor]
            case let .heading(level):
                [
                    .font: NSFont.preferredFont(forTextStyle: level == 1 ? .title3 : .headline),
                    .foregroundColor: NSColor.labelColor,
                ]
            case .codeFence:
                [.font: monoFont, .foregroundColor: NSColor.tertiaryLabelColor]
            case .codeBlock, .inlineCode:
                [.font: monoFont, .foregroundColor: NSColor.labelColor]
            case let .checkbox(done):
                [
                    .font: monoFont,
                    .foregroundColor: done ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
                ]
            case .doneTaskTitle:
                [
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                ]
            case .link:
                [
                    .foregroundColor: NSColor.linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ]
            }
        }
    }
}

// MARK: - NSTextView köprüsü

/// Editörün klavye ve fare olaylarını karşılayan taraf.
@MainActor
protocol EdgelarkTextViewCommands: AnyObject {
    /// Escape.
    func textViewDidRequestDismiss()
    /// ⌘↩.
    func textViewDidRequestCheckboxConversion()
    /// Checkbox işaretine tıklandı; `true` dönerse tıklama tüketilir.
    func textViewDidClickCheckbox(atOffset offset: Int) -> Bool
}

/// Escape, ⌘↩ ve checkbox tıklamasını yakalayan `NSTextView`.
final class EdgelarkTextView: NSTextView {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    weak var commands: (any EdgelarkTextViewCommands)?

    override func cancelOperation(_ sender: Any?) {
        commands?.textViewDidRequestDismiss()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let characters = event.charactersIgnoringModifiers,
           characters == "\r" || characters == "\n" {
            commands?.textViewDidRequestCheckboxConversion()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let offset = characterIndexForInsertion(at: point)
        if commands?.textViewDidClickCheckbox(atOffset: offset) == true { return }
        super.mouseDown(with: event)
    }
}
