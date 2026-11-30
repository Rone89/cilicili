import Foundation

extension BiliAPIClient {
    func prewarmStartupResources() async {
        // `fetchNavUser()` shares `/x/web-interface/nav` and automatically persists
        // any returned `wbi_img` keys (even on anonymous `-101` payloads). Only fall
        // back to `prewarmPlaybackSigningKeys()` if WBI keys are still missing.
        _ = try? await fetchNavUser()
        if await state.freshCachedWBIKeys() == nil {
            await prewarmPlaybackSigningKeys()
        }
    }

    func resetPlaybackAuthorizationState() async {
        await state.clearAllPlayURLFailuresAndTasks()
        await ResourceCacheCenter.clearAPI()
    }

    func activeNavUserTask() async -> Task<NavUserInfo, Error>? {
        await state.navUserTask()
    }

    func storeNavUserTask(_ task: Task<NavUserInfo, Error>) async {
        await state.setNavUserTask(task)
    }

    func clearStoredNavUserTask() async {
        await state.clearNavUserTask()
    }
}
