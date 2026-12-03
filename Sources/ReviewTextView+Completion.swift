import AppKit
import BerthCore

struct ReviewCompletion {
    var popup: ReviewPopupList?
    var items: [LanguageServerCompletionItem] = []
    var actions: [ReviewLanguage.CodeAction] = []
    var task: Task<Void, Never>?
    var typed: String?
    var text = ""
    var caret = 0
    var isStale = false
}

extension ReviewTextView {
    func handleCompletionKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.shift, .command, .option, .control])
        if event.keyCode == 49, flags == .control {
            requestCompletion(typed: nil)
            return true
        }

        if let popup = completion.popup, flags.isEmpty {
            switch event.keyCode {
            case 125:
                popup.move(by: 1)
                return true

            case 126:
                popup.move(by: -1)
                return true

            case 53:
                dismissCompletion()
                return true

            case 36, 76, 48:
                if acceptCompletion(popup.selected) { return true }

            case 123, 124, 115, 119, 116, 121: dismissCompletion()

            default: break
            }
        }

        guard isEditable, flags.subtracting(.shift).isEmpty, let characters = event.characters, characters.unicodeScalars.count == 1, let scalar = characters.unicodeScalars.first, scalar.value >= 0x20, scalar.value != 0x7F, !(0xF700...0xF8FF).contains(scalar.value) else { return false }

        completion.typed = characters
        return false
    }

    func completionTextChanged() {
        let typed = completion.typed
        completion.typed = nil
        if !completion.actions.isEmpty { dismissCompletion() }
        guard completion.popup != nil || typed != nil else { return }

        completion.isStale = true
        guard let typed else { return dismissCompletion() }

        if !typed.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }) { dismissCompletion() }
        requestCompletion(typed: typed)
    }

    func requestCompletion(typed: String?) {
        guard isEditable, carets.ranges.count == 1, selectedRange().length == 0, let onComplete else { return }

        completion.task?.cancel()
        let text = string
        let caret = selectedRange().location
        completion.task = Task { [weak self] in
            if typed != nil { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }

            let items = await onComplete(caret, typed)
            guard !Task.isCancelled, let self, string == text, selectedRange().location == caret else { return }
            guard let items, !items.isEmpty else { return dismissCompletion() }

            showCompletion(items, text: text, caret: caret)
        }
    }

    func dismissCompletion() {
        completion.task?.cancel()
        completion.task = nil
        completion.popup?.removeFromSuperview()
        completion.popup = nil
        completion.items = []
        completion.actions = []
    }

    func showCodeActions() {
        guard isEditable, carets.ranges.count == 1, let onCodeActions else { return }

        dismissCompletion()
        let text = string
        let selection = selectedRange()
        let range = LanguageServerRange(start: position(ofOffset: selection.location), end: position(ofOffset: NSMaxRange(selection)))
        let overlapping = diagnostics.filter { ($0.range.start.line, $0.range.start.character) <= (range.end.line, range.end.character) && ($0.range.end.line, $0.range.end.character) >= (range.start.line, range.start.character) }
        completion.task = Task { [weak self] in
            let actions = await onCodeActions(range, overlapping)
            guard !Task.isCancelled, let self, string == text, selectedRange() == selection else { return }
            guard !actions.isEmpty else { return NSSound.beep() }

            showPopup(rows: actions.map { ReviewPopupList.Row(symbol: $0.action.isPreferred ? "lightbulb.fill" : "lightbulb", title: $0.action.title, detail: nil) }, label: "Quick fixes", at: selection.location)
            completion.actions = actions
            completion.text = text
            completion.caret = selection.location
            completion.isStale = false
        }
    }

    func applyEdits(_ edits: [(range: NSRange, text: String)]) {
        let length = textStorage?.length ?? 0
        let ascending = edits.map { (range: NSIntersectionRange($0.range, NSRange(location: 0, length: length)), text: $0.text) }.sorted { $0.range.location < $1.range.location }
        guard isEditable, !ascending.isEmpty, shouldChangeText(inRanges: ascending.map { NSValue(range: $0.range) }, replacementStrings: ascending.map(\.text)) else { return }

        textStorage?.beginEditing()
        for edit in ascending.reversed() { textStorage?.replaceCharacters(in: edit.range, with: edit.text) }
        textStorage?.endEditing()
        didChangeText()
    }

    private func showCompletion(_ items: [LanguageServerCompletionItem], text: String, caret: Int) {
        let prefix = caret > 0 ? identifierRange(at: caret - 1)?.location ?? caret : caret
        showPopup(rows: items.map { ReviewPopupList.Row(symbol: Self.completionSymbol(forKind: $0.kind), title: $0.label, detail: $0.detail) }, label: "Completions", at: prefix)
        completion.items = items
        completion.text = text
        completion.caret = caret
        completion.isStale = false
    }

    private func showPopup(rows: [ReviewPopupList.Row], label: String, at offset: Int) {
        completion.popup?.removeFromSuperview()
        let popup = ReviewPopupList(rows: rows, style: style, label: label, maxWidth: visibleRect.width - 16)
        popup.onChoose = { [weak self] index in self?.acceptCompletion(index) }
        completion.popup = popup
        guard let anchor = segments(of: NSRange(location: offset, length: 0)).first?.rect else { return dismissCompletion() }

        let below = anchor.maxY + 2
        popup.frame.origin = NSPoint(x: max(min(anchor.minX, visibleRect.maxX - popup.frame.width - 8), visibleRect.minX), y: below + popup.frame.height > visibleRect.maxY ? anchor.minY - popup.frame.height - 2 : below)
        addSubview(popup)
    }

    @discardableResult
    private func acceptCompletion(_ index: Int) -> Bool {
        if completion.actions.indices.contains(index) {
            let action = completion.actions[index]
            dismissCompletion()
            onPerformCodeAction?(action)
            return true
        }

        guard completion.items.indices.contains(index), !completion.isStale, string == completion.text, selectedRange().location == completion.caret else {
            dismissCompletion()
            return false
        }

        let item = completion.items[index]
        let caret = completion.caret
        let prefix = caret > 0 ? identifierRange(at: caret - 1)?.location ?? caret : caret
        let primary = item.edit.map { NSRange(location: offset(of: $0.range.start), length: max(offset(of: $0.range.end) - offset(of: $0.range.start), 0)) } ?? NSRange(location: prefix, length: caret - prefix)
        let extra = item.additionalEdits.map { (range: NSRange(location: offset(of: $0.range.start), length: max(offset(of: $0.range.end) - offset(of: $0.range.start), 0)), text: $0.newText) }
        let shift = extra.filter { NSMaxRange($0.range) <= primary.location }.reduce(0) { $0 + ($1.text as NSString).length - $1.range.length }
        dismissCompletion()
        applyEdits([(range: primary, text: item.insertText)] + extra)
        setSelectedRange(NSRange(location: primary.location + shift + (item.insertText as NSString).length, length: 0))
        return true
    }

    private static func completionSymbol(forKind kind: Int?) -> String {
        let letters = [1: "t", 2: "m", 3: "f", 4: "m", 5: "v", 6: "v", 7: "c", 8: "i", 9: "m", 10: "p", 11: "u", 12: "v", 13: "e", 14: "k", 15: "s", 16: "c", 20: "e", 21: "c", 22: "s", 23: "e", 24: "o", 25: "t"]
        return "\(kind.flatMap { letters[$0] } ?? "t").square"
    }
}
