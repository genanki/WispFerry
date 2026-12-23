// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import Darwin

extension SessionChecks {
    static func libraryChecks() throws {
        let fm = FileManager.default
        // Foundation can shorten /private/var to /var on macOS. Resolve
        // every component before running the no-symlink checks.
        guard let physical = realpath(fm.temporaryDirectory.path, nil) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { free(physical) }
        let root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
            .appendingPathComponent("WispFerry-Tests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        let steamRoot = root.appendingPathComponent("WispFerry Community/Steam")
        let engine = CommunityRuntime.folder(for: steamRoot)
        expect(engine.path == root.path + "/WispFerry Community/Runtimes/mach9-\(CommunityRuntime.version)-arm64",
               "the community runtime lives outside the writable game prefix")
        try fm.createDirectory(at: engine, withIntermediateDirectories: true)
        expect(!CommunityRuntime.valid(engine), "an empty runtime is never marked ready")
        let archive = root.appendingPathComponent("incomplete.tar.xz")
        try Data("truncated".utf8).write(to: archive)
        expect((try? CommunityRuntime.validateArchive(archive)) == nil,
               "a truncated runtime download is rejected before extraction")
        let options = GameOptions.defaults(for: Game.wukongBenchmark)
        expect(!options.needsSeparateSession(Game.wukongBenchmark) &&
               options.renderer(for: Game.wukongBenchmark) == .standard,
               "the community build selects only the installed runtime")

        let library = Library(steam: root)
        try fm.createDirectory(at: library.common("Example"), withIntermediateDirectories: true)
        let file = library.apps.appendingPathComponent("appmanifest_42.acf")
        func manifest(_ transfer: String) throws {
            let text = """
            "AppState"
            {
                "appid" "42"
                "name" "Example"
                "installdir" "Example"
                "StateFlags" "4"
                "buildid" "7"
                \(transfer)
            }
            """
            try Data(text.utf8).write(to: file, options: .atomic)
        }
        try manifest("")
        let launch = try library.play(42)
        expect(library.scan().map(\.id) == [42] && launch == ["-applaunch", "42"],
               "a ready game produces a launch request without starting Steam")
        try manifest(#""BytesToDownload" "100" "BytesDownloaded" "62""#)
        expect(library.game(42)?.transfer?.phase == .download && !library.clearForSwitch(),
               "a download in progress blocks switching")
        try manifest(#""BytesToDownload" "100" "BytesDownloaded" "100" "BytesToStage" "20" "BytesStaged" "8""#)
        expect(library.game(42)?.transfer?.phase == .staging && (try? library.play(42)) == nil,
               "decompression still blocks play after download finishes")
        try manifest(#""BytesToStage" "20" "BytesStaged" "20""#)
        expect(library.clearForSwitch(), "completed installation is idle")
        let log = root.appendingPathComponent("logs/cloud_log.txt")
        try fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: false)
        let date = Date(timeIntervalSince1970: 1_705_320_000)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let prefix = "[\(fmt.string(from: date))] [AppID 42] "
        let upload = prefix + "Starting sync (up)\n"
        try Data(upload.utf8).write(to: log)
        expect((try? library.requireCloudIdle(now: date)) == nil, "a pending cloud upload blocks cleanup")
        try Data((upload + prefix + "Upload complete, result OK\n").utf8).write(to: log)
        try library.requireCloudIdle(now: date)
        print("PASS completed cloud upload releases the guard")
        try GameMemory.checkStart(1)
        expect((try? GameMemory.checkStart(4)) == nil && (try? GameMemory.checkStart(nil)) == nil,
               "critical or unknown memory pressure pauses new launches")
        func run(_ code: UInt32) -> GameExits.Run {
            GameExits.Run(path: "example/game.exe", start: date, end: date.addingTimeInterval(60), code: code)
        }
        expect(!run(0).suggestsRendererChange && !run(0xc0000135).suggestsRendererChange
               && run(0x887a0005).suggestsRendererChange,
               "normal exit and missing dependencies do not trigger a renderer change")
    }
}
