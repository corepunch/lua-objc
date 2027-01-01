import AVKit
import Photos
import QuickLook
import UIKit
import UniformTypeIdentifiers

private final class PreviewFile {
    let url: URL
    let asset: PHAsset?
    let id: String
    let stillBytes: Int?
    var discardOnRelease = true

    init(_ url: URL, id: String, asset: PHAsset?, stillBytes: Int?) {
        self.url = url
        self.id = id
        self.asset = asset
        self.stillBytes = stillBytes
    }

    deinit {
        if discardOnRelease { try? FileManager.default.removeItem(at: url) }
    }
}

private final class PhotoPreview: QLPreviewController, QLPreviewControllerDataSource {
    let file: PreviewFile

    init(_ file: PreviewFile) {
        self.file = file
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }

    required init?(coder: NSCoder) { fatalError() }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        file.url as NSURL
    }
}

private final class LibraryObserver: NSObject, PHPhotoLibraryChangeObserver {
    private let callback: () -> Void
    private var activeToken: NSObjectProtocol?
    private var registered = false
    private var updateQueued = false

    init(_ callback: @escaping () -> Void) {
        self.callback = callback
        super.init()
        registerIfAuthorized()
        activeToken = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                              object: nil, queue: .main) { [weak self] _ in
            self?.scheduleUpdate()
        }
    }

    func registerIfAuthorized() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if !registered, status == .limited || status == .authorized {
            PHPhotoLibrary.shared().register(self)
            registered = true
        }
    }

    private func scheduleUpdate() {
        guard activeToken != nil, !updateQueued else { return }
        updateQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self, activeToken != nil else { return }
            updateQueued = false
            guard UIApplication.shared.applicationState != .background else { return }
            registerIfAuthorized()
            callback()
        }
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in self?.scheduleUpdate() }
    }

    func cancel() {
        if let activeToken { NotificationCenter.default.removeObserver(activeToken) }
        activeToken = nil
        if registered { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
        registered = false
    }

    deinit { cancel() }
}

@MainActor
@objc(LuaPhotosCore)
public final class PhotosCore: NSObject {
    private var prepared = [String: PreviewFile]()
    private var scanTask: Task<Void, Never>?
    private var backgroundToken: NSObjectProtocol?
    private var previewTask: Task<Void, Never>?
    private let observers = NSHashTable<LibraryObserver>.weakObjects()

    private static let changed = String(localized: "Some files changed or are no longer available. Refresh your selection.")
    public typealias Event = ([String: Any]) -> Void

    // Once per process: a reloaded app may still be showing copies from this run.
    // List before any preparation starts, then delete away from the main thread.
    private static let removeLeftovers: Void = {
        let urls = TemporaryCopies.leftovers(in: FileManager.default.temporaryDirectory)
        if !urls.isEmpty { Task.detached(priority: .utility) { TemporaryCopies.remove(urls) } }
    }()

    public override init() {
        super.init()
        Self.removeLeftovers
    }

    @objc public func status() -> String {
        Self.statusName(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    private static func statusName(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .limited: return "limited"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "restricted"
        }
    }

    @objc public func authorize(_ callback: @escaping (String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
            DispatchQueue.main.async { [weak self] in
                self?.observers.allObjects.forEach { $0.registerIfAuthorized() }
                callback(Self.statusName(status))
            }
        }
    }

    @objc public func manage(_ presenter: UIViewController?) {
        if status() == "limited", let presenter {
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: presenter)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @objc public func observe(_ callback: @escaping () -> Void) -> () -> Void {
        let observer = LibraryObserver(callback)
        observers.add(observer)
        return { observer.cancel() }
    }

    @objc public func scan(_ callback: @escaping Event) -> () -> Void {
        if backgroundToken == nil {
            backgroundToken = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                     object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scanTask?.cancel() }
            }
        }
        // Wait for the previous scan to release its cache before starting a replacement.
        scanTask?.cancel()
        let previous = scanTask
        let task = Task.detached {
            await previous?.value
            guard !Task.isCancelled else { return }
            await Scanner.scan { event in
                if !Task.isCancelled { callback(event) }
            }
        }
        scanTask = task
        return { task.cancel() }
    }

