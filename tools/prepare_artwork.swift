#!/usr/bin/env swift

import AppKit
import Foundation
import ImageIO

struct Manifest: Decodable {
    let sources: [String: String]
    let catalog: String
    let icns: String
}

struct PreparedImage {
    let destination: URL
    let data: Data
}

enum ArtworkError: Error, CustomStringConvertible {
    case usage
    case invalid(String)

    var description: String {
        switch self {
        case .usage:
            return "Usage: swift tools/prepare_artwork.swift <manifest.json>"
        case .invalid(let message):
            return message
        }
    }
}

let requiredSources: Set<String> = [
    "AppIcon", "laptop-areas", "authorize-card", "status-bar", "settings",
    "center", "restore", "stay-on-top",
    "info", "ignore", "quit", "add", "remove", "chevron",
]

// These generated assets are monochrome interface glyphs with transparent
// backgrounds. Full-color illustrations and the app icon remain ordinary art.
let templateSourceNames: Set<String> = [
    "status-bar", "settings", "center", "restore", "stay-on-top",
    "info", "ignore", "quit", "add", "remove",
    "chevron",
]

func fail(_ message: String) -> Never {
    fputs("prepare_artwork: \(message)\n", stderr)
    exit(1)
}

func readJSON(_ url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw ArtworkError.invalid("Expected a JSON object at \(url.path)")
    }
    return object
}

func pixelSize(of url: URL) throws -> (Int, Int) {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width > 0, image.height > 0 else {
        throw ArtworkError.invalid("Unreadable or empty PNG: \(url.path)")
    }
    return (image.width, image.height)
}

func decodeBitmap(from data: Data) throws -> NSBitmapImageRep {
    guard let image = NSBitmapImageRep(data: data), image.pixelsWide > 0, image.pixelsHigh > 0 else {
        throw ArtworkError.invalid("Could not decode generated PNG data")
    }
    return image
}

func alphaBounds(_ bitmap: NSBitmapImageRep) throws -> (CGFloat, CGFloat) {
    var minimum: CGFloat = 1
    var maximum: CGFloat = 0
    let stepX = max(1, bitmap.pixelsWide / 256)
    let stepY = max(1, bitmap.pixelsHigh / 256)
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: stepY) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: stepX) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                throw ArtworkError.invalid("Could not inspect PNG alpha channel")
            }
            let alpha = color.alphaComponent
            minimum = min(minimum, alpha)
            maximum = max(maximum, alpha)
        }
    }
    return (minimum, maximum)
}

func loadSource(_ name: String, paths: [String: URL]) throws -> CGImage {
    guard let url = paths[name],
          let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width > 0, image.height > 0 else {
        throw ArtworkError.invalid("Could not load source PNG for \(name)")
    }
    if templateSourceNames.contains(name) {
        let sourceBitmap = NSBitmapImageRep(cgImage: image)
        let (low, high) = try alphaBounds(sourceBitmap)
        guard high > 0, low < 1 else {
            throw ArtworkError.invalid("\(name) must contain visible pixels and transparent background (alpha check failed)")
        }
    }
    return image
}

func renderPNG(_ source: CGImage, width: Int, height: Int, label: String) throws -> Data {
    guard width > 0, height > 0 else {
        throw ArtworkError.invalid("Invalid destination size for \(label): \(width)x\(height)")
    }
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw ArtworkError.invalid("Could not allocate transparent canvas for \(label)")
    }

    let oldContext = NSGraphicsContext.current
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    context.cgContext.clear(CGRect(x: 0, y: 0, width: width, height: height))

    let scale = min(CGFloat(width) / CGFloat(source.width), CGFloat(height) / CGFloat(source.height))
    let drawWidth = CGFloat(source.width) * scale
    let drawHeight = CGFloat(source.height) * scale
    let destination = CGRect(
        x: (CGFloat(width) - drawWidth) / 2,
        y: (CGFloat(height) - drawHeight) / 2,
        width: drawWidth,
        height: drawHeight
    )
    let image = NSImage(cgImage: source, size: NSSize(width: source.width, height: source.height))
    image.draw(in: destination,
               from: CGRect(x: 0, y: 0, width: source.width, height: source.height),
               operation: .sourceOver,
               fraction: 1,
               respectFlipped: false,
               hints: [.interpolation: NSImageInterpolation.high])
    context.flushGraphics()
    NSGraphicsContext.current = oldContext

    guard let data = bitmap.representation(using: .png, properties: [:]), !data.isEmpty else {
        throw ArtworkError.invalid("Could not encode PNG for \(label)")
    }
    let output = try decodeBitmap(from: data)
    guard output.pixelsWide == width, output.pixelsHigh == height else {
        throw ArtworkError.invalid("Wrong output dimensions for \(label)")
    }
    let (low, high) = try alphaBounds(output)
    guard high > 0 else {
        throw ArtworkError.invalid("Generated output is fully transparent: \(label)")
    }
    if templateSourceNames.contains(label) || label.hasPrefix("template:") {
        guard low < 1 else {
            throw ArtworkError.invalid("Template output lost transparency: \(label)")
        }
    }
    return data
}

