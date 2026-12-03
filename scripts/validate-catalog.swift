import Foundation
import CoreFoundation

// Run from the catalog root. No package code or repository URLs are executed.
typealias Object = [String: Any]
struct Package: Hashable { let vendor: String; let repository: String }
struct Release: Hashable { let package: Package; let tag: String }

// Optional fields must also be decodable by CozyPM when present.
private struct DeviceFields: Decodable {
    let vendorName, driverBase, iconName, summary: String?
    let pins: [Pin]?
    let buses: [Bus]?
    let timerRequests: [Timer]?
    struct Pin: Decodable {
        let note: String?
        let mcu: MCU?
        struct MCU: Decodable { let mode, pull, speed, edge: String?; let defaultHigh: Bool? }
    }
    struct Timer: Decodable { let name, role: String }
    struct Bus: Decodable {
        let name: String?
        let params, assignments: [String: String]?
        let optionalLines, sharedLines: [String]?
        let configs: [Config]?
        struct Config: Decodable {
            let name: String
            let role, transport, kind: String?
            let params: [String: String]?
            let rate: Rate?
            struct Rate: Decodable { let minHz, targetHz, maxHz: UInt32 }
        }
    }
}

private func decodingIssue(_ error: Error) -> String {
    let context: DecodingError.Context
    var missing: String?
    switch error {
    case let DecodingError.typeMismatch(_, c), let DecodingError.valueNotFound(_, c), let DecodingError.dataCorrupted(c): context = c
    case let DecodingError.keyNotFound(key, c): context = c; missing = key.stringValue
    default: return error.localizedDescription
    }
    let path = (context.codingPath.map(\.stringValue) + [missing].compactMap { $0 }).joined(separator: ".")
    return "\(path): \(context.debugDescription)"
}

struct Catalog {
    var errors: [String] = []
    var releases: [Release: String] = [:]
    var owners: [String: Package] = [:]
    var files = 0
    var devices = 0

