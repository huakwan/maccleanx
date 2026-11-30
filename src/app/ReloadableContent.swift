#if MACCLEANX_DEV
import SwiftUI

typealias ReloadableContent = (view: AnyView, canReload: @MainActor () -> Bool)

@MainActor
func makeReloadableContent() -> ReloadableContent {
    let state = AppState()
    return (AnyView(MainSplitView(state: state)), {
        !state.isBusy && state.confirmation == nil && state.report == nil
    })
}

#if MACCLEANX_RELOAD_LIBRARY
@_cdecl("maccleanx_create_reloadable_content")
public func maccleanx_create_reloadable_content() -> UnsafeMutableRawPointer {
    let result = UnsafeMutablePointer<ReloadableContent>.allocate(capacity: 1)
    result.initialize(to: MainActor.assumeIsolated { makeReloadableContent() })
    return UnsafeMutableRawPointer(result)
}
#endif
#endif
