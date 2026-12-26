import Foundation

struct SubtitleCue: Identifiable, Hashable {
    let id = UUID()
    let start: Double
    let end: Double
    let text: String
}

enum SubtitleParser {
    static func parse(_ raw: String, shift: Double = 0) -> [SubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []
        cues.reserveCapacity(blocks.count)

        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            if lines[0].uppercased().hasPrefix("WEBVTT") || lines[0].uppercased().hasPrefix("NOTE") {
                continue
            }

            guard let timeIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeIdx].components(separatedBy: "-->")
            guard parts.count >= 2 else { continue }

            let startRaw = parts[0].trimmingCharacters(in: .whitespaces)
            let endRaw = parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""
            guard let start = parseTime(startRaw), let end = parseTime(endRaw), end > start else { continue }

            let textLines = lines[(timeIdx + 1)...].joined(separator: "\n")
            let cleaned = stripTags(textLines).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            cues.append(SubtitleCue(start: max(0, start + shift), end: max(0, end + shift), text: cleaned))
        }

        return cues.sorted { $0.start < $1.start }
    }

    static func activeCue(in cues: [SubtitleCue], at time: Double) -> String? {
        guard !cues.isEmpty else { return nil }
        var low = 0
        var high = cues.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let cue = cues[mid]
            if time < cue.start {
                high = mid - 1
            } else if time > cue.end {
                low = mid + 1
            } else {
                return cue.text
            }
        }
        return nil
    }

    private static func parseTime(_ raw: String) -> Double? {
        let fixed = raw.replacingOccurrences(of: ",", with: ".")
        let segs = fixed.components(separatedBy: ":")
        if segs.count == 3,
           let h = Double(segs[0]),
           let m = Double(segs[1]),
           let s = Double(segs[2]) {
            return h * 3600 + m * 60 + s
        } else if segs.count == 2,
                  let m = Double(segs[0]),
                  let s = Double(segs[1]) {
            return m * 60 + s
        }
        return nil
    }

    private static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{\\\\[^}]+\\}", with: "", options: .regularExpression)
    }
}
