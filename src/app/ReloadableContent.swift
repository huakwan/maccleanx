#if MACZESTKIT_DEV
import SwiftUI

typealias ReloadableContent = (view: AnyView, canReload: @MainActor () -> Bool)

@MainActor
func makeReloadableContent() -> ReloadableContent {
    let state = AppState()
    return (AnyView(MainSplitView(state: state)), {
        !state.isBusy && state.confirmation == nil && state.report == nil
    })
}

#if MACZESTKIT_RELOAD_LIBRARY
@_cdecl("maczestkit_create_reloadable_content")
public func maczestkit_create_reloadable_content() -> UnsafeMutableRawPointer {
    let result = UnsafeMutablePointer<ReloadableContent>.allocate(capacity: 1)
    result.initialize(to: MainActor.assumeIsolated { makeReloadableContent() })
    return UnsafeMutableRawPointer(result)
}
#endif
#endif
