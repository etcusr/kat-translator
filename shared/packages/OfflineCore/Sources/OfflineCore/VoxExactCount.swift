import Foundation

/// Narrow exact count recovery for the observed Vox RU→EN thousand digit
/// transposition/zero loss. Only one grammatical four-digit cardinal and its
/// matching explicit count noun, one complete clause, final output only.
enum VoxExactCount {
    struct Count: Equatable { let value: Int; let unit: String }
    private struct EnglishCount { let count: Count?; let unit: String; let raw: String; let range: NSRange }
    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+"#)
    private static let digits = try! NSRegularExpression(pattern: #"\p{Nd}+(?:[.,:/]\p{Nd}+)*"#)
    private static let englishCount = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{Nd}.,:/+−-])([0-9]{1,4}(?:,[0-9]{1,3})?)\h+(boxes|applications|points)(?![\p{L}\p{Nd}])"#)
    private static let units: [String: [String]] = [
        "boxes": ["коробка","коробки","коробок"],
        "applications": ["заявка","заявки","заявок"],
        "points": ["балл","балла","баллов"]
    ]
    private static let thousands: [String: Int] = [
        "тысяча":1000,"тысячу":1000,"одна тысяча":1000,"одну тысячу":1000,
        "две тысячи":2000,"три тысячи":3000,"четыре тысячи":4000,
        "пять тысяч":5000,"шесть тысяч":6000,"семь тысяч":7000,"восемь тысяч":8000,"девять тысяч":9000
    ]
    private static let hundreds = ["сто":100,"двести":200,"триста":300,"четыреста":400,
        "пятьсот":500,"шестьсот":600,"семьсот":700,"восемьсот":800,"девятьсот":900]
    private static let tens = ["двадцать":20,"тридцать":30,"сорок":40,"пятьдесят":50,
        "шестьдесят":60,"семьдесят":70,"восемьдесят":80,"девяносто":90]
    private static let teens = ["десять":10,"одиннадцать":11,"двенадцать":12,"тринадцать":13,
        "четырнадцать":14,"пятнадцать":15,"шестнадцать":16,"семнадцать":17,"восемнадцать":18,"девятнадцать":19]
    private static let ones = ["один":1,"одна":1,"одну":1,"два":2,"две":2,"три":3,"четыре":4,
        "пять":5,"шесть":6,"семь":7,"восемь":8,"девять":9]
    private static let numericWords = Set(thousands.keys.flatMap { $0.split(separator:" ").map(String.init) })
        .union(hundreds.keys).union(tens.keys).union(teens.keys).union(ones.keys)
    private static let ruBlocked: Set<String> = ["не","нет","без","минус","от","до","около","примерно",
        "приблизительно","почти","свыше","более","менее","больше","меньше","ноль","нуль","первый","второй","третий","и","или","из","наоборот","плюс","ещё","еще","минимум","максимум","неболее","почти","порядка","примерно","суммарно"]
    private static let enBlocked: Set<String> = ["no","not","never","without","minus","negative","about","approximately",
        "around","almost","over","under","between","less","more","zero","one","two","three","four","five","six",
        "seven","eight","nine","ten","eleven","twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen",
        "nineteen","twenty","thirty","forty","fifty","sixty","seventy","eighty","ninety","hundred","thousand","million",
        "billion","half","quarter","first","second","third","and","or","plus","another","additional","minimum","maximum","nearly","roughly","per","each"]
    private static func tokens(_ text: String) -> [String] {
        let ns = text as NSString
        return words.matches(in:text,range:NSRange(location:0,length:ns.length)).map { ns.substring(with:$0.range).lowercased() }
    }
    private static func clause(_ text: String) -> Bool {
        guard text.utf16.count <= 400, text.rangeOfCharacter(from:.newlines) == nil else { return false }
        var body = text.trimmingCharacters(in:.whitespaces)
        if body.last == "." { body.removeLast() }
        // Only a plain single-clause sentence, never punctuation or symbols
        // inside the original count. Target numeric range has already been removed.
        return !body.isEmpty && body.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || CharacterSet.nonBaseCharacters.contains($0) ||
                CharacterSet.whitespaces.contains($0)
        }
    }
    private static func russian(_ text: String) -> Count? {
        guard clause(text), text.rangeOfCharacter(from:.decimalDigits) == nil else { return nil }
        let t = tokens(text)
        let markers = t.indices.filter { i in units.values.contains(where:{$0.contains(t[i])}) }
        guard markers.count == 1, let end = markers.first,
              let unit = units.first(where:{$0.value.contains(t[end])})?.key else { return nil }
        var start = end
        while start > 0 && numericWords.contains(t[start-1]) { start -= 1 }
        let outside = Array(t[..<start]) + Array(t[(end+1)...])
        guard !outside.contains(where: { w in
            numericWords.contains(w) || ruBlocked.contains(w) ||
                ["тысяч","миллион","миллиард","триллион","полтор","половин","четверт","двух","трех","трёх","четырех","четырёх","одног","одной","одним","одном","одну","пят","шест","семер","семи","восьм","девят","десят","двадцат","тридцат","сорок","сот","цел","долей"].contains(where:{w.hasPrefix($0)})
        }) else { return nil }
        var value = 0, i = start
        if end-i >= 2, let n=thousands[t[i]+" "+t[i+1]] { value=n; i+=2 }
        else if i<end, let n=thousands[t[i]] { value=n; i+=1 }
        guard value >= 1000 else { return nil }
        if i<end, let n=hundreds[t[i]] { value+=n; i+=1 }
        if i<end, let n=teens[t[i]] { value+=n; i+=1 }
        else {
            if i<end, let n=tens[t[i]] { value+=n; i+=1 }
            if i<end, let n=ones[t[i]] {
                let feminine = unit != "points"
                if n == 1 && (feminine ? !["одна","одну"].contains(t[i]) : t[i] != "один") { return nil }
                if n == 2 && t[i] != (feminine ? "две" : "два") { return nil }
                value+=n; i+=1
            }
        }
        let last = value % 10, lastTwo = value % 100
        let form = (11...14).contains(lastTwo) ? 2 : last == 1 ? 0 : (2...4).contains(last) ? 1 : 2
        guard i==end, units[unit]?[form] == t[end] else { return nil }
        return Count(value:value,unit:unit)
    }
    private static func english(_ text: String) -> EnglishCount? {
        let ns=text as NSString, range=NSRange(location:0,length:ns.length)
        let matches=englishCount.matches(in:text,range:range), numbers=digits.matches(in:text,range:range)
        guard matches.count==1, numbers.count==1, let m=matches.first, numbers[0].range==m.range(at:1) else { return nil }
        let raw=ns.substring(with:m.range(at:1)), unit=ns.substring(with:m.range(at:2)).lowercased()
        let outside=ns.substring(to:m.range.location)+" "+ns.substring(from:NSMaxRange(m.range))
        guard clause(outside), !tokens(outside).contains(where:{enBlocked.contains($0)}),
              !tokens(outside).contains(where:{["box","boxes","application","applications","point","points"].contains($0)}) else { return nil }
        let compact=raw.replacingOccurrences(of:",",with:"")
        let valid = raw.range(of:#"^(?:[1-9][0-9]{3}|[1-9],[0-9]{3})$"#,options:.regularExpression) != nil
        let count = valid ? Int(compact).map{Count(value:$0,unit:unit)} : nil
        return EnglishCount(count:count,unit:unit,raw:raw,range:m.range(at:1))
    }
    static func mismatch(_ original:String,translation:String,source:SpeechLanguage,target:SpeechLanguage) -> Bool? {
        let ru:String,en:String
        if source == .russian && target == .english { ru=original; en=translation }
        else if source == .english && target == .russian { ru=translation; en=original }
        else { return nil }
        guard let a=russian(ru), let b=english(en), a.unit==b.unit else {return nil}
        if source == .english && b.count == nil { return nil }
        return a != b.count
    }
    static func restore(_ answer:String,original:String,source:SpeechLanguage,target:SpeechLanguage,completeInput:Bool=true) -> String {
        guard source == .russian, target == .english, completeInput,
              let a=russian(original), let b=english(answer), a.unit==b.unit, a != b.count else {return answer}
        let expected=String(a.value), actual=b.raw.replacingOccurrences(of:",",with:"")
        guard expected.contains("0"), (3...4).contains(actual.count),
              expected.filter({$0 != "0"}).sorted()==actual.filter({$0 != "0"}).sorted(),
              actual.filter({$0=="0"}).count <= expected.filter({$0=="0"}).count else {return answer}
        let replacement=b.raw.contains(",") ? String(expected.prefix(1))+","+String(expected.dropFirst()) : expected
        let text=NSMutableString(string:answer); text.replaceCharacters(in:b.range,with:replacement)
        let result=text as String
        guard mismatch(original,translation:result,source:source,target:target)==false else {return answer}
        return result
    }
}
