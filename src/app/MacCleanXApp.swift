import AppKit
import SwiftUI

#if !MACCLEANX_RELOAD_LIBRARY
private typealias LocalState<Value> = SwiftUI.State<Value>

@main
struct MacCleanXApp: App {
    private static let initialWindowFrameSize = CGSize(width: 1150, height: 736)

    @AppStorage("didShowFullDiskAccessStartupPrompt") private var didShowFullDiskAccess = false
    @LocalState private var showsFullDiskAccess = false
    @LocalState private var minimumContentSize = CGSize.zero

    #if MACCLEANX_DEV
    @StateObject private var hotReload = HotReloadController()
    #else
    @StateObject private var state = AppState()
    #endif

    var body: some Scene {
        Window("MacCleanX", id: "main") {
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
                    Text("MacCleanX uses Full Disk Access to find protected app data, including browser profiles. Allow this copy of MacCleanX in System Settings, then reopen it.")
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
        #if MACCLEANX_DEV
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
        private let size: CGSize
        private let setMinimumContentSize: (CGSize) -> Void
        private weak var configuredWindow: NSWindow?

        init(size: CGSize, setMinimumContentSize: @escaping (CGSize) -> Void) {
            self.size = size
            self.setMinimumContentSize = setMinimumContentSize
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== configuredWindow else { return }
            configuredWindow = window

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
    }
}
#endif
