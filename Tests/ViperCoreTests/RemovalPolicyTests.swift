import XCTest
@testable import ViperCore

final class RemovalPolicyTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/viper-test")

    func testSystemPathsAndHomeRootAreProtected() {
        for path in ["/", "/System/Library/file", "/usr/local/bin/tool", "/Library/Application Support/shared", "/Users/viper-test", "/Users/someone-else/file"] {
            guard case .protected = RemovalPolicy.assess(URL(fileURLWithPath: path), home: home) else {
                return XCTFail("Must protect \(path)")
            }
        }
    }

    func testPersonalDataAlwaysRequiresReview() {
        guard case .reviewRequired = RemovalPolicy.assess(home.appendingPathComponent("Documents/report.pdf"), home: home) else {
            return XCTFail("Personal data must require review")
        }
    }

    func testSharedSettingsAndCredentialsAreProtected() {
        for suffix in ["Library/Preferences/app.plist", ".ssh/id_ed25519", ".aws/credentials", ".config/tool/settings"] {
            guard case .protected = RemovalPolicy.assess(home.appendingPathComponent(suffix), home: home) else {
                return XCTFail("Sensitive data must be protected")
            }
        }
    }

    func testPathPrefixDoesNotAcceptOtherUser() {
        guard case .protected = RemovalPolicy.assess(URL(fileURLWithPath: "/Users/viper-test-other/Downloads/file"), home: home) else {
            return XCTFail("Path containment must use component boundaries")
        }
    }

    func testSymlinkEscapeIsProtected() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("ViperPolicy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let link = temporary.appendingPathComponent("system-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/System"))
        guard case .protected = RemovalPolicy.assess(link.appendingPathComponent("Library"), home: temporary) else {
            return XCTFail("Symlinks must not bypass protection")
        }
    }

    func testAdditionalCredentialAndTrashLocationsAreProtected() {
        for suffix in [".kube/config", ".docker/config.json", ".netrc", ".npmrc", ".zsh_history", ".Trash/deleted.txt"] {
            guard case .protected = RemovalPolicy.assess(home.appendingPathComponent(suffix), home: home) else {
                return XCTFail("Expected \(suffix) to be protected")
            }
        }
        guard case .reviewRequired = RemovalPolicy.assess(home.appendingPathComponent(".netrc_backup"), home: home) else {
            return XCTFail("Exact component boundaries must not over-block non-sensitive names")
        }
    }

    func testPhotosLibraryInternalsAreProtected() {
        for suffix in [
            "Pictures/Photos Library.photoslibrary",
            "Pictures/Photos Library.photoslibrary/originals/photo.jpg",
            "Documents/Backup.photoslibrary/database/db"
        ] {
            guard case .protected = RemovalPolicy.assess(home.appendingPathComponent(suffix), home: home) else {
                return XCTFail("Expected \(suffix) to be protected")
            }
        }
        guard case .reviewRequired = RemovalPolicy.assess(home.appendingPathComponent("Documents/Photos.photoslibrary.zip"), home: home) else {
            return XCTFail("Archive outside a Photos library should still only require review")
        }
    }

    func testCaseInsensitiveAPFSPathsAreProtected() {
        for suffix in [
            "library/Preferences/app.plist",
            ".SSH/id_ed25519",
            ".Kube/config",
            ".TRASH/item",
            "Pictures/Family.PhotosLibrary/originals/1.jpg"
        ] {
            guard case .protected = RemovalPolicy.assess(home.appendingPathComponent(suffix), home: home) else {
                return XCTFail("Expected case-variant \(suffix) to be protected")
            }
        }
    }
}
