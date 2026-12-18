import Foundation

/// What a drop on a Trash tile does with each dropped item. As in the macOS Dock, a
/// mounted volume is ejected instead of trashed, and the startup volume is left
/// alone. Pure: the caller says what each URL is (`VolumeEjector.kind(of:)` on macOS).
enum TrashDrop {

    /// What a dropped URL is, as far as the Trash is concerned.
    enum Kind: Equatable {
        /// A file or folder: it goes to the Trash.
        case item
        /// The root of a mounted volume other than the startup volume. `ejectsDisk`:
        /// the disk goes with it (a USB stick, an SD card, a disc, a disk image);
        /// otherwise only this volume is unmounted (a network share, one partition
        /// of a fixed disk), so other volumes on the disk stay mounted.
        case volume(ejectsDisk: Bool)
        /// The startup volume: never ejected, never trashed.
        case startupVolume
    }

    struct Ejection: Equatable {
        let url: URL
        let ejectsDisk: Bool
    }

    struct Plan: Equatable {
        var trash: [URL] = []
        var eject: [Ejection] = []
        /// Whether the drop held something the Trash can't take (the startup volume).
        var refused = false
    }

    static func plan(for urls: [URL], kind: (URL) -> Kind) -> Plan {
        var plan = Plan()
        for url in urls {
            switch kind(url) {
            case .item:
                plan.trash.append(url)
            case .volume(let ejectsDisk):
                plan.eject.append(Ejection(url: url, ejectsDisk: ejectsDisk))
            case .startupVolume:
                plan.refused = true
            }
        }
        return plan
    }
}
