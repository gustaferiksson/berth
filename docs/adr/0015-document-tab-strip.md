# 0015 Document tabs are our own SwiftUI strip

Supersedes 0013.

## Context

0013 embedded AppKit's private `NSTabBar` for Review's document tabs. It stretched its track across the whole row, could not italicise preview tabs or show icons, rendered offscreen only in its inactive tint, and needed an Objective-C exception catcher plus a runtime selector check because the class can change between releases.

## Decision

`DocumentTabBar` is a SwiftUI strip built from the shared pill pieces in `PillPicker.swift` (`PillTrack`, `PillThumb`, `PillStyle`, `PillButtonGroup`), so the tabs, the back and forward buttons and the trailing buttons share one track, height, inset and spring.

- The strip hugs its tabs (`HuggingScroll` sizes the horizontal scroll view to its content up to the space offered); the empty space to the right stays empty. Each tab is sized to its icon and title (180 pt at most, middle truncation) and reserves its semibold width, so selection never shifts its neighbours. When the tabs don't fit, `FittingTabs` caps the widest titles evenly so every tab stays visible, down to 80 pt a tab; past that the tabs keep their own widths and the strip scrolls.
- The selected tab carries the pill thumb (moved with `matchedGeometryEffect`), the others highlight on hover. The icon slot turns into the close button on hover and on the selected tab; middle-click closes. A child agent tab keeps its status dot, a preview tab is italic.
- Every change uses `PillStyle.spring` (an ease when Reduce Motion is on). Drag to reorder offsets the neighbours live from measured widths; on drop the dragged tab glides into its slot and only then does one non-animated transaction move the tab in `ReviewModel`, so nothing jumps.
- Each tab is its own view and keeps hover and drag state locally; the strip reads plain `DocumentTabItem` values, never `Store`.

## Rejected alternatives

- Keeping `NSTabBar`: the look 0013 wanted, but a private class guarded by an exception catcher, no italics, no icons, and a full-width track.
- Real window tabs: one window per document, in the titlebar instead of the document column.

## Known limits

- A snapshot window is never key, so the key-window look and real pointer feel (momentum scrolling, hover fades) are checked by hand.
