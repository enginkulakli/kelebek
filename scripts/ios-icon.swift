// swift scripts/ios-icon.swift  (from the repository root, on macOS)
import AppKit
import ImageIO
import UniformTypeIdentifiers
let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
let input=root.appendingPathComponent("assets/Kelebek.icns")
let output=root.appendingPathComponent("ios/Assets.xcassets/AppIcon.appiconset/Icon.png")
try FileManager.default.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
let src=CGImageSourceCreateWithURL(input as CFURL,nil)!
let original=(0..<CGImageSourceGetCount(src)).compactMap{CGImageSourceCreateImageAtIndex(src,$0,nil)}.first{$0.width==1024 && $0.height==1024}!
let space=CGColorSpace(name:CGColorSpace.sRGB)!
let canvas=CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:4096,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
let frame=CGRect(x:0,y:0,width:1024,height:1024)
canvas.setFillColor(red:0,green:0.21,blue:0.15,alpha:1)
canvas.fill(frame)
canvas.draw(original,in:frame)
let dest=CGImageDestinationCreateWithURL(output as CFURL,UTType.png.identifier as CFString,1,nil)!
CGImageDestinationAddImage(dest,canvas.makeImage()!,nil)
precondition(CGImageDestinationFinalize(dest))
