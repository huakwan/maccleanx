import AppKit
import SwiftUI

#if !MACZESTKIT_RELOAD_LIBRARY
private typealias LocalState<Value> = SwiftUI.State<Value>

@main
struct MacZestKitApp: App {
    private static let initialWindowFrameSize = CGSize(width: 1150, height: 736)

    @AppStorage("didShowFullDiskAccessStartupPrompt") private var didShowFullDiskAccess = false
    @LocalState private var showsFullDiskAccess = false
    @LocalState private var minimumContentSize = CGSize.zero

    #if MACZESTKIT_DEV
    @StateObject private var hotReload = HotReloadController()
    #else
    @StateObject private var state = AppState()
    #endif

    var body: some Scene {
        Window("MacZestKit", id: "main") {
            content
                .frame(minWidth: minimumContentSize.width, minHeight: minimumContentSize.height)
                .background {
                    InitialWindowSize(size: Self.initialWindowFrameSize) { minimumContentSize = $0 }
                }
                .preferredColorScheme(.dark)
                .onAppear {
                    if !didShowFullDiskAccess { showsFullDiskAccess = true }
                }
                .alert("Full Disk Access", isPresented: $showsFullDiskAccess) {
                    Button("Open Full Disk Access") {
                        didShowFullDiskAccess = true
                        openFullDiskAccess()
                    }
                    Button("Not Now", role: .cancel) {
                        didShowFullDiskAccess = true
                    }
                } message: {
                    Text("MacZestKit uses Full Disk Access to find protected app data, including browser profiles. Allow this copy of MacZestKit in System Settings, then reopen it.")
                }
        }
        .defaultSize(Self.initialWindowFrameSize)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Full Disk Access…", action: openFullDiskAccess)
            }
        }
    }

    private func openFullDiskAccess() {
        let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        if let pane, NSWorkspace.shared.open(pane) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    @ViewBuilder
    private var content: some View {
        #if MACZESTKIT_DEV
        hotReload.content
            .id(hotReload.generation)
            .overlay(alignment: .bottomTrailing) {
                if let status = hotReload.status {
                    Text(status)
                        .font(.caption)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                        .help(status)
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { hotReload.startWatching() }
        #else
        MainSplitView(state: state)
        #endif
    }
}

private struct InitialWindowSize: NSViewRepresentable {
    let size: CGSize
    let setMinimumContentSize: (CGSize) -> Void

    func makeNSView(context: Context) -> WindowSizingView {
        WindowSizingView(size: size, setMinimumContentSize: setMinimumContentSize)
    }

    func updateNSView(_ nsView: WindowSizingView, context: Context) {}

    final class WindowSizingView: NSView {
        private struct ActiveDrag {
            let startMouse: CGPoint
            let startOrigin: CGPoint
        }

        private let size: CGSize
        private let setMinimumContentSize: (CGSize) -> Void
        private weak var configuredWindow: NSWindow?
        private var activeDrag: ActiveDrag?
        private var eventMonitor: Any?
        private var resignObserver: NSObjectProtocol?

        init(size: CGSize, setMinimumContentSize: @escaping (CGSize) -> Void) {
            self.size = size
            self.setMinimumContentSize = setMinimumContentSize
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
            }
            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== configuredWindow else { return }
            configuredWindow = window
            installDragMonitorIfNeeded()

            // Apply the starting size after SwiftUI sets up the window's frame autosave.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.setFrameAutosaveName("")

                var frame = window.frame
                self.setMinimumContentSize(CGSize(
                    width: self.size.width - (frame.width - self.bounds.width),
                    height: self.size.height - (frame.height - self.bounds.height)
                ))
                window.minSize = self.size
                frame.origin.y += frame.height - self.size.height
                frame.size = self.size
                window.setFrame(frame, display: true)
            }
        }

        private func installDragMonitorIfNeeded() {
            if eventMonitor == nil {
                eventMonitor = NSEvent.addLocalMonitorForEvents(
                    matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
                ) { [weak self] event in
                    self?.handleMouseEvent(event) ?? event
                }
            }
            if resignObserver == nil {
                resignObserver = NotificationCenter.default.addObserver(
                    forName: NSApplication.didResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.activeDrag = nil
                }
            }
        }

        private func handleMouseEvent(_ event: NSEvent) -> NSEvent? {
            switch event.type {
            case .leftMouseDown:
                guard let window,
                      event.window === window,
                      window.attachedSheet == nil,
                      !window.styleMask.contains(.fullScreen),
                      event.clickCount == 1,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
                    return event
                }

                let excludedRects: [CGRect] = [
                    NSWindow.ButtonType.closeButton,
                    .miniaturizeButton,
                    .zoomButton
                ].compactMap { type in
                    guard let button = window.standardWindowButton(type), !button.isHidden else { return nil }
                    return button.convert(button.bounds, to: nil).insetBy(dx: -2, dy: -2)
                }

                guard WindowDragGeometry.shouldStartDrag(
                    locationInWindow: event.locationInWindow,
                    windowSize: window.frame.size,
                    excludedRects: excludedRects
                ) else {
                    return event
                }

                if let hit = window.contentView?.hitTest(event.locationInWindow),
                   hit is NSControl || hit is NSTextView {
                    return event
                }

                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
                if !window.isKeyWindow {
                    window.makeKeyAndOrderFront(nil)
                }

                activeDrag = ActiveDrag(
                    startMouse: NSEvent.mouseLocation,
                    startOrigin: window.frame.origin
                )
                return nil

            case .leftMouseDragged:
                guard let drag = activeDrag, let window else { return event }
                let nextOrigin = WindowDragGeometry.draggedOrigin(
                    startOrigin: drag.startOrigin,
                    startMouse: drag.startMouse,
                    currentMouse: NSEvent.mouseLocation
                )
                window.setFrameOrigin(nextOrigin)
                return nil

            case .leftMouseUp:
                guard let drag = activeDrag, let window else { return event }
                activeDrag = nil
                let currentMouse = NSEvent.mouseLocation
                let rawOrigin = WindowDragGeometry.draggedOrigin(
                    startOrigin: drag.startOrigin,
                    startMouse: drag.startMouse,
                    currentMouse: currentMouse
                )
                let finalOrigin = WindowDragGeometry.clampedReleaseOrigin(
                    origin: rawOrigin,
                    windowSize: window.frame.size,
                    mouseLocation: currentMouse,
                    screenFrames: NSScreen.screens.map(\.frame),
                    visibleFrames: NSScreen.screens.map(\.visibleFrame)
                )
                window.setFrameOrigin(finalOrigin)
                return nil

            default:
                return event
            }
        }
    }
}
#endif
