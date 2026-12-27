import Foundation
import Security

/// Identifies one exact version of an app. An ad-hoc signature has no other identity.
public enum CodeHash {
    /// The code requirement that only this version satisfies. The parts for Apple silicon and Intel each have their own hash.
    public static func requirement(for app: URL) throws -> String {
        guard let architectures = Bundle(url: app)?.executableArchitectures, !architectures.isEmpty else { throw CocoaError(.executableNotLoadable) }
        return try architectures.map { "cdhash H\"\(try hash(of: app, architecture: $0))\"" }.joined(separator: " or ")
    }

    private static func hash(of app: URL, architecture: NSNumber) throws -> String {
        var code: SecStaticCode?, information: CFDictionary?
        let attributes = [kSecCodeAttributeArchitecture: architecture] as CFDictionary
        let status = SecStaticCodeCreateWithPathAndAttributes(app as CFURL, [], attributes, &code)
        guard status == errSecSuccess, let code, SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let hash = (information as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
        else { throw CocoaError(.executableNotLoadable) }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}
