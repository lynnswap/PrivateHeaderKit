import Foundation

extension PrivateHeaderGeneration.RawDumping {
  package static func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  package static func sshCommand(destination: String, script: String, controlPath: String? = nil) -> [String] {
    let path = "/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:"
      + "/iosbinpack64/usr/bin:/iosbinpack64/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    var command = ["ssh", "-T"]
    if let controlPath { command += ["-S", controlPath, "-o", "ControlMaster=no", "-o", "BatchMode=yes"] }
    return command + ["--", destination,
      "export PATH=" + shellQuote(path) + "; exec sh -c " + shellQuote(script)]
  }
}

extension PrivateHeaderGeneration.RawDumping.ExecutionMode {
  func remoteAttemptDirectory(for id: UUID) -> String? {
    guard case .ssh(let connection) = self else { return nil }
    return connection.directory + "/runs/" + id.uuidString.lowercased()
  }
}

extension PrivateHeaderGeneration.RawDumping.Invocation {
  package var remoteAttemptDirectory: String? {
    executionMode.remoteAttemptDirectory(for: processHandshakeID)
  }
}
