import SwiftUI
#if os(macOS)
import AppKit
#endif

private struct WindowModalOverlay {
    let sourceBounds: Anchor<CGRect>
    let opacity: Double
    let dismiss: () -> Void
    let panel: AnyView
}

private struct WindowModalOverlayKey: PreferenceKey {
    static var defaultValue: WindowModalOverlay? { nil }

    static func reduce(value: inout WindowModalOverlay?, nextValue: () -> WindowModalOverlay?) {
        value = nextValue() ?? value
    }
}

extension View {
    func windowModalOverlay<Panel: View>(
        opacity: Double,
        dismiss: @escaping () -> Void,
        @ViewBuilder panel: () -> Panel
    ) -> some View {
        let panel = AnyView(panel())
        return anchorPreference(key: WindowModalOverlayKey.self, value: .bounds) {
            WindowModalOverlay(sourceBounds: $0, opacity: opacity, dismiss: dismiss, panel: panel)
        }
    }

    func windowModalOverlayHost() -> some View {
        overlayPreferenceValue(WindowModalOverlayKey.self) { presentation in
            if let presentation {
                GeometryReader { proxy in
                    let sourceBounds = proxy[presentation.sourceBounds]
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(presentation.opacity)
                            .ignoresSafeArea(.container, edges: backdropEdges)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: presentation.dismiss)
                            .accessibilityHidden(true)

                        presentation.panel
                            .frame(width: sourceBounds.width, height: sourceBounds.height)
                            .position(x: sourceBounds.midX, y: sourceBounds.midY)
                            .accessibilityAddTraits(.isModal)
                            .accessibilityAction(.escape, presentation.dismiss)
                    }
                }
                #if os(macOS)
                .background {
                    MacModalTitlebarOverlay(opacity: presentation.opacity, dismiss: presentation.dismiss)
                }
                #endif
            }
        }
    }

    private var backdropEdges: Edge.Set {
        #if os(macOS)
        [.horizontal, .bottom]
        #else
        .all
        #endif
    }
}

#if os(macOS)
private struct MacModalTitlebarOverlay: NSViewRepresentable {
    let opacity: Double
    let dismiss: () -> Void

    func makeNSView(context: Context) -> TitlebarAnchor { TitlebarAnchor() }

    func updateNSView(_ view: TitlebarAnchor, context: Context) {
        view.cover.layer?.backgroundColor = NSColor.black.withAlphaComponent(opacity).cgColor
        view.cover.dismiss = dismiss
        view.updateCover()
    }

    static func dismantleNSView(_ view: TitlebarAnchor, coordinator: ()) {
        view.cover.removeFromSuperview()
    }

    final class TitlebarAnchor: NSView {
        let cover = TitlebarCover()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateCover()
        }

        override func layout() {
            super.layout()
            updateCover()
        }

        func updateCover() {
            guard !bounds.isEmpty, let frameView = window?.contentView?.superview else {
                cover.removeFromSuperview()
                return
            }
            let content = frameView.convert(bounds, from: self)
            let frame = frameView.bounds
            let lowerEdge = frameView.isFlipped ? frame.minY : content.maxY
            let upperEdge = frameView.isFlipped ? content.minY : frame.maxY
            cover.frame = CGRect(x: frame.minX, y: lowerEdge, width: frame.width, height: max(0, upperEdge - lowerEdge))
            guard cover.superview !== frameView else { return }
            cover.removeFromSuperview()
            frameView.addSubview(cover, positioned: .above, relativeTo: nil)
        }
    }

    // AppKit draws the toolbar above the SwiftUI content. Shade its strip once,
    // while leaving the standard window controls available.
    final class TitlebarCover: NSView {
        var dismiss: () -> Void = {}

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if let window, let superview {
                for type: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                    if let button = window.standardWindowButton(type),
                       button.bounds.contains(button.convert(point, from: superview)) {
                        return nil
                    }
                }
            }
            return super.hitTest(point)
        }

        override func mouseDown(with _: NSEvent) {
            dismiss()
        }
    }
}
#endif
