import Foundation
import PrivateHeaderKitHelperProtocol
import PrivateHeaderKitSourceInspection

extension PrivateHeaderGeneration.GenerationExecutor {
  package func prepare(_ plan: PrivateHeaderGeneration.Plan) async throws -> PreparedPlan {
    let systemRoot = plan.executionMode.systemRoot
    let inventory = plan.useSharedCache ? try await loadSharedCacheInventory(for: plan) : nil
    let catalog: TargetDiscovery.Catalog
    switch plan.input {
    case .application(let application):
      catalog = try application.catalog()
    case .device(let deviceSource):
      if let inventory, inventory.cacheUUID != deviceSource.cacheUUID {
        throw PrivateHeaderGeneration.GenerationError.deviceCacheChanged(
          expected: deviceSource.cacheUUID, actual: inventory.cacheUUID
        )
      }
      catalog = try deviceSource.validatedCatalog()
    case .local:
      catalog = try TargetDiscovery.discover(
        in: systemRoot,
        sharedCacheImagePaths: inventory?.imagePaths ?? []
      )
    }
    var seen: Set<String> = []
    let selectedTargets = try catalog.selectedGroups(matching: plan.targetQuery)
      .flatMap(\.executionTargets)
      .filter { seen.insert($0.candidate.identifier).inserted }
    guard !selectedTargets.isEmpty else {
      throw PrivateHeaderGeneration.GenerationError.noDiscoveredTargets(
        systemRoot: systemRoot.path
      )
    }
    return PreparedPlan(
      plan: plan,
      selectedTargets: selectedTargets,
      inventory: inventory
    )
  }

  private func loadSharedCacheInventory(
    for plan: PrivateHeaderGeneration.Plan
  ) async throws -> PrivateHeaderKitSharedCacheInventory {
    try Task.checkCancellation()
    let invocation = PrivateHeaderGeneration.RawDumping.makeSharedCacheInventoryInvocation(
      executionMode: plan.executionMode
    )
    let data = try await sharedCacheInventoryRunner(invocation)
    try Task.checkCancellation()
    let inventory = try JSONDecoder().decode(
      PrivateHeaderKitSharedCacheInventory.self,
      from: data
    )
    guard inventory.producerVersion == plan.producerVersion else {
      throw PrivateHeaderGeneration.GenerationError.producerVersionMismatch(
        expected: plan.producerVersion,
        actual: inventory.producerVersion
      )
    }
    guard !inventory.imagePaths.isEmpty else {
      throw PrivateHeaderGeneration.GenerationError.emptySharedCacheInventory(
        cacheUUID: inventory.cacheUUID
      )
    }
    return inventory
  }
}
