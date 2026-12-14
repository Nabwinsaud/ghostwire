import Foundation
import Crypto
import X509
import SwiftASN1
import NIOSSL
import NIOConcurrencyHelpers

/// Your own tiny certificate authority.
/// HOW IT WORKS: the browser only trusts HTTPS sites whose certificate is signed by a trusted CA.
/// We create our own CA once, you trust it in macOS Keychain, then for every site we visit we
/// sign a fresh "fake" certificate for that host. The browser accepts it, so we can read the traffic.
public final class CertificateAuthority: @unchecked Sendable {
    public let certURL: URL
    public let certPEM: String
    private let caCert: Certificate
    private let caKey: Certificate.PrivateKey
    private let caNIOCert: NIOSSLCertificate
    // One key for all leaf certs: signing a cert is fast, generating keys per host is not needed.
    private let leafKey = P256.Signing.PrivateKey()
    private let nioLeafKey: NIOSSLPrivateKey
    private let cache = NIOLockedValueBox<[String: NIOSSLContext]>([:])

    /// Loads the CA from `directory`, or creates it on first run.
    public init(directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let keyURL = directory.appendingPathComponent("ca-key.pem")
        certURL = directory.appendingPathComponent("ca.pem")

        let key: P256.Signing.PrivateKey
        if let keyPEM = try? String(contentsOf: keyURL, encoding: .utf8),
           let pem = try? String(contentsOf: certURL, encoding: .utf8) {
            key = try P256.Signing.PrivateKey(pemRepresentation: keyPEM)
            caCert = try Certificate(pemEncoded: pem)
            certPEM = pem
        } else {
            key = P256.Signing.PrivateKey()
            let signer = Certificate.PrivateKey(key)
            let name = try DistinguishedName {
                CommonName("Ghostwire Local CA")
                OrganizationName("Ghostwire")
            }
            let now = Date()
            caCert = try Certificate(
                version: .v3,
                serialNumber: Certificate.SerialNumber(),
                publicKey: signer.publicKey,
                notValidBefore: now - 86_400,
                notValidAfter: now + 10 * 365 * 86_400,
                issuer: name,
                subject: name,
                signatureAlgorithm: .ecdsaWithSHA256,
                extensions: try Certificate.Extensions {
                    Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
                    Critical(KeyUsage(keyCertSign: true, cRLSign: true))
                },
                issuerPrivateKey: signer
            )
            certPEM = try caCert.serializeAsPEM().pemString
            // Private key must never be world-readable: anyone with it can impersonate any site to you.
            guard fm.createFile(atPath: keyURL.path, contents: Data(key.pemRepresentation.utf8),
                                attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try certPEM.write(to: certURL, atomically: true, encoding: .utf8)
        }
        caKey = Certificate.PrivateKey(key)
        caNIOCert = try NIOSSLCertificate(bytes: Array(certPEM.utf8), format: .pem)
        nioLeafKey = try NIOSSLPrivateKey(bytes: Array(leafKey.pemRepresentation.utf8), format: .pem)
    }

    /// A TLS server context presenting a certificate for `host`, signed by our CA. Cached per host.
    public func serverContext(for host: String) throws -> NIOSSLContext {
        if let ctx = cache.withLockedValue({ $0[host] }) { return ctx }

        let now = Date()
        let altName: GeneralName
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            altName = .ipAddress(ASN1OctetString(contentBytes: withUnsafeBytes(of: v4) { ArraySlice($0) }))
        } else {
            altName = .dnsName(host)
        }
        let leaf = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: Certificate.PublicKey(leafKey.publicKey),
            notValidBefore: now - 86_400,
            notValidAfter: now + 365 * 86_400, // macOS rejects TLS certs valid > 825 days
            issuer: caCert.subject,
            subject: try DistinguishedName { CommonName(host) },
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.serverAuth])
                SubjectAlternativeNames([altName])
            },
            issuerPrivateKey: caKey
        )
        var der = DER.Serializer()
        try der.serialize(leaf)

        var config = TLSConfiguration.makeServerConfiguration(
            certificateChain: [.certificate(try NIOSSLCertificate(bytes: der.serializedBytes, format: .der)),
                               .certificate(caNIOCert)],
            privateKey: .privateKey(nioLeafKey)
        )
        config.applicationProtocols = ["http/1.1"] // shortcut: HTTP/1.1 only to the browser; add h2 later
        let ctx = try NIOSSLContext(configuration: config)
        cache.withLockedValue { $0[host] = ctx }
        return ctx
    }
}
