import AppKit
import BerthCore
import BerthUI
import Foundation
import SwiftUI

struct BrowserHistoryView: View {
    let browser: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isSearchFocused: Bool
    @State private var query = ""
    @State private var selection: Set<String> = []
    @State private var isConfirmingClear = false

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendar = Calendar.current
        let days = browser.history.days(matching: search, calendar: calendar)
        let timeFormat = Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: calendar.timeZone,
            calendar: calendar
        )

        VStack(spacing: 0) {
            TextField("Search history", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($isSearchFocused)
                .padding(16)

            Group {
                if days.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("No History", systemImage: AppAction.showBrowserHistory.symbol)
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                } else {
                    List(selection: $selection) {
                        ForEach(days) { day in
                            Section {
                                ForEach(day.entries) { entry in
                                    row(entry, timeFormat: timeFormat)
                                        .tag(entry.id)
                                }
                            } header: {
                                if calendar.isDateInToday(day.day) {
                                    Text("Today")
                                } else if calendar.isDateInYesterday(day.day) {
                                    Text("Yesterday")
                                } else {
                                    Text(day.day, format: .dateTime.weekday(.wide).month(.abbreviated).day().year())
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .onDeleteCommand {
                        browser.removeHistory(ids: selection)
                        selection.removeAll()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            HStack {
                Button("Clear History") { isConfirmingClear = true }
                    .disabled(browser.history.entries.isEmpty)
                    .confirmationDialog("Clear all browsing history?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                        Button("Clear History", role: .destructive) {
                            browser.clearHistory()
                            selection.removeAll()
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 560)
        .defaultFocus($isSearchFocused, true)
        .onChange(of: query) { selection.removeAll() }
    }

    private func row(_ entry: BrowserHistoryEntry, timeFormat: Date.VerbatimFormatStyle) -> some View {
        let address = entry.url.absoluteString
        let displayAddress = String(address.dropFirst(entry.url.scheme.map { $0.count + 3 } ?? 0))
        let title = entry.title.isEmpty ? entry.url.host(percentEncoded: false) ?? displayAddress : entry.title
        return HStack(spacing: 10) {
            Image(systemName: "globe")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                Text(displayAddress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(entry.lastVisit, format: timeFormat)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .contentShape(.rect)
        .simultaneousGesture(TapGesture().onEnded {
            let modifiers = NSEvent.modifierFlags
            guard !modifiers.contains(.shift), !modifiers.contains(.control) else { return }

            open(entry.url, inNewTab: modifiers.contains(.command))
        })
        .accessibilityElement(children: .combine)
        .accessibilityAction { open(entry.url) }
        .contextMenu {
            Button("Open") { open(entry.url) }
            Button("Open in New Tab") { open(entry.url, inNewTab: true) }
            Button("Copy Link") { copyToPasteboard(address) }
            Divider()
            Button("Delete", role: .destructive) {
                browser.removeHistory(ids: [entry.id])
                selection.remove(entry.id)
            }
        }
    }

    private func open(_ url: URL, inNewTab: Bool = false) {
        guard let key = browser.sessionKey else { return }

        if !inNewTab, let tab = browser.selectedTab(in: key) {
            tab.load(url)
        } else {
            browser.open(url, in: key)
        }
        dismiss()
    }
}
