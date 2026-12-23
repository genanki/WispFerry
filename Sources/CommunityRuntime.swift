// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import Darwin
import CryptoKit

/// This distribution uses an unmodified, versioned upstream release. No shared
/// prefix, system installation, shell command supplied by a user, or admin access.
enum CommunityRuntime {
    static let version = "0.4.0"
    static let source = URL(string: "https://github.com/athei/mach9/releases/download/v0.4.0/wine-v0.4.0-macos-arm64.tar.xz")!
    static let size = 131_698_496
    static let digest = "3b81aac9b93d5652872673b400769ec525f3bc2f1f7e2ec82c9f851d0a0db05d"
    static let components = [
        "lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine": "1feebbe2764cc3c759d7a7bf90a44235bef5d0a61488882836e980418e797b49",
        "bin/wineserver": "ecc19eaf814acea6f5b78dda11089062f6ea98059fa7c2f2f5e9a0932e464f0f",
        "lib/wine/aarch64-unix/ntdll.so": "2b7972a767126f85557915383a3c33ffaaac265441a4141d25267826176c8f11",
        "lib/wine/aarch64-unix/libarm64ecfex.so": "0a3e7ea4b76a3acc634993ec98f2ef7e4d52b3806a871856e8f808099577bc4b",
        "lib/wine/aarch64-unix/libwow64fex.so": "c271268b4e2ab2a227d6845678bb2020014d7d9f538dee53047c08458333ed5e",
        "lib/wine/aarch64-unix/compatdb.so": "30b8d032e20639c458aaeb692bf9fd8fa4fc6cb4fbf726188542b6ff1ed1c5d6",
        "lib/wine/aarch64-unix/winemac.so": "19c5ff04d31d2b5016b30bcba7b0793ab2805fb14c5aeaf9939498fe2d980f76",
        "lib/external/libvulkan_kosmickrisp.dylib": "e707e5e0a8891c91a13f8d52c9dfd6185d47167b6c339c61b9648077fa70f99f",
        "lib/wine/dxgi/dxmt/aarch64-windows/dxgi.dll": "7b964563c234abf4e03ca064f6590fcf51aae1289173703331efd9a185b84837",
        "lib/wine/dxgi/dxmt/aarch64-windows/d3d11.dll": "89119817edc2e7b152d6245d18d41ef6965cdede9cc8c75a6adeea79825fa02c",
        "lib/wine/dxgi/dxmt/aarch64-windows/d3d12.dll": "d3678cc1f5285194f39bfeb656c582b51b0b9374e260fc6da58b899396572de5",
        "lib/wine/dxgi/dxmt/aarch64-windows/d3d12core.dll": "0fed42f164d4d4c2d6c867a9fe0fe485ba22393865f41ae0b82fd596f909b36d",
        "lib/wine/i386-windows/winemine.exe": "b0789b49252d7e76a25c8fda57e2e1c23b874eb06e7777aec23550ed6e46dd35"
    ]

    static func folder(for root: URL) -> URL {
        root.deletingLastPathComponent().appendingPathComponent("Runtimes/mach9-\(version)-arm64", isDirectory: true)
    }

    static func valid(_ directory: URL) -> Bool {
        guard Disk.directory(directory) else { return false }
        let wine = directory.appendingPathComponent("bin/wine")
        let loader = directory.appendingPathComponent("lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine")
        guard wine.resolvingSymlinksInPath().path == loader.path,
              Disk.fm.isExecutableFile(atPath: wine.path),
              Disk.fm.isExecutableFile(atPath: directory.appendingPathComponent("bin/wineserver").path) else { return false }
        for (name, hash) in components {
            let file = directory.appendingPathComponent(name)
            guard file.resolvingSymlinksInPath().path == file.path,
                  let bytes = try? Disk.read(file, max: 96 * 1024 * 1024), bytes.hexDigest == hash else { return false }
        }
        return true
    }

