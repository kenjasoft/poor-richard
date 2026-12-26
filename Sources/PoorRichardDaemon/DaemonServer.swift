import Foundation
import PoorRichardSystem
import Security

/// Receives the messages of the app.
final class DaemonServer: NSObject, NSXPCListenerDelegate, DaemonXPC, @unchecked Sendable {
    private let core: DaemonCore
    private let user: uid_t
    private let listener: NSXPCListener

    /// - Parameter app: only this exact version of the app can connect. The certificate is not sufficient, because the user has its key.
    @MainActor init(core: DaemonCore, service: String, user: uid_t, app: URL) throws {
        self.core = core
        self.user = user
        listener = NSXPCListener(machServiceName: service)
        super.init()
        let requirement = "cdhash H\"\(try Self.codeHash(of: app))\""
        listener.setConnectionCodeSigningRequirement(requirement)
        listener.delegate = self
        listener.resume()
        daemonLog.notice("the daemon accepts only \(requirement, privacy: .public)")
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == user else { return false }
        connection.exportedInterface = NSXPCInterface(with: DaemonXPC.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func send(_ request: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard let request = try? JSONDecoder().decode(DaemonRequest.self, from: request) else {
            daemonLog.error("a message is not valid")
            return reply(Data())
        }
        // The main queue keeps the order of the messages. Separate tasks do not.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { reply((try? JSONEncoder().encode(self.core.handle(request))) ?? Data()) }
        }
    }

    private static func codeHash(of app: URL) throws -> String {
        var code: SecStaticCode?, information: CFDictionary?
        let status = SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        guard status == errSecSuccess, let code, SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let hash = (information as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
        else { throw CocoaError(.executableNotLoadable) }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}
