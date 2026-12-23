import AppKit
import Combine
import CoreServices
import ServiceManagement

@MainActor
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
    func openLoginItems()
}

extension SMAppService: LoginItemService {
    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
}

@MainActor
final class LoginItem: ObservableObject {
    private let service: (any LoginItemService)?
    @Published private(set) var status: SMAppService.Status
    @Published private(set) var error: String?

    convenience init() { self.init(service: SMAppService.mainApp) }

    // Sample screenshots must never read or modify the Mac's login settings.
    static var preview: LoginItem { LoginItem(service: nil) }

    init(service: (any LoginItemService)?) {
        self.service = service
        status = service?.status ?? .notRegistered
    }

    var isEnabled: Bool { status == .enabled }
    var requiresApproval: Bool { status == .requiresApproval }

    // Bind the switch to registration so a pending request can be cancelled.
    var isRegistered: Bool { isEnabled || requiresApproval }

    var message: String? {
        if let error { return error }
        if requiresApproval { return "Allow Snip Snap Send in Login Items to start at login." }
        if status == .notFound { return "Move Snip Snap Send to Applications and reopen it." }
        return nil
    }

    func refresh() {
        guard let current = service?.status, current != status else { return }
        status = current
        error = nil
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        guard let service, enabled != isRegistered else { return }
        error = nil
        do {
            if enabled { try service.register() }
            else { try service.unregister() }
        } catch {
            self.error = "Couldn’t change the login setting. \(error.localizedDescription)"
        }
        // System Settings can independently change or withhold approval.
        status = service.status
    }

    func openLoginItems() { service?.openLoginItems() }

    // Inspect the current event synchronously in applicationDidFinishLaunching.
    // Registration alone tells us nothing about how this instance was opened.
    static func wasLaunchedAtLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == kCoreEventClass, event.eventID == kAEOpenApplication else {
            return false
        }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
