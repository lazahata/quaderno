import Foundation
import Security

/// Handles Quaderno's device-CA TLS trust evaluation and upload progress callbacks.
public final class QuadernoSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let pinnedCACertificate: SecCertificate?
    private let allowUntrustedCertificate: Bool
    private let lock = NSLock()
    private var uploadProgressHandlers: [Int: @Sendable (Double) -> Void] = [:]

    public init(caCertificatePEM: String?, allowUntrustedCertificate: Bool = true) {
        if let pem = caCertificatePEM,
           let (_, der) = try? PEMCodec.decodePEM(pem),
           let cert = SecCertificateCreateWithData(nil, der as CFData) {
            self.pinnedCACertificate = cert
        } else {
            self.pinnedCACertificate = nil
        }
        self.allowUntrustedCertificate = allowUntrustedCertificate
        super.init()
    }

    public func registerUploadProgress(taskIdentifier: Int, handler: @escaping @Sendable (Double) -> Void) {
        lock.lock()
        uploadProgressHandlers[taskIdentifier] = handler
        lock.unlock()
    }

    public func clearUploadProgress(taskIdentifier: Int) {
        lock.lock()
        uploadProgressHandlers.removeValue(forKey: taskIdentifier)
        lock.unlock()
    }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        if let caCert = pinnedCACertificate {
            // Evaluate the device's certificate chain against the CA certificate received
            // during DH-authenticated PIN pairing. Using BasicX509 avoids false failures
            // when the device IP changes between USB link-local and Wi-Fi DHCP.
            let policy = SecPolicyCreateBasicX509()
            SecTrustSetPolicies(serverTrust, policy)
            SecTrustSetAnchorCertificates(serverTrust, [caCert] as CFArray)
            SecTrustSetAnchorCertificatesOnly(serverTrust, true)

            var error: CFError?
            if SecTrustEvaluateWithError(serverTrust, &error) {
                completionHandler(.useCredential, URLCredential(trust: serverTrust))
                return
            }
            // Some Quaderno firmware variants return the leaf server cert itself in /register/ca;
            // check exact leaf certificate byte match as a fallback pin.
            if let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
               let leaf = chain.first {
                let leafDER = SecCertificateCopyData(leaf) as Data
                let pinnedDER = SecCertificateCopyData(caCert) as Data
                if leafDER == pinnedDER {
                    completionHandler(.useCredential, URLCredential(trust: serverTrust))
                    return
                }
            }
        }

        if allowUntrustedCertificate {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = min(max(Double(totalBytesSent) / Double(totalBytesExpectedToSend), 0.0), 1.0)
        lock.lock()
        let handler = uploadProgressHandlers[task.taskIdentifier]
        lock.unlock()
        handler?(fraction)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        clearUploadProgress(taskIdentifier: task.taskIdentifier)
    }
}
