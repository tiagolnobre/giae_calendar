// Renders the 1024px iOS app icon from the same design as `public/icon.svg` in
// the Rails app: GIAE navy with a white "GIAE" wordmark.
//
//   swift scripts/generate_app_icon.swift
//
// Two deliberate differences from the web icon, both required by iOS:
//
//   * Full bleed. The SVG has `rx="6"` rounded corners with a transparent
//     surround because it is a web asset; iOS applies its own mask, so baking in
//     corners would double-round it.
//   * No alpha channel. App Store validation rejects icons that have one.
//
// A CGContext with `noneSkipLast` is used rather than NSImage so the output is
// guaranteed to carry no alpha, instead of stripping it afterwards.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024

// Matches #012a4a, the colour in both the SVG and the Rails nav logo.
let navy = CGColor(red: 1 / 255, green: 0x2a / 255, blue: 0x4a / 255, alpha: 1)
let white = CGColor(gray: 1, alpha: 1)

guard let context = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    FileHandle.standardError.write(Data("could not create the bitmap context\n".utf8))
    exit(1)
}

context.setFillColor(navy)
context.fill(CGRect(x: 0, y: 0, width: size, height: size))

// font-size 22 on the SVG's 64 viewBox, scaled to 1024.
let font = CTFontCreateWithName(".AppleSystemUIFontHeavy" as CFString, 352, nil)
let attributes: [CFString: Any] = [
    kCTFontAttributeName: font,
    kCTForegroundColorAttributeName: white,
    // letter-spacing: 1 on a 64 viewBox.
    kCTKernAttributeName: 16.0,
]
let text = CFAttributedStringCreate(nil, "GIAE" as CFString, attributes as CFDictionary)!
let line = CTLineCreateWithAttributedString(text)
let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

// dominant-baseline: middle, so the optical centre of the glyphs sits at 55%
// of the height from the top, as in the SVG.
let x: CGFloat = CGFloat(size) / 2 - bounds.width / 2 - bounds.minX
let y: CGFloat = CGFloat(size) * 0.45 - bounds.height / 2 - bounds.minY
context.textPosition = CGPoint(x: x, y: y)
CTLineDraw(line, context)

guard let image = context.makeImage() else {
    FileHandle.standardError.write(Data("could not render the icon\n".utf8))
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "AppIcon.png")

guard let destination = CGImageDestinationCreateWithURL(
    outputURL as CFURL,
    UTType.png.identifier as CFString,
    1,
    nil
) else {
    FileHandle.standardError.write(Data("could not write \(outputURL.path)\n".utf8))
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)

guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write(Data("could not finalise \(outputURL.path)\n".utf8))
    exit(1)
}
