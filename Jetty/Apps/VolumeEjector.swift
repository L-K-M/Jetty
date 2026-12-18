import Foundation

/// Ejects volumes dropped on a Trash tile (`TrashDrop`). macOS only: it reads volume
/// properties and unmounts through `FileManager`, which needs no permission for
/// volumes the user mounted.
enum VolumeEjector {

    /// What a dropped URL is, from its volume properties. Anything that isn't the
    /// root of a mounted volume (or can't be read) is an ordinary item.
    static func kind(of url: URL) -> TrashDrop.Kind {
        let keys: Set<URLResourceKey> = [.isVolumeKey, .volumeIsRootFileSystemKey,
                                         .volumeIsEjectableKey, .volumeIsRemovableKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isVolume == true else {
            return .item
        }
        if values.volumeIsRootFileSystem == true { return .startupVolume }
        return .volume(ejectsDisk: values.volumeIsEjectable == true || values.volumeIsRemovable == true)
    }

    /// Ejects `ejection` without blocking the caller. `completion` runs on the main
    /// queue with nil on success, or the error macOS gives (e.g. the volume is in
    /// use, naming the app that holds it).
    static func eject(_ ejection: TrashDrop.Ejection, completion: @escaping (Error?) -> Void) {
        let options: FileManager.UnmountOptions = ejection.ejectsDisk ? [.allPartitionsAndEjectDisk] : []
        FileManager.default.unmountVolume(at: ejection.url, options: options) { error in
            DispatchQueue.main.async { completion(error) }
        }
    }
}
