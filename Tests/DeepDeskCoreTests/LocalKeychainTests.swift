import Security
import XCTest
@testable import DeepDeskCore

final class LocalKeychainTests: XCTestCase {
    func testReadDistinguishesMissingLockedAndMalformed() throws {
        let missing = LocalKeychain { _ in (errSecItemNotFound, nil) }
        XCTAssertNil(try missing.read())
        XCTAssertNoThrow(try missing.remove())
        let locked = LocalKeychain { _ in (errSecInteractionNotAllowed, nil) }
        XCTAssertThrowsError(try locked.read()) {
            XCTAssertEqual($0 as? LocalKeychainError, .system(errSecInteractionNotAllowed))
        }
        XCTAssertThrowsError(try locked.remove())
        let malformed = LocalKeychain { _ in (errSecSuccess, Data([0xff])) }
        XCTAssertThrowsError(try malformed.read()) {
            XCTAssertEqual($0 as? LocalKeychainError, .invalidData)
        }
    }

    func testReadUsesSingleScopedLookup() throws {
        let keychain = LocalKeychain { operation in
            guard case .read(let query) = operation else { return (errSecParam, nil) }
            XCTAssertEqual(query[kSecAttrService as String] as? String, "com.okicando.DeepDesk")
            XCTAssertEqual(query[kSecMatchLimit as String] as? String, kSecMatchLimitOne as String)
            XCTAssertEqual(query[kSecReturnData as String] as? Bool, true)
            return (errSecSuccess, Data("fixture".utf8))
        }
        XCTAssertEqual(try keychain.read(), "fixture")
    }

    func testSaveUpdatesOrAddsOnlyWhenMissing() throws {
        let keychain = LocalKeychain { operation in
            switch operation {
            case .update(let query, let attributes):
                XCTAssertNil(query[kSecValueData as String])
                XCTAssertEqual(attributes[kSecValueData as String] as? Data, Data("fixture".utf8))
                return (errSecItemNotFound, nil)
            case .add(let attributes):
                XCTAssertEqual(attributes[kSecAttrService as String] as? String, "com.okicando.DeepDesk")
                XCTAssertEqual(attributes[kSecValueData as String] as? Data, Data("fixture".utf8))
                #if os(iOS)
                XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String,
                               kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
                #endif
                return (errSecSuccess, nil)
            default:
                XCTFail("Saving a key must not read or delete an existing item")
                return (errSecParam, nil)
            }
        }
        try keychain.save("  fixture\n")
    }

    func testFailedUpdateDoesNotDeleteOrReplaceKey() {
        let keychain = LocalKeychain { operation in
            if case .update = operation { return (errSecAuthFailed, nil) }
            XCTFail("An authorization failure must stop the update")
            return (errSecParam, nil)
        }
        XCTAssertThrowsError(try keychain.save("fixture")) {
            XCTAssertEqual($0 as? LocalKeychainError, .system(errSecAuthFailed))
        }
    }

    func testInvalidInputNeverTouchesKeychain() {
        let keychain = LocalKeychain { _ in
            XCTFail("Invalid input reached Keychain")
            return (errSecParam, nil)
        }
        for invalid in ["  ", "two words", "first\r\nsecond", "test\u{0}"] {
            XCTAssertThrowsError(try keychain.save(invalid)) {
                XCTAssertEqual($0 as? LocalKeychainError, .invalidKey)
            }
        }
    }
}
