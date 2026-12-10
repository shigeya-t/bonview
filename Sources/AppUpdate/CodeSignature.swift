import Foundation
import Security

/// Code signature checks for updates. An update is installed only when the downloaded app is
/// signed with a Developer ID certificate of the running app's team, has the same bundle
/// identifier and is notarized: replacing the app needs the team's signing certificate and
/// Apple's notary service, not only control of the download.
public enum CodeSignature {
    public enum Failure: LocalizedError {
        case unreadable(OSStatus)
        case invalid(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let status): "署名を読み取れませんでした (\(status))"
            case .invalid(let detail): "署名を確認できませんでした: \(detail)"
            }
        }
    }

    /// The Developer ID requirement of a team (Apple's designated requirement for Developer ID apps).
    static func developerIDRequirement(team: String) -> String {
        "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The team of the running app when it is validly signed with Developer ID; nil for ad-hoc,
    /// development or unsigned builds (`swift run`, scripts/bundle.sh), which can't update themselves.
    public static func runningDeveloperIDTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return developerIDTeam(of: staticCode)
    }

    /// The team of a bundle validly signed with Developer ID, or nil.
    public static func developerIDTeam(ofAppAt url: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return developerIDTeam(of: staticCode)
    }

    private static func developerIDTeam(of code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              (try? check(code, requirement: developerIDRequirement(team: team), deep: false)) != nil else { return nil }
        return team
    }

    /// Throws unless the bundle at `url`, with everything nested in it, is validly signed with the
    /// team's Developer ID, has `bundleID` as its identifier and is notarized.
    public static func verifyUpdate(appAt url: URL, bundleID: String, team: String) throws {
        var staticCode: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode)
        guard status == errSecSuccess, let staticCode else { throw Failure.unreadable(status) }
        try check(staticCode,
                  requirement: developerIDRequirement(team: team) + " and identifier \"\(bundleID)\" and notarized",
                  deep: true)
    }

    private static func check(_ code: SecStaticCode, requirement text: String, deep: Bool) throws {
        var requirement: SecRequirement?
        var status = SecRequirementCreateWithString(text as CFString, [], &requirement)
        guard status == errSecSuccess, let requirement else { throw Failure.unreadable(status) }
        var flags = kSecCSCheckAllArchitectures | kSecCSStrictValidate
        if deep { flags |= kSecCSCheckNestedCode }
        var error: Unmanaged<CFError>?
        status = SecStaticCodeCheckValidityWithErrors(code, SecCSFlags(rawValue: flags), requirement, &error)
        guard status == errSecSuccess else {
            let detail = error.map { CFErrorCopyDescription($0.takeRetainedValue()) as String } ?? "\(status)"
            throw Failure.invalid(detail)
        }
    }
}
