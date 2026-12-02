import AppKit

@main struct LaunchChecks {
    static func event(reason: AEKeyword? = nil) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let reason { event.setParam(NSAppleEventDescriptor(enumCode: reason), forKeyword: keyAEPropData) }
        return event
    }
    static func main() {
        precondition(LaunchBehavior.shouldShowMainWindow(event: nil, arguments: []))
        precondition(LaunchBehavior.shouldShowMainWindow(event: event(), arguments: []))
        precondition(!LaunchBehavior.shouldShowMainWindow(event: event(reason: keyAELaunchedAsLogInItem), arguments: []))
        precondition(!LaunchBehavior.shouldShowMainWindow(event: event(reason: keyAELaunchedAsServiceItem), arguments: []))
        precondition(!LaunchBehavior.shouldShowMainWindow(event: nil, arguments: ["--background"]))
        print("Launch checks passed: manual opens, login/service/background launches do not open the app.")
    }
}