    @objc public func similar(_ ids: [String], callback: @escaping Event) -> () -> Void {
        let task = Task.detached {
            guard !Task.isCancelled else { return }
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            var items = [Media]()
            for index in 0..<assets.count {
                guard !Task.isCancelled else { return }
                let asset = assets.object(at: index)
                if !asset.isHidden { items.append(Media(asset)) }
            }
            let result = await FrameSearch.run(items) { checked, total in
                if !Task.isCancelled { callback(["checked": checked, "total": total]) }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                callback(["checked": result.examined, "total": result.examined,
                          "groups": result.groups.map { $0.map(\.id) }, "skipped": result.skipped, "done": true])
            }
        }
        return { task.cancel() }
    }

    @objc public func locate(_ ids: [String], callback: @escaping Event) -> () -> Void {
        let task = Task.detached {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            var located = [String: Bool]()
            for index in 0..<assets.count {
                guard !Task.isCancelled else { return }
                let asset = assets.object(at: index)
                located[asset.localIdentifier] = await Scanner.isLocal(asset)
            }
            guard !Task.isCancelled else { return }
            let result = located
            await MainActor.run { if !Task.isCancelled { callback(result) } }
        }
        return { task.cancel() }
    }

    /// The space iOS can make available, including what it would purge for an important write.
    @objc public func freeSpace() -> NSNumber? {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map { NSNumber(value: $0) }
    }

