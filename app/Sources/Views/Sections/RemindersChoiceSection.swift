import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Settings, Reminders, on an iPhone or an iPad (`Reminders`): the switch
/// for this device, what it does underneath, and when the system's
/// settings forbid notifications, a word saying so and the way there. The
/// television takes no notifications and has no such page.
struct RemindersChoiceSection: View {
    private let reminders = Reminders.shared
    #if os(iOS)
    private let registration = PushRegistration.shared
    #endif

    var body: some View {
        List {
            #if os(iOS)
            Section {
                Toggle("settings.remindersSwitch", isOn: Binding(get: { reminders.enabled }, set: set))
                    // The system's green, as Usage Data's switch.
                    .tint(.green)
                    .accessibilityIdentifier("settings.remindersSwitch")
            } footer: {
                Text("settings.remindersNote")
            }
            if reminders.enabled, registration.authorization == .denied {
                Section {
                    Button("settings.openSystemSettings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .accessibilityIdentifier("settings.remindersOpenSystem")
                } footer: {
                    Text("settings.remindersDenied")
                }
            }
            #endif
        }
    }

    #if os(iOS)
    private func set(_ on: Bool) {
        reminders.setEnabled(on)
        if on { registration.ask() }
    }
    #endif
}
