import Foundation
let folder=URL(fileURLWithPath:CommandLine.arguments[2])
do {
    let input=try checked(CommandLine.arguments[1])
    let info=try probe(input)
    guard let format=info.formats.first else { throw Problem("Kalite bulunamadı.") }
    let job=Job(url:input.absoluteString,format:format.id,quality:format.label,title:"Deneme")
    try download(job,folder:folder){_,_ in}
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
