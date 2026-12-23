import Foundation

/// Explicit bilingual comparison vocabulary, not UI copy.
enum VoxLexicalReview {
    private struct EquivalentPhrase {
        let english: NSRegularExpression
        let russian: NSRegularExpression
        init(_ english: String, _ russian: String) {
            self.english = try! NSRegularExpression(pattern: english, options: .caseInsensitive)
            self.russian = try! NSRegularExpression(pattern: russian, options: .caseInsensitive)
        }
    }

    // Explicit quantity/deadline bounds and insufficiency, not arbitrary
    // negative prefixes. Only remove matching, semantically equivalent phrases
    // for the negation comparison; retain every other negation in both texts.
    private static let boundPhrases: [EquivalentPhrase] = [
        .init(#"\b(?:at\h+least|no\h+less\h+than)\b"#, #"\b(?:не\h+(?:менее|меньше)|как\h+минимум|по\h+меньшей\h+мере)\b"#),
        .init(#"\b(?:at\h+most|no\h+more\h+than)\b"#, #"\b(?:не\h+(?:более|больше)|как\h+максимум)\b"#),
        .init(#"\b(?:at\h+the\h+latest|no\h+later\h+than)\b"#, #"\bне\h+(?:позднее|позже)\b"#),
        .init(#"\b(?:at\h+the\h+earliest|no\h+earlier\h+than)\b"#, #"\bне\h+(?:ранее|раньше)\b"#)
    ]
    private static let insufficient = EquivalentPhrase(
        #"\b(?:(?:insufficient|inadequate)(?:ly)?|(?:not|\p{L}+n['’]t)\h+(?:have\h+)?(?:enough|sufficient)|lack\h+of)\b"#,
        #"\b(?:недостаточн\p{L}*|не\h+(?:достаточн\p{L}*|хвата(?:ет|ло|ют|ли|л|ла)))\b"#)
    private static let enoughEnglish = try! NSRegularExpression(pattern: #"(?i)\b(?:enough|sufficient)\b"#)
    private static let enoughRussian = try! NSRegularExpression(pattern: #"(?i)\bдостаточн\p{L}*\b"#)

    static func compare(_ input: String, _ output: String, source: SpeechLanguage, target: SpeechLanguage,
                        negative: (String, SpeechLanguage) -> Bool?) -> (String, String, Bool) {
        let forward = source == .russian && target == .english
        guard forward || (source == .english && target == .russian) else { return (input, output, false) }
        var en = forward ? output : input, ru = forward ? input : output
        func count(_ pattern: NSRegularExpression, _ text: String) -> Int {
            pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
        }
        func removing(_ pattern: NSRegularExpression, from text: String) -> String {
            pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        func neutralize(_ phrase: EquivalentPhrase) {
            let a = count(phrase.english, en), b = count(phrase.russian, ru)
            guard a > 0, a == b else { return }
            en = removing(phrase.english, from: en)
            ru = removing(phrase.russian, from: ru)
        }
        let enBounds = boundPhrases.map { count($0.english,en) }
        let ruBounds = boundPhrases.map { count($0.russian,ru) }
        let enTotal = enBounds.reduce(0,+), ruTotal = ruBounds.reduce(0,+)
        // For example, "no less" → "не более" reverses the bound even
        // though both strings have an explicit negative particle.
        var conflict = enTotal > 0 && enTotal == ruTotal && enBounds != ruBounds
        for phrase in boundPhrases { neutralize(phrase) }
        let enLack = count(insufficient.english,en), ruLack = count(insufficient.russian,ru)
        // An affirmative counterpart must be new, not an independent
        // positive concept already present next to the insufficiency
        // ("sufficient conclusions from inadequate premises").
        if enLack > 0, ruLack == 0, count(enoughRussian,ru)>0, negative(ru,.russian)==false,
           count(enoughEnglish, removing(insufficient.english, from: en)) == 0 { conflict = true }
        if ruLack > 0, enLack == 0, count(enoughEnglish,en)>0, negative(en,.english)==false,
           count(enoughRussian, removing(insufficient.russian, from: ru)) == 0 { conflict = true }
        neutralize(insufficient)
        return forward ? (ru,en,conflict) : (en,ru,conflict)
    }

}
