import Foundation
import PrivateHeaderKitSourceInspection

extension DeviceSourceSnapshot {
  package func source() throws -> PrivateHeaderGeneration.Source {
    guard schemaVersion == Self.currentSchemaVersion else {
      throw CocoaError(.coderReadCorrupt, userInfo: [
        NSLocalizedDescriptionKey: "unsupported device source schema \(schemaVersion)"
      ])
    }
    return try PrivateHeaderGeneration.Source(
      platform: .iOS, version: systemVersion.version, build: systemVersion.build,
      metadataIsSeed: systemVersion.metadataIsSeed,
      imageVariant: .iPhoneOS(architecture: architecture, cacheUUID: cacheUUID)
    )
  }

  func validatedCatalog() throws -> TargetDiscovery.Catalog {
    for target in catalog.allExecutionTargets {
      _ = try PrivateHeaderGeneration.ArtifactPath(target.artifactRoot)
    }
    return catalog
  }
}
