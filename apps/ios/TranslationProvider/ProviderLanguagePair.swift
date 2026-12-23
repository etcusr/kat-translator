import Foundation

struct ProviderLanguagePair: Hashable {
    var source: String
    var target: String

    static func automatic(detected: String?, choices: [String], rememberedTarget: String,
                          preferredLanguages: [String]) -> Self {
        let source = detected.flatMap { choices.contains($0) ? $0 : nil } ?? ""
        let target = ([rememberedTarget] + preferredLanguages + ["en"] + choices)
            .first { !$0.isEmpty && $0 != source && choices.contains($0) } ?? ""
        return Self(source: source, target: target)
    }

    mutating func reverse() { (source, target) = (target, source) }

    mutating func choose(_ code: String, source: Bool, choices: [String]) {
        guard choices.contains(code) else { return }
        if source {
            if code == target {
                if self.source.isEmpty {
                    target = choices.first { $0 != code } ?? ""
                    self.source = code
                } else { reverse() }
            } else { self.source = code }
        } else {
            if code == self.source { reverse() }
            else { target = code }
        }
    }
}
