import Foundation

/// A client certificate with its key as a PKCS#12 file (password `secret`, subject "HAAuthKit Test
/// Client"), signed by a test authority whose certificate is in the file too. Valid for a century.
public enum ClientCertificateFixture {
    public static let password = "secret"
    public static let displayName = "HAAuthKit Test Client"

    public static var pkcs12: Data {
        Data(base64Encoded: base64.replacingOccurrences(of: "\n", with: ""))!
    }

    private static let base64 = """
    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
    AA==
    """
}
