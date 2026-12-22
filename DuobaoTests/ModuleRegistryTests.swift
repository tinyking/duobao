import DuobaoCore
import Testing
@testable import Duobao

@Suite("Duobao App Integration Tests")
struct ModuleRegistryTests {
    @Test("AppCoordinator registers all three core modules")
    @MainActor
    func coordinatorRegistersThreeModules() {
        let coordinator = AppCoordinator()
        let ids = coordinator.registry.modules.map(\.id)
        #expect(ids == [.screenshot, .downloader, .publisher])
    }
}
