import AppKit
import CoreServices
import ServiceManagement
import XCTest
@testable import SnipSnapSend

final class LoginItemTests: XCTestCase {
    func testLoginLaunchRequiresAnOpenEventWithTheLoginMarker() async {
        await MainActor.run {
            func event(_ id: AEEventID, marker: OSType? = nil) -> NSAppleEventDescriptor {
                let result = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: id,
                    targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                    transactionID: AETransactionID(kAnyTransactionID))
                if let marker {
                    result.setParam(NSAppleEventDescriptor(enumCode: marker), forKeyword: keyAEPropData)
                }
                return result
            }
            XCTAssertFalse(LoginItem.wasLaunchedAtLogin(nil))
            XCTAssertFalse(LoginItem.wasLaunchedAtLogin(event(kAEOpenApplication)))
            XCTAssertFalse(LoginItem.wasLaunchedAtLogin(event(kAEOpenApplication, marker: keyAELaunchedAsServiceItem)))
            XCTAssertFalse(LoginItem.wasLaunchedAtLogin(event(kAEReopenApplication, marker: keyAELaunchedAsLogInItem)))
            XCTAssertTrue(LoginItem.wasLaunchedAtLogin(event(kAEOpenApplication, marker: keyAELaunchedAsLogInItem)))
        }
    }

    func testStartupOnlyReadsStatusAndChangesAreIdempotent() async {
        await MainActor.run {
            let service = FakeLoginService()
            let item = LoginItem(service: service)
            XCTAssertFalse(item.isRegistered)
            XCTAssertTrue(service.changes.isEmpty)
            item.setEnabled(true)
            item.setEnabled(true)
            XCTAssertTrue(item.isEnabled)
            XCTAssertNil(item.message)
            item.setEnabled(false)
            item.setEnabled(false)
            XCTAssertFalse(item.isEnabled)
            XCTAssertEqual(service.changes, [true, false])
        }
    }

    func testPendingApprovalCanBeCancelledOrGrantedInSystemSettings() async {
        await MainActor.run {
            let service = FakeLoginService()
            service.registrationResult = .requiresApproval
            let item = LoginItem(service: service)
            item.setEnabled(true)
            XCTAssertTrue(item.isRegistered)
            XCTAssertFalse(item.isEnabled)
            XCTAssertTrue(item.requiresApproval)
            XCTAssertNotNil(item.message)
            item.setEnabled(false)
            XCTAssertFalse(item.isRegistered)
            item.setEnabled(true)
            item.openLoginItems()
            XCTAssertTrue(service.openedSettings)
            service.status = .enabled
            item.refresh()
            XCTAssertTrue(item.isEnabled)
            XCTAssertNil(item.message)
            service.status = .notRegistered
            item.refresh()
            XCTAssertFalse(item.isRegistered)
            XCTAssertEqual(service.changes, [true, false, true])
        }
    }

    func testFailedChangeKeepsSystemStateAndRetryClearsError() async {
        await MainActor.run {
            let service = FakeLoginService()
            let item = LoginItem(service: service)
            service.shouldFail = true
            item.setEnabled(true)
            XCTAssertFalse(item.isRegistered)
            XCTAssertNotNil(item.error)
            service.shouldFail = false
            item.setEnabled(true)
            XCTAssertTrue(item.isEnabled)
            XCTAssertNil(item.error)
            service.shouldFail = true
            item.setEnabled(false)
            XCTAssertTrue(item.isEnabled)
            XCTAssertNotNil(item.error)
        }
    }

    func testPreviewIsAlwaysOff() async {
        await MainActor.run {
            let sample = LoginItem.preview
            sample.setEnabled(true)
            sample.refresh()
            XCTAssertFalse(sample.isRegistered)
            XCTAssertNil(sample.message)
        }
    }
}

@MainActor
private final class FakeLoginService: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var registrationResult: SMAppService.Status = .enabled
    var shouldFail = false
    var changes = [Bool]()
    var openedSettings = false

    func register() throws { try change(true) }
    func unregister() throws { try change(false) }
    func openLoginItems() { openedSettings = true }

    private func change(_ enabled: Bool) throws {
        changes.append(enabled)
        if shouldFail { throw CocoaError(.fileWriteNoPermission) }
        status = enabled ? registrationResult : .notRegistered
    }
}
