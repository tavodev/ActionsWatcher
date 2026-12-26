import Foundation

/// The few lines of a step log that explain a failure.
public struct LogExcerpt: Sendable, Equatable {
    /// One line naming the cause. Nil when no rule recognised it, so the interface does not guess.
    public let headline: String?
    public let lines: [String]

    public init(headline: String?, lines: [String]) { self.headline = headline; self.lines = lines }

    public static func extract(from raw: String, limit: Int = 12) -> LogExcerpt {
        let all = clean(raw)
        if let result = pytest(all, limit) ?? flutter(all, limit) ?? generic(all, limit) { return result }
        return LogExcerpt(headline: nil, lines: Array(output(all).suffix(limit)))
    }

    /// Removes the runner's timestamps, terminal colours and invisible characters.
    public static func clean(_ raw: String) -> [String] {
        raw.split(whereSeparator: \.isNewline).map { line in
            var text = String(line)
            text = text.replacingOccurrences(of: #"^\x{FEFF}?\d{4}-\d{2}-\d{2}T[\d:.]+Z ?"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\x{1B}(\[[0-9;?]*[ -/]*[@-~]|\][^\x{07}]*\x{07}|.)"#, with: "", options: .regularExpression)
            return visible(text)
        }
    }

    /// Drops control, zero-width and bidirectional characters, which could disguise text.
    public static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter {
            $0 == "\t" || ![.control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate]
                .contains($0.properties.generalCategory)
        }))
    }

    private static func pytest(_ all: [String], _ limit: Int) -> LogExcerpt? {
        let results = all.filter { $0.range(of: #"^(FAILED|ERROR) \S+\.py(::|\s|$)"#, options: .regularExpression) != nil }
        guard let first = results.first else { return nil }
        let body = first.drop { $0 != " " }.dropFirst()
        let parts = String(body).components(separatedBy: " - ")
        let test = parts[0].components(separatedBy: "::").dropFirst().joined(separator: " › ")
        let reason = parts.dropFirst().joined(separator: " - ")
        let name = test.isEmpty ? parts[0] : test
        // The summary truncates long messages; the "E" lines hold them in full.
        let detail = all.filter { $0.hasPrefix("E  ") && $0.dropFirst().contains { !$0.isWhitespace } }.suffix(4)
        let shown = Array(results.prefix(max(1, limit - detail.count)))
        return LogExcerpt(headline: short(reason.isEmpty ? name : "\(name): \(reason)"), lines: (shown + detail).map(trim))
    }

    private static func flutter(_ all: [String], _ limit: Int) -> LogExcerpt? {
        let marks = all.indices.filter { all[$0].contains("❌ ") }
        guard let first = marks.first else { return nil }
        func name(_ line: String) -> String {
            let text = line.components(separatedBy: "❌ ").last ?? line
            return text.components(separatedBy: ".dart: ").last ?? text
        }
        let details = all[(first + 1)...].prefix { !$0.hasPrefix("##[endgroup]") }
            .filter { line in line.contains { !$0.isWhitespace && $0 != "═" && $0 != "╞" && $0 != "╡" } }
        let names = marks.prefix(4).map { "❌ \(name(all[$0]))" }
        let more = marks.count > 4 ? ["… y \(marks.count - 4) pruebas más"] : []
        return LogExcerpt(headline: short(name(all[first])),
            lines: (names + more + Array(details.prefix(max(0, limit - names.count - more.count)))).map(trim))
    }

    private static func generic(_ all: [String], _ limit: Int) -> LogExcerpt? {
        let body = output(all)
        let pattern = #"(?i)(\b(error|fatal|exception|traceback|panic)\b\s*[:\]]|\berror TS\d+|\b(failed to|cannot|could not|permission denied|no such|not found|command not found|timed out|refused|unauthorized|denied)\b|^(FAIL|FAILED|ERROR)\b)"#
        let benign = #"(?i)(\b0 (errors?|failed|failures)\b|\bno errors?\b|^\s*[✅✓✔])"#
        let tail = Array(body.suffix(60))
        guard let index = tail.firstIndex(where: {
            $0.range(of: pattern, options: .regularExpression) != nil && $0.range(of: benign, options: .regularExpression) == nil
        }) else {
            // A specific runner message, such as a missing file, is better than nothing.
            let message = all.last { $0.hasPrefix("##[error]") && !$0.contains("Process completed with exit code") }
            return message.map { LogExcerpt(headline: short(String($0.dropFirst(9))), lines: body.suffix(limit).map(trim)) }
        }
        let start = max(0, index - 3)
        return LogExcerpt(headline: short(tail[index]), lines: tail[start...].prefix(limit).map(trim))
    }

    /// What the step printed, without the echoed script, the runner's markers or repeated lines.
    private static func output(_ all: [String]) -> [String] {
        // The runner prints the script in the first group. Later groups belong to the tool.
        let start = all.first?.hasPrefix("##[group]Run ") == true
            ? (all.firstIndex { $0.hasPrefix("##[endgroup]") } ?? -1) + 1 : 0
        var result: [String] = []
        for line in all[start...] where !line.hasPrefix("##[") && line.contains(where: { !$0.isWhitespace }) {
            if result.last != line { result.append(line) }
        }
        return result
    }

    private static func trim(_ line: String) -> String { line.count > 400 ? line.prefix(400) + "…" : line }
    private static func short(_ line: String) -> String {
        let text = line.trimmingCharacters(in: .whitespaces)
        return text.count > 180 ? text.prefix(180) + "…" : text
    }
}
