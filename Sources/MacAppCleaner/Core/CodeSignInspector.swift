import Foundation
import Security

/// 代码签名信息结构
struct CodeSignInfo {
    let identifier: String?
    let teamIdentifier: String?
    let authorityName: String?
    let isAppleSigned: Bool
}

/// 基于 macOS 原生 Security.framework 提取应用代码签名与 TeamIdentifier
enum CodeSignInspector {

    static func inspect(bundleURL: URL) -> CodeSignInfo {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return CodeSignInfo(identifier: nil, teamIdentifier: nil, authorityName: nil, isAppleSigned: false)
        }

        var infoCF: CFDictionary?
        let copyFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
        let copyStatus = SecCodeCopySigningInformation(code, copyFlags, &infoCF)
        guard copyStatus == errSecSuccess, let dict = infoCF as? [String: Any] else {
            return CodeSignInfo(identifier: nil, teamIdentifier: nil, authorityName: nil, isAppleSigned: false)
        }

        let identifier = dict[kSecCodeInfoIdentifier as String] as? String
        let teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String

        var authorityName: String?
        if let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let leafCert = certs.first {
            var commonName: CFString?
            if SecCertificateCopyCommonName(leafCert, &commonName) == errSecSuccess,
               let cn = commonName as String? {
                authorityName = cn
            }
        }

        let isApple: Bool = {
            if let auth = authorityName {
                if auth == "Software Signing" || auth.hasPrefix("Apple Mac OS Application Signing") {
                    return true
                }
            }
            if let id = identifier, SafetyGuard.isAppleProtectedIdentifier(id) {
                return true
            }
            return false
        }()

        return CodeSignInfo(
            identifier: identifier,
            teamIdentifier: teamID,
            authorityName: authorityName,
            isAppleSigned: isApple
        )
    }
}
