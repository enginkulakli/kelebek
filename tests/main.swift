import Foundation
let folder=URL(fileURLWithPath:CommandLine.arguments[2])
let job=Job(url:CommandLine.arguments[1],format:"best",quality:"Özgün",title:"Deneme")
do {
    try download(job,folder:folder){_,_ in}
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
