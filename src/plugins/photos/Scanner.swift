import AVFoundation
import Photos

extension Media {
    init(_ asset: PHAsset) {
        self.init(id: asset.localIdentifier, date: asset.creationDate, favorite: asset.isFavorite,
                  video: asset.mediaType == .video, screenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                  live: asset.mediaSubtypes.contains(.photoLive), width: asset.pixelWidth, height: asset.pixelHeight,
                  duration: asset.duration, screenRecording: asset.mediaSubtypes.contains(.videoScreenRecording),
                  slowMotion: asset.mediaSubtypes.contains(.videoHighFrameRate), panorama: asset.mediaSubtypes.contains(.photoPanorama), modified: asset.modificationDate)
        canDelete = asset.canPerform(.delete)
        if #available(iOS 26, *) { added = asset.addedDate }
    }
    var asset: PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }
}

enum Scanner {
    private struct Entry: Codable {
        let version: Date?
        let size: Int
    }

    private static let cacheURL = URL.cachesDirectory.appending(path: "measurements-v1.plist")

    private struct Summary {
        var count = 0
        var bytes = 0
        mutating func add(_ size: Int) { count += 1; bytes += size }
        var fields: [String: Int] { ["count": count, "bytes": bytes] }
    }

    static func scan(publish: @escaping @MainActor ([String: Any]) -> Void) async {
        let fetch = PHFetchOptions()
        fetch.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                      PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let assets = PHAsset.fetchAssets(with: fetch)
        var cache = (try? PropertyListDecoder().decode([String: Entry].self, from: Data(contentsOf: cacheURL))) ?? [:]
        let previousCount = cache.count
        let total = assets.count
        var items = [Media]()
        var pending = [Int]()
        var photos = Summary()
        var videos = Summary()
        var lastCacheUpdate = ContinuousClock.now
        items.reserveCapacity(total)
        for index in 0..<total {
            if Task.isCancelled { return }
            let asset = assets.object(at: index)
            var item = Media(asset)
            if let entry = cache[item.id], let date = asset.modificationDate, entry.version == date {
                item.bytes = entry.size
                if item.video { videos.add(entry.size) } else { photos.add(entry.size) }
            } else {
                cache[item.id] = nil
                pending.append(index)
            }
            items.append(item)
            if index.isMultiple(of: 32), ContinuousClock.now - lastCacheUpdate > .milliseconds(300) {
                await publish(["cached": photos.count + videos.count, "total": total,
                               "photos": photos.fields, "videos": videos.fields])
                lastCacheUpdate = .now
            }
        }
        let visible = Set(items.map(\.id))
        cache = cache.filter { visible.contains($0.key) }
        pending.sort {
            let a = items[$0], b = items[$1]
            return a.video != b.video ? a.video : a.priority > b.priority
        }
        var checked = total - pending.count
        var lastUpdate = ContinuousClock.now
        var lastSave = ContinuousClock.now
        var dirty = cache.count != previousCount
        func saveCache() {
            if dirty, let data = try? PropertyListEncoder().encode(cache) {
                try? data.write(to: cacheURL, options: [.atomic, .completeFileProtection])
                dirty = false
            }
            lastSave = .now
        }
        if pending.isEmpty { saveCache() }
        guard !Task.isCancelled else { return }
        await publish(["items": items.map(\.fields), "checked": checked, "total": total,
                       "reset": true, "done": pending.isEmpty])

        // Once the initial metadata is published, append only newly measured records.
        var changed = [[String: Any]]()
        for index in pending {
            guard !Task.isCancelled else { return }
            let asset = assets.object(at: index)
            if let bytes = await size(of: asset), bytes > 0 {
                items[index].bytes = bytes
                changed.append(items[index].fields)
                cache[asset.localIdentifier] = Entry(version: asset.modificationDate, size: bytes)
                dirty = true
            }
            checked += 1
            guard !Task.isCancelled else { return }
            if ContinuousClock.now - lastSave > .seconds(20) || checked == total { saveCache() }
            if checked == total || checked == 1 || changed.count >= 256 || ContinuousClock.now - lastUpdate > .milliseconds(800) {
                await publish(["items": changed, "checked": checked, "total": total, "done": checked == total])
                changed.removeAll(keepingCapacity: true)
                lastUpdate = .now
            }
        }
    }

    private static func originals(of asset: PHAsset) -> [PHAssetResource] {
        PHAssetResource.assetResources(for: asset).filter {
            [.photo, .video, .pairedVideo, .alternatePhoto, .audio].contains($0.type)
        }
    }

    /// Whether the whole original is stored on this device, or nil if PhotoKit can't tell.
    static func isLocal(_ asset: PHAsset) async -> Bool? {
        let resources = originals(of: asset)
        guard !resources.isEmpty else { return nil }
        for resource in resources {
            guard let local = await isLocal(resource) else { return nil }
            if !local { return false }
        }
        return true
    }

    // Stop at the first chunk. Reading the file to its end would only repeat its size.
    private static func isLocal(_ resource: PHAssetResource) async -> Bool? {
        let manager = PHAssetResourceManager.default()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        let id = manager.requestData(for: resource, options: options) { _ in
            continuation.yield(true)
            continuation.finish()
        } completionHandler: { error in
            if let error = error as? PHPhotosError, error.code == .networkAccessRequired { continuation.yield(false) }
            continuation.finish()
        }
        var iterator = stream.makeAsyncIterator()
        let local = await iterator.next()
        manager.cancelDataRequest(id)
        return local
    }

    private static func size(of asset: PHAsset) async -> Int? {
        let resources = originals(of: asset)
        guard !resources.isEmpty else { return nil }
        var bytes = 0
        for resource in resources {
            if Task.isCancelled { return nil }
            if #available(iOS 27, *), let count = resource.dataSize {
                bytes += count
            } else if resource.type == .video, let count = await videoSize(asset) {
                bytes += count
            } else if let count = await read(resource) {
                bytes += count
            } else {
                return nil
            }
        }
        return bytes
    }

    private static func videoSize(_ asset: PHAsset) async -> Int? {
        let manager = PHImageManager.default()
        let stream = AsyncStream<Int> { continuation in
            let options = PHVideoRequestOptions()
            options.version = .original
            options.isNetworkAccessAllowed = false
            let id = manager.requestAVAsset(forVideo: asset, options: options) { value, _, _ in
                if let url = (value as? AVURLAsset)?.url,
                   let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    continuation.yield(size)
                }
                continuation.finish()
            }
            continuation.onTermination = { if case .cancelled = $0 { manager.cancelImageRequest(id) } }
        }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next()
    }

    static func read(_ resource: PHAssetResource) async -> Int? {
        let stream = AsyncStream<Int> { continuation in
            let state = Accumulator()
            let manager = PHAssetResourceManager.default()
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = false
            let id = manager.requestData(for: resource, options: options) { chunk in
                state.size += chunk.count
            } completionHandler: { error in
                if error == nil { continuation.yield(state.size) }
                continuation.finish()
            }
            continuation.onTermination = { if case .cancelled = $0 { manager.cancelDataRequest(id) } }
        }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next()
    }

    private final class Accumulator { var size = 0 }
}
