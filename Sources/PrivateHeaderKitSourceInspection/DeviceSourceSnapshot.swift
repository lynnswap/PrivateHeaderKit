import Foundation
import PrivateHeaderKitHelperProtocol

/// Metadata and a target catalog collected by the helper on the source device.
package struct DeviceSourceSnapshot: Codable, Hashable, Sendable {
  package static let currentSchemaVersion = 2
  package let schemaVersion: Int
  package let producerVersion: String
  package let systemVersion: PrivateHeaderKitOperatingSystemVersion
  package let architecture: String
  package let cacheUUID: UUID
  package let catalog: TargetDiscovery.Catalog

  package static func collect(
    systemRoot: URL = URL(fileURLWithPath: "/", isDirectory: true),
    architecture: String,
    inventory: PrivateHeaderKitSharedCacheInventory
  ) throws -> Self {
    let systemVersion = try PrivateHeaderKitOperatingSystemVersion.collect(systemRoot: systemRoot)
    let catalog = try TargetDiscovery.discover(
      in: systemRoot, sharedCacheImagePaths: inventory.imagePaths
    )
    return Self(
      schemaVersion: currentSchemaVersion,
      producerVersion: PrivateHeaderKitBuildInfo.version,
      systemVersion: systemVersion,
      architecture: architecture,
      cacheUUID: inventory.cacheUUID,
      catalog: catalog
    )
  }
}
