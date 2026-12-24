import Foundation
import OfflineCore
@main struct MultiProbe {
    struct Case:Decodable { let pack,lang,code,name,langAudio:String }
    static func main() async throws {
        let args=CommandLine.arguments,root=URL(fileURLWithPath:args[1])
        let cases=try JSONDecoder().decode([Case].self,from:Data(contentsOf:root.appendingPathComponent("cases.json")))
        precondition(cases.count==81)
        let tiny=TinySpeechBackend()
        var loaded=""
        for item in cases {
            guard let language=SpeechLanguage(rawValue:item.lang) else {fatalError("Unknown corpus language")}
            let started=ProcessInfo.processInfo.systemUptime
            var row:[String:Any]=["pack":item.pack,"code":item.code,"lang":item.lang,"file":item.name,"langAudio":item.langAudio]
            do {
                if loaded != item.pack {
                    let model=root.appendingPathComponent("bundle-L01/asr-tinyasr-\(item.pack)-v8")
                    try await tiny.load(modelURL:model)
                    loaded=item.pack
                    row["prepare"]=ProcessInfo.processInfo.systemUptime-started
                }
                let audio=try AudioFileImport.read(root.appendingPathComponent("bundle-L01/\(item.name)"))
                let t=ProcessInfo.processInfo.systemUptime
                let result=try await tiny.transcribe(audio,language:language)
                row["text"]=result.text
                row["wall"]=ProcessInfo.processInfo.systemUptime-t
            } catch { row["error"]=error.localizedDescription }
            print(String(decoding:try JSONSerialization.data(withJSONObject:row,options:.sortedKeys),as:UTF8.self))
        }
        await tiny.unload()
    }
}