    private nonisolated static func asset(_ id: String) -> PHAsset? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
              !asset.isHidden else { return nil }
        return asset
    }

    private nonisolated static func matches(_ asset: PHAsset, expected: [String: Any]?) -> Bool {
        guard let expected else { return true }
        return (expected["id"] as? String).map { $0 == asset.localIdentifier } != false
            && (expected["favorite"] as? Bool).map { $0 == asset.isFavorite } != false
            && expected["modified"] as? Double == asset.modificationDate?.timeIntervalSince1970
    }

    @objc public func supports(_ id: String) -> Bool {
        guard let asset = Self.asset(id) else { return false }
        return Optimizer.supports(asset)
    }

    @objc public func liveDirectory() throws -> String {
        try Optimizer.liveDirectory().path
    }

    @objc public func reviewPath() throws -> String {
        try Optimizer.localDirectory("SimilarShots").appendingPathComponent("review").path
    }

    private nonisolated static func isStillName(_ filename: String) -> Bool {
        let name = filename as NSString
        return name.lastPathComponent == filename && UUID(uuidString: name.deletingPathExtension) != nil
            && !name.pathExtension.isEmpty
            && name.pathExtension.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }

    @objc public func pruneStills(_ keeping: [String]) {
        // Snapshot names before preparation can start. New stills always get
        // fresh UUIDs, so background cleanup cannot race a new conversion.
        guard prepared.isEmpty, let directory = try? Optimizer.liveDirectory(create: false),
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path),
              !names.isEmpty else { return }
        Task.detached(priority: .utility) {
            let keep = Set(keeping)
            for name in names where !keep.contains(name) && Self.isStillName(name) {
                let url = directory.appendingPathComponent(name, isDirectory: false)
                guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
                      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      values.isRegularFile == true, values.isSymbolicLink == false else { continue }
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    @objc public func restoreStill(_ filename: String, id: String, bytes: Int) -> String? {
        guard !id.isEmpty, Self.isStillName(filename),
              let directory = try? Optimizer.liveDirectory(create: false) else { return nil }
        let url = directory.appendingPathComponent(filename, isDirectory: false)
        guard (try? Optimizer.checkStill(url, bytes: bytes)) != nil else { return nil }
        if let file = prepared[url.path] {
            return file.id == id && file.stillBytes == bytes ? url.path : nil
        }
        let file = PreviewFile(url, id: id, asset: nil, stillBytes: bytes)
        file.discardOnRelease = false
        prepared[url.path] = file
        return url.path
    }

    @objc public func prepare(_ id: String, bytes: NSNumber?, preset: Int,
                       expected: [String: Any]?, callback: @escaping Event) -> () -> Void {
        var encoding = false
        let report: Optimizer.Report = { stage in
            guard !Task.isCancelled else { return }
            switch stage {
            case .downloading(let progress):
                if !encoding { callback(["stage": "loading", "progress": progress]) }
            case .encoding:
                encoding = true
                callback(["stage": "encoding"])
            case .exporting(let progress):
                callback(["stage": "encoding", "progress": progress])
            }
        }
        let task = Task.detached { [weak self] in
            do {
                guard !Task.isCancelled else { return }
                guard let asset = Self.asset(id), Self.matches(asset, expected: expected) else {
                    throw Optimizer.Failure.sourceUnavailable
                }
                let url: URL
                if preset == 0 {
                    url = try await Optimizer.prepareStill(asset, report: report)
                } else {
                    guard preset > 0, CompressionPreset.all.indices.contains(preset - 1), Optimizer.supports(asset) else {
                        throw Optimizer.Failure.unsupported
                    }
                    url = try await Optimizer.prepare(asset, originalBytes: bytes?.intValue,
                                                      preset: CompressionPreset.all[preset - 1], report: report)
                }
                let size: Int
                do {
                    guard let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else {
                        throw Optimizer.Failure.unknownSize
                    }
                    size = bytes
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
                // Live batches already carry the source snapshot in their journal.
                let file = PreviewFile(url, id: id, asset: preset == 0 ? nil : asset, stillBytes: preset == 0 ? size : nil)
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    file.discardOnRelease = preset != 0
                    self.prepared[url.path] = file
                    callback(["stage": "done", "progress": 1, "path": url.path, "bytes": size])
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    var event: [String: Any] = ["stage": "error", "error": error.localizedDescription]
                    if error is Optimizer.InsufficientSavings { event["code"] = "insufficientSavings" }
                    callback(event)
                }
            }
        }
        return { task.cancel() }
    }

    @objc public func save(_ entries: [[String: Any]], callback: @escaping ([String]?, String?) -> Void) -> () -> Void {
        let files = entries.map { entry in (entry, (entry["path"] as? String).flatMap { prepared[$0] }) }
        let task = Task.detached {
            do {
                try Task.checkCancellation()
                let originals = entries.compactMap { $0["id"] as? String }
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: originals, options: nil)
                guard assets.count == files.count else { throw Optimizer.Failure.sourceUnavailable }
                var byID = [String: PHAsset](minimumCapacity: assets.count)
                for i in 0..<assets.count {
                    let asset = assets.object(at: i)
                    byID[asset.localIdentifier] = asset
                }
                let pairs = try files.map { entry, file in
                    let expected = entry["item"] as? [String: Any]
                    guard let file, let id = entry["id"] as? String, id == file.id,
                          let asset = byID[id], !asset.isHidden, Self.matches(asset, expected: expected) else {
                        throw Optimizer.Failure.sourceUnavailable
                    }
                    if let source = file.asset {
                        guard asset.modificationDate == source.modificationDate,
                              asset.isFavorite == source.isFavorite else { throw Optimizer.Failure.sourceUnavailable }
                    } else {
                        guard expected?["favorite"] is Bool else { throw Optimizer.Failure.sourceUnavailable }
                    }
                    if let bytes = file.stillBytes {
                        guard Optimizer.isLivePhoto(asset) else { throw Optimizer.Failure.sourceUnavailable }
                        try Optimizer.checkStill(file.url, bytes: bytes)
                    }
                    return (file.url, asset)
                }
                let ids = try await Optimizer.saveCopies(pairs)
                let error = ids == [""] ? Optimizer.Failure.unverifiedSave.localizedDescription : nil
                await MainActor.run { callback(ids, error) }
            } catch {
                await MainActor.run { callback(nil, error.localizedDescription) }
            }
            // Keep each copy alive until PhotoKit's transaction has consumed the file.
            withExtendedLifetime(files) {}
        }
        return { task.cancel() }
    }

    @objc public func available(_ ids: [String], requireStills: Bool) -> Bool {
        Self.visible(ids, requireStills: requireStills)
    }

    private nonisolated static func visible(_ ids: [String], requireStills: Bool) -> Bool {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        return !ids.isEmpty && assets.count == ids.count && (0..<assets.count).allSatisfy {
            let asset = assets.object(at: $0)
            return !asset.isHidden && (!requireStills || (asset.mediaType == .image && !asset.mediaSubtypes.contains(.photoLive)))
        }
    }

    @objc public func delete(_ ids: [String], expected: [String: [String: Any]], copies: [String]?,
                             requireStills: Bool, callback: @escaping (Bool, String?) -> Void) -> () -> Void {
        let active = UIApplication.shared.applicationState == .active
        let task = Task.detached {
            guard !Task.isCancelled else { return }
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            guard active, assets.count > 0, assets.count == ids.count, expected.count == ids.count, (0..<assets.count).allSatisfy({ index in
                let asset = assets.object(at: index)
                return !asset.isHidden && asset.canPerform(.delete)
                    && expected[asset.localIdentifier] != nil
                    && Self.matches(asset, expected: expected[asset.localIdentifier])
            }) else {
                await MainActor.run { callback(false, Self.changed) }
                return
            }
            if let copies {
                guard copies.count == ids.count, Set(copies).isDisjoint(with: ids),
                      Self.visible(copies, requireStills: requireStills) else {
                    await MainActor.run {
                        callback(false, String(localized: "Some copies are no longer available. Originals will remain in your library."))
                    }
                    return
                }
            }
            do {
                try Task.checkCancellation()
                try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets) }
                await MainActor.run { callback(true, nil) }
            } catch {
                let failure = error as NSError
                let cancelled = failure.domain == PHPhotosErrorDomain && failure.code == PHPhotosError.Code.userCancelled.rawValue
                await MainActor.run { callback(false, cancelled ? nil : error.localizedDescription) }
            }
        }
        return { task.cancel() }
    }

    @objc public func discard(_ path: String) {
        prepared.removeValue(forKey: path)?.discardOnRelease = true
    }

    private func presentable(_ presenter: UIViewController) -> Bool {
        presenter.viewIfLoaded?.window != nil && presenter.presentedViewController == nil
            && !presenter.isBeingDismissed && !presenter.isMovingFromParent
            && (presenter.navigationController.map { $0.visibleViewController === presenter } ?? true)
    }

    @objc public func preview(_ path: String, presenter: UIViewController) {
        guard let file = prepared[path], presentable(presenter) else { return }
        previewTask?.cancel()
        presenter.present(PhotoPreview(file), animated: true)
    }

    @objc public func playCopy(_ path: String, presenter: UIViewController) {
        guard let file = prepared[path], presentable(presenter) else { return }
        previewTask?.cancel()
        showPlayer(AVPlayerItem(url: file.url), presenter: presenter, file: file)
    }

    private func showPlayer(_ item: AVPlayerItem, presenter: UIViewController, file: PreviewFile? = nil) {
        let player = AVPlayerViewController()
        player.player = AVPlayer(playerItem: item)
        if let file { objc_setAssociatedObject(player, &playerFileKey, file, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
        presenter.present(player, animated: true) { [weak player] in player?.player?.play() }
    }

    @objc public func play(_ id: String, presenter: UIViewController) {
        previewTask?.cancel()
        previewTask = Task { [weak self, weak presenter] in
            guard let asset = Self.asset(id), asset.mediaType == .video else {
                if let self, let presenter, presentable(presenter) {
                    showError(String(localized: "No Video"), String(localized: "File No Longer Available"), presenter: presenter)
                }
                return
            }
            let manager = PHImageManager.default()
            let stream = AsyncStream<AVPlayerItem> { continuation in
                let options = PHVideoRequestOptions()
                options.isNetworkAccessAllowed = true
                let request = manager.requestPlayerItem(forVideo: asset, options: options) { item, info in
                    if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                    if let item { continuation.yield(item) }
                    continuation.finish()
                }
                continuation.onTermination = { if case .cancelled = $0 { manager.cancelImageRequest(request) } }
            }
            var iterator = stream.makeAsyncIterator()
            let item = await iterator.next()
            guard !Task.isCancelled, let self, let presenter, presentable(presenter) else { return }
            if let item { showPlayer(item, presenter: presenter) }
            else {
                showError(String(localized: "No Video"), String(localized: "Couldn’t load the video. Check your internet connection."),
                          presenter: presenter)
            }
        }
    }

    private func showError(_ title: String, _ detail: String, presenter: UIViewController) {
        let alert = UIAlertController(title: title, message: detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Got it"), style: .default))
        presenter.present(alert, animated: true)
    }

    @objc public func close() {
        if let backgroundToken { NotificationCenter.default.removeObserver(backgroundToken) }
        backgroundToken = nil
        scanTask?.cancel()
        previewTask?.cancel()
        prepared.removeAll()
    }
}

private var playerFileKey: UInt8 = 0