    mutating func check(_ root: URL) throws {
        let fm = FileManager.default
        var directory: ObjCBool = false
        if !fm.fileExists(atPath: root.appendingPathComponent("manifests").path, isDirectory: &directory) || !directory.boolValue {
            errors.append("manifests: missing catalog directory (keep manifests/.gitkeep when empty)")
        }
        // Inspect misplaced JSON as well, but leave examples and documentation out of the catalog.
        var walkErrors: [String] = []
        guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
            errorHandler: { url, error in walkErrors.append("\(url.lastPathComponent): \(error.localizedDescription)"); return true })
        else { throw CocoaError(.fileReadUnknown) }
        var entries: [(String, URL)] = []
        for case let url as URL in walk {
            let parts = Array(url.pathComponents.dropFirst(root.pathComponents.count))
            guard let first = parts.first else { continue }
            if [".git", ".build", ".github", "examples", "docs", "scripts"].contains(first) {
                walk.skipDescendants()
                continue
            }
            let path = parts.joined(separator: "/")
            let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            if info.isSymbolicLink == true {
                walk.skipDescendants()
                if first == "manifests" || url.pathExtension.lowercased() == "json" { errors.append("\(path): symbolic links are not catalog entries") }
                continue
            }
            if info.isDirectory == true { continue }
            if first == "manifests" && url.lastPathComponent == ".gitkeep" { continue }
            if first != "manifests" && url.pathExtension.lowercased() != "json" { continue }
            guard first == "manifests", parts.count == 3, url.pathExtension == "json",
                  !parts[1].hasPrefix("."), !url.lastPathComponent.hasPrefix(".") else {
                errors.append("\(path): expected manifests/<vendor>/<package>.json")
                continue
            }
            entries.append((path, url))
        }
        errors += walkErrors
        for (path, url) in entries.sorted(by: { $0.0 < $1.0 }) {
            files += 1
            do {
                let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
                guard let list = json as? [Any], !list.isEmpty else {
                    errors.append("\(path): expected a nonempty array for one package release")
                    continue
                }
                check(list, path: path, vendor: url.deletingLastPathComponent().lastPathComponent)
            } catch { errors.append("\(path): \(error.localizedDescription)") }
        }
    }

    mutating func check(_ list: [Any], path: String, vendor: String) {
        var ids = Set<String>()
        var release: Release?
        for (index, item) in list.enumerated() {
            devices += 1
            let field = "\(path) [\(index)]"
            guard let obj = item as? Object else { errors.append("\(field): expected a device object"); continue }
            do {
                _ = try JSONDecoder().decode(DeviceFields.self, from: JSONSerialization.data(withJSONObject: obj))
            } catch { errors.append("\(field).\(decodingIssue(error))") }
            func string(_ key: String, in object: Object) -> String? {
                guard let value = object[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return value
            }
            if (obj["schemaVersion"] as? NSNumber)?.stringValue != "1" || obj["schemaVersion"].map({ CFGetTypeID($0 as CFTypeRef) == CFBooleanGetTypeID() }) == true {
                errors.append("\(field).schemaVersion: expected version 1")
            }
            for key in ["name", "category"] where string(key, in: obj) == nil { errors.append("\(field).\(key): expected a nonempty string") }
            if let id = string("id", in: obj) {
                if let dot = id.lastIndex(of: "."), id[..<dot] == vendor, !id.hasSuffix(".") {
                    if !ids.insert(id).inserted { errors.append("\(field).id: duplicate device \(id)") }
                } else { errors.append("\(field).id: expected a device in vendor \(vendor)") }
            } else { errors.append("\(field).id: missing device ID") }
            for (key, required) in [("pins", ["label", "role"]), ("buses", ["kind"])] {
                guard let entries = obj[key] as? [Any] else { errors.append("\(field).\(key): expected an array"); continue }
                for (offset, item) in entries.enumerated() {
                    guard let entry = item as? Object else { errors.append("\(field).\(key)[\(offset)]: expected an object"); continue }
                    for k in required where string(k, in: entry) == nil {
                        errors.append("\(field).\(key)[\(offset)].\(k): expected a nonempty string")
                    }
                }
            }
            guard let code = obj["codeSource"] as? Object else { errors.append("\(field).codeSource: expected an object"); continue }
            if code["kind"] as? String == "none" { continue }
            guard code["kind"] as? String == "git" else { errors.append("\(field).codeSource.kind: expected git or none"); continue }
            if string("product", in: code) == nil { errors.append("\(field).codeSource.product: expected a Swift library product name") }
            if let privacy = code["isPrivate"], !(privacy is NSNull), CFGetTypeID(privacy as CFTypeRef) != CFBooleanGetTypeID() {
                errors.append("\(field).codeSource.isPrivate: expected a boolean")
            }
            let url = string("url", in: code), tag = string("tag", in: code)
            if url == nil { errors.append("\(field).codeSource.url: missing vendor repository") }
            if tag == nil { errors.append("\(field).codeSource.tag: missing release tag") }
            guard let url, let tag else { continue }
            let identity = Release(package: Package(vendor: vendor, repository: url), tag: tag)
            if let release, release != identity { errors.append("\(field).codeSource: all drivers must use the same repository and tag") }
            else { release = identity }
        }
        guard let release else { errors.append("\(path): no driver identifies the package repository and release tag"); return }
        if let other = releases.updateValue(path, forKey: release) { errors.append("\(path): release already declared in \(other)") }
        for id in ids {
            if let owner = owners[id], owner != release.package { errors.append("\(path): device \(id) belongs to another package") }
            else { owners[id] = release.package }
        }
    }
}

var catalog = Catalog()
do { try catalog.check(URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) }
catch { catalog.errors.append(error.localizedDescription) }
let summary = "Catalog: \(catalog.files) manifest(s), \(catalog.devices) device(s), \(catalog.errors.count) error(s)."
print(summary)
let messages = catalog.errors.sorted().map { $0.components(separatedBy: .controlCharacters).joined(separator: " ") }
for message in messages { print("Error: " + message) }
if let file = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"] {
    let details = messages.map { "    " + $0 }.joined(separator: "\n")
    let report = "### Catalog validation\n\n\(summary)\n\n\(details)\n"
    let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: file))
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(report.utf8))
    try handle.close()
}
exit(catalog.errors.isEmpty ? 0 : 1)
