import Foundation

/// Decides whether a GATT service restored by iOS still matches this build.
/// Pure: PeripheralManager translates the CoreBluetooth flags.
enum CompanionServicePolicy {

    struct Access {
        let notifyEncrypted: Bool
        /// False when iOS restored the characteristic without any permission.
        let permissionsKnown: Bool
        let readEncrypted: Bool
        let writeEncrypted: Bool
    }

    /// False for services published by earlier builds: without B7, or with B2-B4
    /// open to unencrypted links. Those must be removed and created again.
    static func isCurrent(status: Access?, quickReply: Access?, callState: Access?, hasTools: Bool) -> Bool {
        guard hasTools, let status, let quickReply, let callState else { return false }
        for readable in [status, callState] {
            guard readable.notifyEncrypted, readable.readEncrypted || !readable.permissionsKnown else { return false }
        }
        return quickReply.writeEncrypted || !quickReply.permissionsKnown
    }
}

/// Tracks whether the companion service is in the GATT database. iOS clears the
/// database in every state below poweredOff (resetting, unauthorized...), so any
/// state other than poweredOn means it has to be published again.
struct ServicePublication {
    private var isPublished = false

    /// iOS handed back a valid service, which is already in the database.
    mutating func serviceRestored() { isPublished = true }

    /// Returns true when the service must be published now.
    mutating func bluetoothChanged(poweredOn: Bool) -> Bool {
        let publish = poweredOn && !isPublished
        isPublished = poweredOn
        return publish
    }
}
