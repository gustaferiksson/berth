import BerthCore
import Foundation
import GhosttyVt

final class VTScreen: HostScreen {
    private let terminal: GhosttyTerminal
    private let formatter: GhosttyFormatter
    private let encoder: GhosttyKeyEncoder
    private let event: GhosttyKeyEvent
    private var answers: [UInt8] = []

    init?(cols: UInt16, rows: UInt16) {
        var terminal: GhosttyTerminal?
        var formatter: GhosttyFormatter?
        var encoder: GhosttyKeyEncoder?
        var event: GhosttyKeyEvent?
        guard ghostty_terminal_new(nil, &terminal, cols, rows) == GHOSTTY_SUCCESS, let terminal,
              ghostty_formatter_terminal_new(nil, &formatter, terminal) == GHOSTTY_SUCCESS, let formatter,
              ghostty_key_encoder_new(nil, &encoder) == GHOSTTY_SUCCESS, let encoder,
              ghostty_key_event_new(nil, &event) == GHOSTTY_SUCCESS, let event
        else { return nil }

        self.terminal = terminal
        self.formatter = formatter
        self.encoder = encoder
        self.event = event

        var noScrollback = 0
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &noScrollback)
        let answer: GhosttyTerminalWritePtyFn = { _, context, bytes, count in
            guard let context else { return }

            Unmanaged<VTScreen>.fromOpaque(context).takeUnretainedValue().answers += UnsafeBufferPointer(start: bytes, count: count)
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(self).toOpaque())
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(answer, to: UnsafeRawPointer.self))
    }

    deinit {
        ghostty_key_event_free(event)
        ghostty_key_encoder_free(encoder)
        ghostty_formatter_free(formatter)
        ghostty_terminal_free(terminal)
    }

    var contents: HostFrame {
        var title = GhosttyString()
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_TITLE, &title)
        var text: UnsafeMutablePointer<UInt8>?
        var count = 0
        ghostty_formatter_format_alloc(formatter, nil, &text, &count)
        defer { ghostty_free(nil, text, count) }
        let screen = String(decoding: UnsafeBufferPointer(start: text, count: count), as: UTF8.self)
        return .screen(title: String(decoding: UnsafeBufferPointer(start: title.ptr, count: title.len), as: UTF8.self), lines: screen.components(separatedBy: "\n"))
    }

    func write(_ bytes: [UInt8]) {
        ghostty_terminal_vt_write(terminal, bytes, bytes.count)
    }

    func resize(cols: UInt16, rows: UInt16) {
        ghostty_terminal_resize(terminal, cols, rows, 0, 0)
    }

    func takeAnswers() -> [UInt8] {
        defer { answers = [] }
        return answers
    }

    func encoded(_ key: HostKey) -> [UInt8] {
        let text = Array(key.text.utf8)
        return text.withUnsafeBufferPointer { text in
            ghostty_key_event_set_action(event, GHOSTTY_KEY_ACTION_PRESS)
            ghostty_key_event_set_key(event, GhosttyKey(rawValue: .init(key.code)))
            ghostty_key_event_set_mods(event, key.modifiers)
            ghostty_key_event_set_consumed_mods(event, text.isEmpty ? 0 : key.modifiers & UInt16(GHOSTTY_MODS_SHIFT))
            ghostty_key_event_set_unshifted_codepoint(event, key.unshifted)
            ghostty_key_event_set_utf8(event, GhosttyString(ptr: text.baseAddress, len: text.count))
            ghostty_key_encoder_set_from_terminal(encoder, terminal)
            var bytes = [UInt8](repeating: 0, count: 128)
            var count = 0
            guard ghostty_key_encoder_encode(encoder, event, &bytes, bytes.count, &count) == GHOSTTY_SUCCESS else { return [] }

            return Array(bytes.prefix(count))
        }
    }

    func encoded(pasting text: String) -> [UInt8] {
        var bracketed = GhosttyTerminalModeConfig(mode: ghostty_mode_new(2004, false), value: false)
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MODE, &bracketed)
        var data = text.utf8.map { CChar(bitPattern: $0) }
        var bytes = [UInt8](repeating: 0, count: data.count + 16)
        var count = 0
        guard ghostty_paste_encode(&data, data.count, bracketed.value, &bytes, bytes.count, &count) == GHOSTTY_SUCCESS else { return [] }

        return Array(bytes.prefix(count))
    }
}
