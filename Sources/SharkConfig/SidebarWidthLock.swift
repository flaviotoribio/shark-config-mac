import AppKit
import SwiftUI

/// Pins the sidebar of the enclosing split view to one width, so it can't be dragged narrower,
/// wider or shut
struct SidebarWidthLock: NSViewRepresentable {
    let width: CGFloat

    func makeNSView(context: Context) -> NSView { LockView(width: width) }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class LockView: NSView {
        private let width: CGFloat

        init(width: CGFloat) {
            self.width = width
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The split view is only assembled after this view is in the window
            DispatchQueue.main.async { [weak self] in self?.lockSidebar() }
        }

        private var observations: [NSKeyValueObservation] = []

        private func lockSidebar() {
            guard let controller = enclosingSplitViewController, let sidebar = controller.splitViewItems.first else {
                return
            }
            pin(sidebar)
            controller.splitView.setPosition(width, ofDividerAt: 0)
            // SwiftUI puts its own values back when the view updates, so they are pinned again
            observations = [
                sidebar.observe(\.canCollapse) { [weak self] item, _ in self?.pin(item) },
                sidebar.observe(\.isCollapsed) { [weak self] item, _ in self?.pin(item) },
                sidebar.observe(\.minimumThickness) { [weak self] item, _ in self?.pin(item) },
                sidebar.observe(\.maximumThickness) { [weak self] item, _ in self?.pin(item) },
            ]
        }

        private func pin(_ sidebar: NSSplitViewItem) {
            if sidebar.canCollapse { sidebar.canCollapse = false }
            if sidebar.canCollapseFromWindowResize { sidebar.canCollapseFromWindowResize = false }
            if sidebar.isCollapsed { sidebar.isCollapsed = false }
            if sidebar.minimumThickness != width { sidebar.minimumThickness = width }
            if sidebar.maximumThickness != width { sidebar.maximumThickness = width }
        }

        /// The sidebar floats above the split view rather than sitting inside it, so the search
        /// starts from the window
        private var enclosingSplitViewController: NSSplitViewController? {
            guard let root = window?.contentView else { return nil }
            var pending = [root]
            while let view = pending.popLast() {
                if let controller = (view as? NSSplitView)?.delegate as? NSSplitViewController {
                    return controller
                }
                pending.append(contentsOf: view.subviews)
            }
            return nil
        }
    }
}