func sourceName(for assetName: String) -> String? {
    for suffix in ["-horizontal", "-vertical"] where assetName.hasSuffix(suffix) {
        let base = String(assetName.dropLast(suffix.count))
        return sourceName(for: base)
    }
    if assetName == "AppIcon" || assetName == "laptop-areas" || assetName == "authorize-card" {
        return assetName
    }
    if assetName == "logo-example" { return "AppIcon" }
    if assetName == "about" || assetName == "help" || assetName == "info" { return "info" }
    if assetName == "preferences" || assetName == "settings" { return "settings" }
    if assetName == "commands" || assetName == "green-menu" || assetName == "center" { return "center" }
    if assetName == "green-menu-crossed" || assetName == "menu-bar-crossed" || assetName == "ignore" {
        return "ignore"
    }
    if assetName == "menu-bar" || assetName == "status-bar" { return "status-bar" }
    if assetName == "remove-area" || assetName == "remove" { return "remove" }
    return requiredSources.contains(assetName) ? assetName : nil
}

func isTemplateAsset(_ assetName: String) -> Bool {
    guard let source = sourceName(for: assetName) else { return false }
    return templateSourceNames.contains(source)
}

func prepareIconSet(appIcon: CGImage, appIconset: URL, tempRoot: URL) throws -> (URL, [PreparedImage]) {
    let contentsURL = appIconset.appendingPathComponent("Contents.json")
    let contents = try readJSON(contentsURL)
    guard let entries = contents["images"] as? [[String: Any]] else {
        throw ArtworkError.invalid("AppIcon.appiconset has no images array")
    }
    var pngsByFilename: [String: PreparedImage] = [:]
    for entry in entries {
        guard let filename = entry["filename"] as? String else { continue }
        if pngsByFilename[filename] != nil { continue }
        let destination = appIconset.appendingPathComponent(filename)
        let (width, height) = try pixelSize(of: destination)
        let data = try renderPNG(appIcon, width: width, height: height, label: filename)
        pngsByFilename[filename] = PreparedImage(destination: destination, data: data)
    }
    let pngs = pngsByFilename.values.sorted { $0.destination.lastPathComponent < $1.destination.lastPathComponent }
    guard pngs.count >= 7 else {
        throw ArtworkError.invalid("Expected at least seven AppIcon PNG renditions")
    }

    var bySize: [String: Data] = [:]
    for prepared in pngs {
        let (width, height) = try pixelSize(of: prepared.destination)
        guard width == height else {
            throw ArtworkError.invalid("App icon rendition is not square: \(prepared.destination.lastPathComponent)")
        }
        let key = "\(width)x\(height)"
        if let existing = bySize[key], existing != prepared.data {
            throw ArtworkError.invalid("Conflicting generated data for duplicate AppIcon size \(key)")
        }
        bySize[key] = prepared.data
    }
    let iconsetMappings: [(String, String)] = [
        ("icon_16x16.png", "16x16"), ("icon_16x16@2x.png", "32x32"),
        ("icon_32x32.png", "32x32"), ("icon_32x32@2x.png", "64x64"),
        ("icon_128x128.png", "128x128"), ("icon_128x128@2x.png", "256x256"),
        ("icon_256x256.png", "256x256"), ("icon_256x256@2x.png", "512x512"),
        ("icon_512x512.png", "512x512"), ("icon_512x512@2x.png", "1024x1024"),
    ]
    let iconsetURL = tempRoot.appendingPathComponent("FrameLit.iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
    for (filename, size) in iconsetMappings {
        guard let data = bySize[size] else {
            throw ArtworkError.invalid("Missing app icon rendition \(size)")
        }
        try data.write(to: iconsetURL.appendingPathComponent(filename), options: .atomic)
    }
    return (iconsetURL, pngs)
}

func generateICNS(iconset: URL, output: URL) throws {
    let tempICNS = output.deletingLastPathComponent()
        .appendingPathComponent(".\(UUID().uuidString).icns")
    defer { try? FileManager.default.removeItem(at: tempICNS) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["--convert", "icns", "--output", tempICNS.path, iconset.path]
    let errors = Pipe()
    process.standardError = errors
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0,
          let result = try? Data(contentsOf: tempICNS), !result.isEmpty else {
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        let message = String(data: errorData, encoding: .utf8) ?? "iconutil failed"
        throw ArtworkError.invalid(message.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    try result.write(to: output, options: .atomic)
}

do {
    guard CommandLine.arguments.count == 2 else { throw ArtworkError.usage }
    let manifestURL = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
    let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
    let catalogURL = URL(fileURLWithPath: manifest.catalog).standardizedFileURL
    let icnsURL = URL(fileURLWithPath: manifest.icns).standardizedFileURL
    guard manifest.catalog.hasPrefix("/"), manifest.icns.hasPrefix("/"),
          catalogURL.isFileURL, icnsURL.isFileURL,
          FileManager.default.fileExists(atPath: catalogURL.path),
          FileManager.default.fileExists(atPath: icnsURL.deletingLastPathComponent().path) else {
        throw ArtworkError.invalid("Catalog and ICNS destination must point to existing locations")
    }
    let missingSources = requiredSources.subtracting(manifest.sources.keys)
    guard missingSources.isEmpty else {
        throw ArtworkError.invalid("Manifest is missing sources: \(missingSources.sorted().joined(separator: ", "))")
    }

    var sourceURLs: [String: URL] = [:]
    var sourceImages: [String: CGImage] = [:]
    for name in requiredSources {
        guard let path = manifest.sources[name] else { continue }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard path.hasPrefix("/"), url.pathExtension.lowercased() == "png",
              FileManager.default.fileExists(atPath: url.path) else {
            throw ArtworkError.invalid("Source must be an existing absolute PNG path: \(name)")
        }
        sourceURLs[name] = url
        sourceImages[name] = try loadSource(name, paths: [name: url])
    }

    let imageSets = try FileManager.default.contentsOfDirectory(
        at: catalogURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    ).filter { $0.pathExtension == "imageset" }.sorted { $0.lastPathComponent < $1.lastPathComponent }

    var prepared: [PreparedImage] = []
    var preparedContents: [(URL, Data)] = []
    for imageSet in imageSets {
        let assetName = imageSet.deletingPathExtension().lastPathComponent
        guard let inputName = sourceName(for: assetName) else { continue }
        guard let source = sourceImages[inputName] else {
            throw ArtworkError.invalid("No source image loaded for \(assetName) -> \(inputName)")
        }
        let contentsURL = imageSet.appendingPathComponent("Contents.json")
        var contents = try readJSON(contentsURL)
        guard var entries = contents["images"] as? [[String: Any]] else {
            throw ArtworkError.invalid("Missing images array in \(contentsURL.path)")
        }
        for index in entries.indices {
            guard let filename = entries[index]["filename"] as? String else { continue }
            let destination = imageSet.appendingPathComponent(filename)
            let (width, height) = try pixelSize(of: destination)
            let data = try renderPNG(source, width: width, height: height,
                                     label: isTemplateAsset(assetName) ? "template:\(assetName)" : filename)
            prepared.append(PreparedImage(destination: destination, data: data))
        }
        var properties = contents["properties"] as? [String: Any] ?? [:]
        if isTemplateAsset(assetName) {
            properties["template-rendering-intent"] = "template"
        } else {
            properties.removeValue(forKey: "template-rendering-intent")
        }
        if properties.isEmpty {
            contents.removeValue(forKey: "properties")
        } else {
            contents["properties"] = properties
        }
        entries.sort { (($0["filename"] as? String) ?? "") < (($1["filename"] as? String) ?? "") }
        contents["images"] = entries
        let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
        preparedContents.append((contentsURL, json + Data([0x0A])))
    }

    guard let appIcon = sourceImages["AppIcon"] else {
        throw ArtworkError.invalid("Missing AppIcon source")
    }
    let appIconset = catalogURL.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
        "framelift-iconset-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }
    let (iconsetURL, appIconPNGs) = try prepareIconSet(appIcon: appIcon, appIconset: appIconset, tempRoot: tempRoot)
    prepared.append(contentsOf: appIconPNGs)

    // Validate every output before writing any catalog files.
    for item in prepared {
        guard !item.data.isEmpty else { throw ArtworkError.invalid("Empty PNG: \(item.destination.path)") }
        let output = try decodeBitmap(from: item.data)
        let (low, high) = try alphaBounds(output)
        guard high > 0 else { throw ArtworkError.invalid("Output PNG is transparent: \(item.destination.path)") }
        if isTemplateAsset(item.destination.deletingLastPathComponent().deletingPathExtension().lastPathComponent) {
            guard low < 1 else { throw ArtworkError.invalid("Template output has no alpha transparency: \(item.destination.path)") }
        }
    }

    let icnsTemporary = tempRoot.appendingPathComponent("FrameLit.icns")
    try generateICNS(iconset: iconsetURL, output: icnsTemporary)
    let icnsData = try Data(contentsOf: icnsTemporary)
    guard !icnsData.isEmpty else { throw ArtworkError.invalid("Generated ICNS is empty") }

    let uniquePNGs = Dictionary(prepared.map { ($0.destination.standardizedFileURL, $0.data) },
                                uniquingKeysWith: { _, last in last })
    for (url, data) in uniquePNGs { try data.write(to: url, options: .atomic) }
    for (url, data) in preparedContents { try data.write(to: url, options: .atomic) }
    try icnsData.write(to: icnsURL, options: .atomic)
    print("Replaced \(uniquePNGs.count) PNG files across \(imageSets.count) image sets; updated \(preparedContents.count) catalog manifests and AppIcon.icns.")
} catch {
    fail(String(describing: error))
}
