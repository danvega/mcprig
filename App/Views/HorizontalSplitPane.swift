import AppKit
import SwiftUI

/// A pure-SwiftUI horizontal split pane with a draggable divider that stays strictly
/// inside the detail content area below the window toolbar (avoiding AppKit's
/// `HSplitView` behavior of extending vertical split dividers into the titlebar).
struct HorizontalSplitPane<Leading: View, Trailing: View>: View {
    let minLeadingWidth: CGFloat
    let minTrailingWidth: CGFloat
    @State private var leadingWidth: CGFloat
    @State private var dragStartWidth: CGFloat?
    @State private var isHoveringDivider = false
    private let leading: () -> Leading
    private let trailing: () -> Trailing

    init(
        idealLeadingWidth: CGFloat,
        minLeadingWidth: CGFloat,
        minTrailingWidth: CGFloat,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.minLeadingWidth = minLeadingWidth
        self.minTrailingWidth = minTrailingWidth
        _leadingWidth = State(initialValue: idealLeadingWidth)
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        GeometryReader { geo in
            let maxAllowed = max(
                minLeadingWidth,
                min(660, geo.size.width - minTrailingWidth - 1)
            )
            let clampedLeading = min(max(leadingWidth, minLeadingWidth), maxAllowed)

            HStack(spacing: 0) {
                leading()
                    .frame(width: clampedLeading)
                    .frame(maxHeight: .infinity)

                dividerHandle(clampedLeading: clampedLeading, maxAllowed: maxAllowed)

                trailing()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func dividerHandle(clampedLeading: CGFloat, maxAllowed: CGFloat) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 7)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering && !isHoveringDivider {
                            isHoveringDivider = true
                            NSCursor.resizeLeftRight.push()
                        } else if !hovering && isHoveringDivider {
                            isHoveringDivider = false
                            NSCursor.pop()
                        }
                    }
                    .onDisappear {
                        if isHoveringDivider {
                            isHoveringDivider = false
                            NSCursor.pop()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                if dragStartWidth == nil {
                                    dragStartWidth = clampedLeading
                                }
                                let proposed = (dragStartWidth ?? clampedLeading) + value.translation.width
                                leadingWidth = min(max(proposed, minLeadingWidth), maxAllowed)
                            }
                            .onEnded { _ in
                                dragStartWidth = nil
                            }
                    )
            }
            .zIndex(2)
    }
}
