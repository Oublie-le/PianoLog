import Foundation

/// Work in an empty, isolated library. The ToneTest and WindowTest processes
/// then reopen these banks from disk just as a subsequent app launch would.
@main struct PackTest {
    static func main() throws {
        let env = ProcessInfo.processInfo.environment
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let destination = scratch.appendingPathComponent("instruments", isDirectory: true)
        precondition(env["PIANOLOG_INSTRUMENTS"] == destination.path)
        precondition(PianoTone.installedDirectory.path == destination.path && PianoTone.cacheDirectory == nil)
        precondition(PianoTone.allCases.filter(\.available) == [.system])
        let source = URL(fileURLWithPath: env["PIANOLOG_PACKS"]!, isDirectory: true)
        let catalog = try BankCache.packs(resources: scratch).sorted { $0.value.size < $1.value.size }
        precondition(catalog.count == 6)
        func install(_ url: URL, _ bank: String) throws {
            var previous = 0.0
            let result = try BankCache.install(pack: url, resources: scratch, destination: destination) { p, name in
                precondition(name == bank && p >= previous && p <= 1)
                previous = p
            }
            precondition(previous == 1 && result == bank)
        }
        let first = catalog[0]
        let renamed = scratch.appendingPathComponent("My Piano.pianopack")
        let broken = scratch.appendingPathComponent("Corrupt.pianopack")
        let original = source.appendingPathComponent(first.value.filename)
        try FileManager.default.copyItem(at: original, to: renamed)
        var damaged = try Data(contentsOf: renamed)
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: broken, options: .withoutOverwriting)
        func reject(_ file: URL) {
            do {
                try install(file, first.key)
                preconditionFailure("Invalid pack was accepted")
            } catch { /* expected */ }
        }
        reject(broken)
        let truncated = scratch.appendingPathComponent("Incomplete.pianopack")
        try damaged.prefix(4096).write(to: truncated, options: .withoutOverwriting)
        reject(truncated)
        precondition(!FileManager.default.fileExists(atPath: destination.path))
        var installed = Set<String>()
        for (name, pack) in catalog {
            let url = source.appendingPathComponent(pack.filename)
            try install(installed.isEmpty ? renamed : url, name)
            installed.insert(name)
            PianoTone.reload()
            for tone in PianoTone.allCases {
                precondition(tone.available == (tone == .system || installed.contains(tone.resource)))
            }
            let decoded = destination.appendingPathComponent(name + ".bank")
            let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
            let before = try decoded.resourceValues(forKeys: key).fileResourceIdentifier
            try install(url, name)
            if name == first.key { reject(broken) }
            let after = try decoded.resourceValues(forKeys: key).fileResourceIdentifier
            precondition(before?.isEqual(after) == true, "Duplicate import replaced a verified bank")
            let files = try FileManager.default.contentsOfDirectory(atPath: destination.path)
            precondition(Set(files) == Set(installed.map { $0 + ".bank" }))
            print("PASS", name, "selective install, progress, reuse")
        }
        precondition(PianoTone.soft.url != nil && PianoTone.concert.url == PianoTone.soft.url)
        print("PASS renamed, corrupt and incomplete packs, six banks and seven sampled presets")
    }
}
