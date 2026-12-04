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

        // 注意：
        // 1. "Software Signing" 是 macOS SIP 内置核心系统应用的签名，必须严格保护；
        // 2. "Apple Mac OS Application Signing" 是 Mac App Store 商店分发证书（微信、钉钉、WPS、腾讯视频等所有商店下载应用均由此证书重签），绝不能误判为不可卸载系统组件！
        let isAppleSystemProtected: Bool = {
            if let auth = authorityName, auth == "Software Signing" {
                return true
            }
            if let id = identifier, SafetyGuard.isAppleProtectedIdentifier(id, signingAuthority: authorityName) {
                return true
            }
            return false
        }()

        return CodeSignInfo(
            identifier: identifier,
            teamIdentifier: teamID,
            authorityName: authorityName,
            isAppleSigned: isAppleSystemProtected
        )
    }
}
