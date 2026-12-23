import AppKit
import Foundation

struct CheckFailure: LocalizedError {
    let errorDescription: String?
    init(_ detail: String) { errorDescription = detail }
}

func check(
    _ truth: @autoclosure () throws -> Bool, _ reason: String, file: StaticString = #fileID, line: UInt = #line
) throws {
    if try !truth() { throw CheckFailure("\(file):\(line) \(reason)") }
}

func rejects(_ reason: String, _ action: () throws -> Void) throws {
    do { try action() } catch { return }
    throw CheckFailure(reason)
}

@main struct Runner {
    @MainActor static func main() async {
        do {
            guard CommandLine.arguments.count == 2 else { throw CheckFailure("Run Scripts/test.sh") }
            let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
                .resolvingSymlinksInPath()
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            try runFLACReaderTests()
            try runFLACRepairTests()
            try runAudioAnalysisTests(in: root.appendingPathComponent("codec-tests"))
            print("PASS FLAC parsing, missing fields, checksums and audio features")
            let fixtures = try TestFolders(root.appendingPathComponent("fixtures"))
            try fixtures.testStorage()
            print("PASS scan, offline index, Unicode export, verified transfer and correction")
            try await testMixes()
            try await testCatalogue()
            print("PASS filters, recording selection, local moods and discovery")
            try await fixtures.testEditor()
            print("PASS native editor, offline and rescan behavior")
            try await renderScreens(root.appendingPathComponent("screens"), fixtures: fixtures)
            print("PASS native SwiftUI previews")
        } catch {
            FileHandle.standardError.write(Data(("FAIL \(error.localizedDescription) \(error)\n").utf8))
            exit(1)
        }
    }
}
