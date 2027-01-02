import Foundation
import InboxCore

extension MailModel {
  /// claim `name`@hafa.cc; what went wrong, as the user reads it, or nil when it went through.
  func claimAddress(_ name: String) async -> String? {
    await addressCall { [backend] in try await backend.claimAddress(name: name) }
  }

  /// ask the server to look for the address's confirmation again; what went wrong, or nil.
  func checkAddress() async -> String? {
    await addressCall { [backend] in try await backend.checkAddress() }
  }

  /// the address this account held before it was deleted, the only one it can take back; nil
  /// for none or when it can't be learned.
  func formerAddress() async -> String? {
    (try? await backend.formerAddress()) ?? nil
  }

  private func addressCall(_ call: @escaping @MainActor () async throws -> Void) async -> String? {
    do {
      try await call()
      return nil
    } catch {
      return backend.addressErrorText(error)
    }
  }
}
