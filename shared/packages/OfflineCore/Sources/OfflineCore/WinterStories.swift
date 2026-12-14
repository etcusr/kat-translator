import Foundation

/// Story selection is independent of byte updates, the current language and the loaded model.
public struct WinterStories: Sendable {
    public enum Clip: Int, CaseIterable, Sendable {
        case star, lights, tree, box, sled, carrot, snowball

        public var setting: Int {
            switch self {
            case .star, .lights, .tree: return 0
            case .box, .sled: return 3
            case .carrot, .snowball: return 5
            }
        }

        public var movie: URL? {
            Bundle.module.url(forResource: "KatWinter\(rawValue)", withExtension: "mp4")
        }
        public var still: URL? {
            Bundle.module.url(forResource: "KatWinterStill\(setting)", withExtension: "jpg")
        }
    }

    private var remaining = [Clip]()
    private var previous: Clip?

    public init(previous: Clip? = nil) { self.previous = previous }

    /// Keep a full cycle without repeats. Reserve enough intervening slots for each setting.
    public mutating func next() -> Clip {
        if remaining.isEmpty { remaining = Clip.allCases }
        let choices = remaining.indices.filter { index in
            let candidate = remaining[index]
            guard candidate.setting != previous?.setting else { return false }
            var rest = remaining
            rest.remove(at: index)
            return rest.allSatisfy { clip in
                let count = rest.filter { $0.setting == clip.setting }.count
                let limit = rest.count + (candidate.setting == clip.setting ? 0 : 1)
                return 2 * count <= limit
            }
        }
        let clip = remaining.remove(at: choices.randomElement() ?? 0)
        previous = clip
        return clip
    }
}
