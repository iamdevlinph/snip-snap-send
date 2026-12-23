import AppKit
import Sparkle
import SwiftUI
import XCTest
@testable import SnipSnapSend

final class AboutInfoTests: XCTestCase {
    func testAboutReusesTheUpdaterAndOnlyReservesButtonSpaceWhenConfigured() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            // Keep Sparkle stopped so the test cannot contact the update feed.
            let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil,
                                                           userDriverDelegate: nil)
            let local = AboutWindow.make(updater: nil)
            let installed = AboutWindow.make(updater: controller)
            defer {
                local.close()
                installed.close()
            }
            let hosted = try XCTUnwrap(installed.contentView as? NSHostingView<AboutView>)
            XCTAssertTrue(hosted.rootView.updater === controller)
            XCTAssertGreaterThan(installed.frame.height, local.frame.height)
            XCTAssertEqual(installed.frame.width, local.frame.width)
        }
    }

    func testUsesTheInstalledMarketingVersion() {
        XCTAssertEqual(AboutInfo.versionLabel(["CFBundleShortVersionString": "1.2.3",
                                               "CFBundleVersion": "42"]), "Version 1.2.3")
        XCTAssertEqual(AboutInfo.versionLabel(nil), "Development build")
        XCTAssertEqual(AboutInfo.versionLabel(["CFBundleShortVersionString": ""]), "Development build")
    }

    func testProjectAndAuthorLinks() {
        XCTAssertEqual(AboutInfo.website.absoluteString, "https://projects.devlin.ph/apps/snip-snap-send")
        XCTAssertEqual(AboutInfo.repository.absoluteString, "https://github.com/iamdevlinph/snip-snap-send")
        XCTAssertEqual(AboutInfo.author.absoluteString, "https://github.com/iamdevlinph")
    }
}