    static func validateArchive(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha = SHA256()
        var length = 0
        while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            length += bytes.count
            guard length <= size else { throw mismatch }
            sha.update(data: bytes)
        }
        guard length == size, sha.finalize().map({String(format:"%02x", $0)}).joined() == digest else {
            throw mismatch
        }
    }

    private static let mismatch = SteamError.message("运行时校验不符，未安装。请检查网络后重试。")

    static func install(for rt: Runtime, status: @Sendable (String) async -> Void) async throws {
        let target = rt.engine
        guard target.path == folder(for: rt.root).path, rt.x64 == nil, Disk.regularFile(rt.policy) else {
            throw SteamError.message("未找到社区版运行配置。请从安装盘复制完整的应用。")
        }
        let parent = target.deletingLastPathComponent()
        try Disk.make(parent, under: rt.base)
        try Disk.make(rt.root, under: rt.base)
        let fd = try rt.lock()
        defer { close(fd) }
        await status("正在检查本地运行环境…")
        if valid(target) { return }
        if Disk.exists(target) {
            // Don't overwrite a live or unexpected installation. Preserve it for diagnosis.
            guard Disk.directory(target), try Disk.noOpenFiles([target], recursive: true) else {
                throw SteamError.message("现有运行环境可能还在使用。请退出社区版的游戏和 Steam 后重试。")
            }
        }
        let stage = parent.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        guard mkdir(stage.path, 0o700) == 0 else { throw Disk.unsafe }
        defer { try? Disk.fm.removeItem(at: stage) }
        let archive = stage.appendingPathComponent("wine.tar.xz")
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 60
        sessionConfig.timeoutIntervalForResource = 1200
        sessionConfig.httpCookieStorage = nil
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }
        await status("正在从 GitHub 下载 Mach9 \(version)（约 126 MiB）…")
        let (file, response) = try await session.download(from: source)
        defer { try? Disk.fm.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.scheme == "https" else {
            throw SteamError.message("无法从 GitHub 下载运行环境。请检查连接后重试。")
        }
        try Disk.fm.moveItem(at: file, to: archive)
        await status("正在验证下载文件的 SHA-256…")
        try validateArchive(archive)
        try Task.checkCancellation()
        await status("正在解压和检查运行组件…")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xf",archive.path,"-C",stage.path]
        tar.environment = ["PATH":"/usr/bin:/bin"]
        tar.standardInput = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()
        let next = stage.appendingPathComponent("wine", isDirectory: true)
        guard tar.terminationStatus == 0, valid(next) else {
            throw SteamError.message("运行环境解压或校验失败，请检查磁盘可用空间后重试。")
        }
        try Task.checkCancellation()
        var backup: URL?
        if Disk.exists(target) {
            guard Disk.directory(target), try Disk.noOpenFiles([target], recursive: true) else { throw Disk.unsafe }
            let saved = parent.appendingPathComponent("previous-\(UUID().uuidString)")
            try Disk.fm.moveItem(at: target, to: saved)
            backup = saved
        }
        do {
            try Disk.fm.moveItem(at: next, to: target)
        } catch {
            if let backup, !Disk.exists(target) { try? Disk.fm.moveItem(at: backup, to: target) }
            throw error
        }
    }
}

extension Runtime {
    /// A 32-bit Windows game shipped by the upstream runtime. No Steam account required.
    func demoGame() throws -> Process {
        guard CommunityRuntime.valid(engine) else { throw Disk.unsafe }
        let fd = try lock()
        defer { close(fd) }
        try GameMemory.checkStart()
        guard try !isActive() else {
            throw SteamError.message("请先退出社区版中的其他游戏和 Windows Steam。")
        }
        try prepare(options: [:])
        try step(["wineboot.exe","-u"], failure:"无法初始化社区版环境。")
        let game = try process([#"C:\windows\syswow64\winemine.exe"#])
        try game.run()
        return game
    }
}
