import Observation
import ServiceManagement

/// Whether macOS opens the app at login. The system owns this setting, and it can also be
/// changed in System Settings, so it is read back instead of being stored.
@Observable
final class LoginItem {
    private(set) var isOn = false

    func refresh() { isOn = SMAppService.mainApp.status == .enabled }

    func set(_ on: Bool) throws {
        defer { refresh() }
        if on {
            // Switched off in System Settings: only the user can allow it again there.
            if SMAppService.mainApp.status == .requiresApproval {
                return SMAppService.openSystemSettingsLoginItems()
            }
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
