import Foundation

struct Media {
    let id: String
    let date: Date?
    let favorite: Bool
    let video: Bool
    let screenshot: Bool
    let live: Bool
    let width: Int
    let height: Int
    let duration: Double
    var screenRecording = false
    var slowMotion = false
    var panorama = false
    var bytes: Int?
    var modified: Date?
    var added: Date?

    var is4K: Bool { video && max(width, height) >= 3840 && min(width, height) >= 2160 }
    var priority: Double { Double(width * height) * (video ? max(1, duration) : 1) }
    var canDelete = false

    var fields: [String: Any] {
        var fields: [String: Any] = [
            "id": id, "favorite": favorite, "video": video, "screenshot": screenshot,
            "live": live, "width": width, "height": height, "duration": duration,
            "screenRecording": screenRecording, "slowMotion": slowMotion, "panorama": panorama,
            "is4K": is4K, "priority": priority, "canDelete": canDelete
        ]
        fields["date"] = date?.timeIntervalSince1970
        fields["modified"] = modified?.timeIntervalSince1970
        fields["added"] = added?.timeIntervalSince1970
        fields["bytes"] = bytes
        return fields
    }
}

/// Only nearby photos are candidates. A time match alone never forms a result.
enum FrameSeries {
    static let interval: TimeInterval = 15
    static func candidates(_ items: [Media]) -> [[Media]] {
        var seen = Set<String>()
        let photos = items.filter {
            !$0.video && !$0.screenshot && $0.date != nil && seen.insert($0.id).inserted
        }.sorted { ($0.date ?? .distantFuture, $0.id) < ($1.date ?? .distantFuture, $1.id) }
        var windows = [[Media]]()
        var window = [Media]()
        for item in photos {
            guard let date = item.date else { continue }
            if let last = window.last?.date, date.timeIntervalSince(last) > interval {
                if window.count > 1 { windows.append(window) }
                window.removeAll(keepingCapacity: true)
            }
            window.append(item)
        }
        if window.count > 1 { windows.append(window) }
        return windows
    }

    /// Assign each frame to the latest matching group anchor. Comparing to the anchor
    /// keeps gradual changes from chaining unrelated scenes into one group.
    static func groups<Feature>(_ frames: [(Media, Feature)], match: (Feature, Feature) -> Bool) -> [[Media]] {
        var groups = [(date: Date, anchor: Feature, items: [Media])]()
        for (item, feature) in frames {
            guard let date = item.date else { continue }
            var destination: Int?
            for index in groups.indices.reversed() {
                // Anchors are chronological, so all earlier groups have expired too.
                if date.timeIntervalSince(groups[index].date) > interval { break }
                if match(groups[index].anchor, feature) {
                    destination = index
                    break
                }
            }
            if let destination {
                groups[destination].items.append(item)
            } else {
                groups.append((date, feature, [item]))
            }
        }
        return groups.compactMap { $0.items.count > 1 ? $0.items : nil }
    }

    static func removing(_ ids: Set<String>, from groups: [[Media]]) -> [[Media]] {
        groups.compactMap { group in
            let remaining = group.filter { !ids.contains($0.id) }
            return remaining.count > 1 ? remaining : nil
        }
    }
}
