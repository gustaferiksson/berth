import GhosttyKit
import GhosttyTerminal

extension TerminalViewState {
    // GhosttyTerminal reads viewport text only for in-memory sessions (readViewportText), so the exec surface's handle comes from reflection
    var visibleLines: [String]? {
        guard let surface, let handle = Mirror(reflecting: surface).descendant("surface") as? ghostty_surface_t else { return nil }

        let size = ghostty_surface_size(handle)
        guard size.columns > 0 else { return [] }

        return (0..<UInt32(size.rows)).map { row in
            let start = ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: 0, y: row)
            let end = ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(size.columns) - 1, y: row)
            var text = ghostty_text_s()
            guard ghostty_surface_read_text(handle, ghostty_selection_s(top_left: start, bottom_right: end, rectangle: false), &text) else { return "" }

            defer { ghostty_surface_free_text(handle, &text) }
            guard let pointer = text.text, text.text_len > 0 else { return "" }

            return String(decoding: UnsafeRawBufferPointer(start: pointer, count: Int(text.text_len)), as: UTF8.self)
        }
    }
}
