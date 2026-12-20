import Foundation
import ServiceManagement

/// Open at login, through SMAppService. The system owns the setting (the user can also change
/// it in System Settings › General › Login Items), so it is read fresh rather than stored.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns the error message if the change failed.
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
