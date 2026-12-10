import Foundation

/// Where a server's tokens live. `HAKeychainTokenStore` keeps them in the Keychain and
/// `HAInMemoryTokenStore` in memory; conform your own type when an app already stores them somewhere.
///
/// One store holds the tokens of one server. `nil` means nobody is logged in.
public protocol HATokenStore: Sendable {
    func read() -> HATokenInfo?

    /// Changes the stored tokens in one step: `body` receives what is stored and leaves what should
    /// be. It has to be one step because a refresh and a login can finish at the same moment, and a
    /// separate read and write would let the older answer overwrite the newer one.
    func update(_ body: (inout HATokenInfo?) -> Void)
}
