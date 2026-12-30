import Foundation

/// Feed this tool the unpacked release resources or a development fixture.
@main struct RestoreTest {
    static func main() throws {
        let args = CommandLine.arguments
        precondition(args.count == 3)
        let resources = URL(fileURLWithPath:args[1],isDirectory:true)
        let target = URL(fileURLWithPath:args[2],isDirectory:true)
        var last = 0.0
        try BankCache.restore(resources:resources,destination:target) { p, _ in
            precondition(p >= last && p <= 1)
            last = p
        }
        precondition(last == 1)
        let paths = try FileManager.default.contentsOfDirectory(at:target,includingPropertiesForKeys:nil)
            .filter { $0.pathExtension == "bank" }
        precondition(paths.count == 6)
        let original = try paths.map { try $0.resourceValues(forKeys:[.fileResourceIdentifierKey]).fileResourceIdentifier }
        try BankCache.restore(resources:resources,destination:target) { _, _ in }
        for (i, path) in paths.enumerated() {
            let id = try path.resourceValues(forKeys:[.fileResourceIdentifierKey]).fileResourceIdentifier
            precondition(id?.isEqual(original[i]) == true)
        }
        print("PASS six banks, monotonic progress, reuse verified files")
    }
}
