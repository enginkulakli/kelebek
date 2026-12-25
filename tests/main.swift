import Foundation
let folder=URL(fileURLWithPath:CommandLine.arguments[2])
do {
    var input=try checked(CommandLine.arguments[1])
    var info=try probe(input)
    if CommandLine.arguments.last=="--probe-only" {
        print("PROBE_OK", info.formats.count,info.sources.count)
        exit(info.formats.isEmpty ? 2:0)
    }
    if CommandLine.arguments.last=="--second" {
        guard info.sources.count==2 else{throw Problem("İki oynatıcı kaynağı bekleniyordu.")}
        input=try checked(info.sources[1]);info=try probe(input)
    }
    guard let format=info.formats.first else { throw Problem("Kalite bulunamadı.") }
    var job=Job(url:input.absoluteString,format:format.id,quality:format.label,title:"Deneme")
    job.autoContainer=["m3u8","mpd"].contains(input.pathExtension.lowercased())
    try download(job,folder:folder){_,_ in}
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
