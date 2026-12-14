import AppKit
import BerthCore

struct ReviewCompletion {
    var popup: ReviewPopupList?
    var items: [LanguageServerCompletionItem] = []
    var all: [LanguageServerCompletionItem] = []
    var isIncomplete = false
    var wordStart = 0
    var requestCaret = 0
    var resolveTask: Task<Void, Never>?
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

        let caret = selectedRange().location
        let start = caret > 0 ? identifierRange(at: caret - 1)?.location ?? caret : caret
        if completion.popup != nil, !completion.isIncomplete, !completion.all.isEmpty, carets.ranges.count == 1, selectedRange().length == 0, start == completion.wordStart {
            completion.task?.cancel()
            completion.text = string
            completion.caret = caret
            return refilterCompletion()
        }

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

            let list = await onComplete(caret, typed)
            guard !Task.isCancelled, let self, string == text, selectedRange().location == caret else { return }
            guard let list, !list.items.isEmpty else { return dismissCompletion() }

            completion.all = list.items
            completion.isIncomplete = list.isIncomplete
            completion.requestCaret = caret
            completion.wordStart = caret > 0 ? identifierRange(at: caret - 1)?.location ?? caret : caret
            completion.text = text
            completion.caret = caret
            refilterCompletion()
        }
    }

    func dismissCompletion() {
        completion.task?.cancel()
        completion.task = nil
        completion.resolveTask?.cancel()
        completion.resolveTask = nil
        completion.popup?.removeFromSuperview()
        completion.popup = nil
        completion.items = []
        completion.all = []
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
            guard !actions.isEmpty else {
                if Snapshot.output == nil { NSSound.beep() }
                return
            }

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

    private func refilterCompletion() {
        let text = string as NSString
        let word = text.substring(with: NSRange(location: completion.wordStart, length: max(completion.caret - completion.wordStart, 0)))
        let ranked = LanguageServerCompletionRanking.rank(completion.all, word: word)
        guard !ranked.items.isEmpty else { return dismissCompletion() }

        completion.items = ranked.items
        completion.isStale = false
        showPopup(rows: ranked.items.map(completionRow), label: "Completions", at: completion.wordStart, selected: ranked.selected)
        resolveSelectedCompletion()
    }

    private func completionRow(_ item: LanguageServerCompletionItem) -> ReviewPopupList.Row {
        let (symbol, tint) = Self.completionAppearance(forKind: item.kind)
        return ReviewPopupList.Row(symbol: symbol, title: item.label, detail: item.shownDetail?.split(separator: "\n").first.map(String.init), labelDetail: item.labelDetail, tint: tint)
    }

    private func resolveSelectedCompletion() {
        completion.resolveTask?.cancel()
        guard let popup = completion.popup, completion.items.indices.contains(popup.selected), let onResolveCompletion else { return }

        let item = completion.items[popup.selected]
        guard item.shownDetail == nil else { return }

        completion.resolveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let resolved = await onResolveCompletion(item), !Task.isCancelled, let self else { return }

            let merged = item.resolved(with: resolved)
            guard let index = completion.items.firstIndex(where: { $0.label == item.label && $0.sortText == item.sortText }) else { return }

            completion.items[index] = merged
            if let all = completion.all.firstIndex(where: { $0.label == item.label && $0.sortText == item.sortText }) { completion.all[all] = merged }
            completion.popup?.setDetail(merged.shownDetail?.split(separator: "\n").first.map(String.init), at: index)
        }
    }

    private func showPopup(rows: [ReviewPopupList.Row], label: String, at offset: Int, selected: Int = 0) {
        dismissHover()
        completion.popup?.removeFromSuperview()
        let popup = ReviewPopupList(rows: rows, style: style, label: label, maxWidth: visibleRect.width - 16, selected: selected)
        popup.onChoose = { [weak self] index in self?.acceptCompletion(index) }
        popup.onSelect = { [weak self] _ in self?.resolveSelectedCompletion() }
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
        let prefix = completion.wordStart
        let shifted = caret - completion.requestCaret
        let primary = item.edit.map { NSRange(location: offset(of: $0.range.start), length: max(offset(of: $0.range.end) + shifted, caret) - offset(of: $0.range.start)) } ?? NSRange(location: prefix, length: caret - prefix)
        let extra = item.additionalEdits.map { (range: NSRange(location: offset(of: $0.range.start), length: max(offset(of: $0.range.end) - offset(of: $0.range.start), 0)), text: $0.newText) }
        let shift = extra.filter { NSMaxRange($0.range) <= primary.location }.reduce(0) { $0 + ($1.text as NSString).length - $1.range.length }
        dismissCompletion()
        applyEdits([(range: primary, text: item.insertText)] + extra)
        setSelectedRange(NSRange(location: primary.location + shift + (item.insertText as NSString).length, length: 0))
        return true
    }

    private static func completionAppearance(forKind kind: Int?) -> (symbol: String, tint: NSColor?) {
        switch kind {
        case 2: ("cube", .systemPurple)
        case 3: ("function", .systemPurple)
        case 4: ("hammer", .systemPurple)
        case 5: ("tag", .systemBlue)
        case 6: ("x.squareroot", .systemBlue)
        case 7: ("c.circle", .systemOrange)
        case 8: ("i.circle", .systemTeal)
        case 9: ("shippingbox", nil)
        case 10: ("wrench", .systemBlue)
        case 11: ("ruler", nil)
        case 12: ("number", .systemBlue)
        case 13: ("e.circle", .systemOrange)
        case 14: ("textformat.abc", .systemGray)
        case 15: ("doc.text", .systemGray)
        case 16: ("paintpalette", .systemPink)
        case 17: ("doc", nil)
        case 18: ("link", nil)
        case 19: ("folder", nil)
        case 20: ("e.square", .systemTeal)
        case 21: ("c.square", .systemBlue)
        case 22: ("s.circle", .systemOrange)
        case 23: ("bolt", .systemYellow)
        case 24: ("plusminus", nil)
        case 25: ("t.circle", .systemTeal)
        default: ("textformat", nil)
        }
    }
}
