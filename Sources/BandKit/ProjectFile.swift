import Foundation

/// The parts of a `.band` package the converter needs.
struct ProjectFile {
    let song: Data
    let key: Key?

    init(_ url: URL) throws {
        let package = Package(url)
        if let data = try package.file("Alternatives/000/ProjectData") {
            // GarageBand for Mac saves the song data as it is.
            song = data
            let details = package.propertyList("Alternatives/000/MetaData.plist")
            key = Key(tonic: details["SongKey"], mode: details["SongGenderKey"])
        } else if let archive = try package.file("projectData") {
            // GarageBand for iPhone and iPad wraps the song data in an archive. Songs from a Mac have one too, but
            // with an empty song in it. Getting here means that their own data is missing.
            if try package.file("Resources/ProjectInformation.plist") != nil { throw ConversionError.damaged }
            song = try Self.unwrap(archive)
            let details = package.propertyList("Output/metadata.plist")
            let prefix = "com_apple_garageband_metadata_"
            key = Key(tonic: details[prefix + "songKey"], mode: details[prefix + "songGender"])
        } else if FileManager.default.fileExists(atPath: url.path), !FileManager.default.isReadableFile(atPath: url.path) {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSURLErrorKey: url])
        } else {
            throw ConversionError.notASong
        }
    }

    /// Of the objects in the archive, the song is the block of data with the song signature.
    private static func unwrap(_ archive: Data) throws -> Data {
        if archive.starts(with: SongFile.signature) { return archive }
        let contents = try? PropertyListSerialization.propertyList(from: archive, format: nil)
        guard let objects = (contents as? [String: Any])?["$objects"] as? [Any] else {
            throw ConversionError.damaged
        }
        for object in objects {
            let data = object as? Data ?? (object as? NSDictionary)?["NS.data"] as? Data
            if let data, data.starts(with: SongFile.signature) { return data }
        }
        throw ConversionError.damaged
    }
}

/// The files of a song. A `.band` file is really a folder, but a song that was sent from an iPhone
/// or iPad can arrive as a zip file that's still called `.band`.
private struct Package {
    private let url: URL
    private let isFolder: Bool

    init(_ url: URL) {
        self.url = url
        isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    /// The contents of a file in the package. Nil if there is no such file.
    func file(_ path: String) throws -> Data? {
        guard isFolder else { return url.pathExtension.lowercased() == "band" ? unzip(path) : nil }
        let file = url.appending(path: path)
        return FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
    }

    func propertyList(_ path: String) -> [String: Any] {
        guard let data = try? file(path) else { return [:] }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] ?? [:]
    }

    /// Reads one file out of the zip, whether or not everything in there is inside one more folder.
    private func unzip(_ path: String) -> Data? {
        // macOS's tar reads zip files too. Its unzip would take brackets in the song's name as a search pattern.
        let tar = Process()
        let output = Pipe()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xqOf", url.path, "--include", "*\(path)"]
        tar.standardOutput = output
        tar.standardError = FileHandle.nullDevice
        guard (try? tar.run()) != nil else { return nil }
        // Songs are far smaller than this, but a zip can be made to unpack to more than fits in memory.
        let data = try? output.fileHandleForReading.read(upToCount: 200_000_000)
        tar.terminate()
        tar.waitUntilExit()
        return data
    }
}

private extension Key {
    init?(tonic: Any?, mode: Any?) {
        guard let tonic = tonic as? String, let first = tonic.first, Self.circleOfFifths.contains(first) else {
            return nil
        }
        self.init(tonic: tonic, isMinor: mode as? String == "minor")
    }
}
