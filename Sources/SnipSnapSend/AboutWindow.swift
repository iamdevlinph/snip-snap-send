import AppKit
import Combine
import Sparkle
import SwiftUI

enum AboutInfo {
    static let name = "Snip Snap Send"
    static let updateTitle = "Check for Updates…"
    static let website = URL(string: "https://projects.devlin.ph/apps/snip-snap-send")!
    static let repository = URL(string: "https://github.com/iamdevlinph/snip-snap-send")!
    static let author = URL(string: "https://github.com/iamdevlinph")!

    static func versionLabel(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        guard let version = info?["CFBundleShortVersionString"] as? String,
              !version.isEmpty else { return "Development build" }
        return "Version \(version)"
    }
}

@MainActor
struct AboutView: View {
    let updater: SPUStandardUpdaterController?
    @State private var canCheckForUpdates = false

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 5) {
                Image(nsImage: SnipSnapSendApp.icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 88, height: 88)
                    .accessibilityHidden(true)
                Text(AboutInfo.name).font(.title.bold())
                Text(AboutInfo.versionLabel()).foregroundStyle(.secondary)
                if let updater {
                    Button(AboutInfo.updateTitle) {
                        guard updater.updater.canCheckForUpdates else { return }
                        updater.checkForUpdates(nil)
                    }
                    .disabled(!canCheckForUpdates)
                    .onReceive(updater.updater.publisher(for: \.canCheckForUpdates)) {
                        canCheckForUpdates = $0
                    }
                    .padding(.top, 5)
                }
            }
            Link("@iamdevlinph", destination: AboutInfo.author)
                .help("View @iamdevlinph on GitHub")
            Divider()
            HStack(spacing: 24) {
                externalLink("Project Website", to: AboutInfo.website)
                externalLink("GitHub Repository", to: AboutInfo.repository)
            }
        }
        .padding(24)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func externalLink(_ title: String, to url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "arrow.up.right").accessibilityHidden(true)
            }
        }
        .help(url.absoluteString)
    }
}

@MainActor
final class AboutWindow: NSWindow {
    static func make(updater: SPUStandardUpdaterController?) -> AboutWindow {
        let view = NSHostingView(rootView: AboutView(updater: updater))
        let window = AboutWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = view
        window.title = "About \(AboutInfo.name)"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.moveToActiveSpace]
        window.center()
        return window
    }

    func show() {
        NSApp.unhide(nil)
        makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
