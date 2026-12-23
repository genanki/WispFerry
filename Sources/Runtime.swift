// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import Darwin

// Keep storage independent of both the installation path and the filename
// chosen by Finder. Child environments derive their roots from this directory.
enum Edition {
    static let name = "WispFerry Community"
    static let storageName = "WispFerry Community"
}

enum GameMemory {
    static let setting = "Steam.emergencyMemory"
    static var requestedPolicy:String {UserDefaults.standard.bool(forKey:setting) ? "guard":"warn"}

    static func pressure() -> Int32? {
        var level:Int32 = 0
        var size = MemoryLayout.size(ofValue:level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level",&level,&size,nil,0)==0,
              size==MemoryLayout<Int32>.size else {return nil}
        return level
    }

    // A missing reading is not evidence that memory is available. Only a
    // new game launch is gated. Steam itself and returning to a game still work.
    static func checkStart(_ level:Int32? = pressure()) throws {
        switch level {
        case 1: return
        case 2,4: throw SteamError.message("Mac 内存紧张，已暂停启动新游戏。请先保存并退出占用内存较多的程序，再点击开始游戏。")
        default: throw SteamError.message("暂时无法确认 Mac 内存压力，未启动新游戏。请稍后重试。")
        }
    }
}

struct Runtime: Sendable {
    let base: URL
    let root: URL
    let engine: URL
    let policy: URL
    var x64: X64Session? = nil
    var largeImageEngine: URL? = nil
    // The separate Rosetta benchmark prefix is kept in place across
    // upgrades. Only the fixed Steam directory is shared with other hosts.
    var benchmarkOwner: URL? = nil
    var appleOwner: URL? = nil
    var apple11Requested = false
    var showFPS = false
    var sharedRoot:URL {
        if let appleOwner {return appleOwner}
        if let benchmarkOwner {return benchmarkOwner}
        return largeImageEngine==nil ? root:root.deletingLastPathComponent()
    }
    var bundledLarge:URL {engine.deletingLastPathComponent().appendingPathComponent("large")}
    var bundledRosetta:URL {engine.deletingLastPathComponent().appendingPathComponent("rosetta")}
    var bundledApple11:URL {engine.deletingLastPathComponent().appendingPathComponent("apple11")}
    var apple11Root:URL {benchmarkRoot.deletingLastPathComponent().appendingPathComponent("AppleDX11")}
    var benchmarkRoot:URL {
        let parent=sharedRoot.lastPathComponent=="Steam" ? sharedRoot.deletingLastPathComponent():sharedRoot
        return parent.appendingPathComponent("IntelQA16")
    }
    var hasBenchmarkHost:Bool {hasDesktopHost(bundledRosetta)}
    func hasDesktopHost(_ host:URL) -> Bool {
        guard Disk.directory(host),
              host.appendingPathComponent("bin/wine").resolvingSymlinksInPath().path ==
                host.appendingPathComponent("lib/wine/x86_64-unix/wine").path else {return false}
        return ["bin/wineserver","lib/wine/x86_64-unix/wine","lib/wine/x86_64-unix/ntdll.so",
                "lib/wine/x86_64-unix/winemetal.so","lib/dxmt/x86_64-windows/d3d12core.dll",
                "lib/dxmt/x86_64-windows/d3d11.dll"].allSatisfy {
            let f=host.appendingPathComponent($0)
            return f.resolvingSymlinksInPath().path==f.path &&
                ($0.hasSuffix(".dll") ? Disk.fm.isReadableFile(atPath:f.path):Disk.fm.isExecutableFile(atPath:f.path))
        }
    }
    var hasLargeHost:Bool {
        let paths=["bin/wine4k","bin/wineserver","lib/wine/aarch64-unix/wb-large",
                   "lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine"]
        return Disk.directory(bundledLarge) && paths.allSatisfy {
            let file=bundledLarge.appendingPathComponent($0)
            return file.resolvingSymlinksInPath().path==file.path && Disk.fm.isExecutableFile(atPath:file.path)
        }
    }
    static var installed: Runtime {
        let home = Disk.fm.homeDirectoryForCurrentUser
        let resources = Bundle.main.resourceURL!
        return Runtime(base:home, root:home.appendingPathComponent("Library/Application Support/\(Edition.storageName)/Steam"),
                       engine:resources.appendingPathComponent("mach"),
                       policy:resources.appendingPathComponent("Steam.sb"))
    }
    var prefix: URL {root.appendingPathComponent(x64 == nil ? "prefix":"prefix-x64")}
    var peer: URL {root.appendingPathComponent(x64 == nil ? "prefix-x64":"prefix")}
    var binaryRoot: URL {
        if appleOwner != nil {return bundledApple11}
        if let largeImageEngine {return largeImageEngine}
        if benchmarkOwner != nil {return bundledRosetta}
        return x64 == nil ? engine : engine.deletingLastPathComponent().appendingPathComponent("intel")
    }
    var suffix: String {x64 == nil ? "" : "-x64"}
    var library: Library {
        Library(steam:sharedRoot.appendingPathComponent("prefix/drive_c/Program Files (x86)/Steam"))
    }
    var client: URL {library.steam.appendingPathComponent("Steam.exe")}
    var installer: URL {root.appendingPathComponent("SteamSetup.exe")}
    var profiles: Profiles {Profiles(root:root,showFPS:showFPS)}
    static let steamPath = #"C:\Program Files (x86)\Steam\Steam.exe"#
    var present: Bool {Disk.directory(library.steam) && Disk.exists(client)}

    enum Action: Sendable, Equatable {
        case install, repair, open, library, downloads, fallout, benchmark, store(UInt32), manage(UInt32), game(UInt32), applyDisplay
    }
    func verify() throws {
        guard present else {throw SteamError.message("未找到 Windows Steam，请先安装。")}
        try Valve.client(Disk.read(client, max:64*1024*1024))
    }
    func prepare(options:[UInt32:GameOptions], reusing cache:PreparedGames = [:]) throws {
        if appleOwner != nil {try verifyApple11()}
        guard Disk.directory(binaryRoot), Disk.fm.isExecutableFile(atPath:binaryRoot.appendingPathComponent("bin/wine").path),
              Disk.exists(policy), Disk.fm.isExecutableFile(atPath:"/usr/bin/sandbox-exec") else {
            throw SteamError.message("运行组件不完整，请重新安装 \(Edition.name)。")
        }
        try Disk.make(root, under:base)
        for path in ["prefix","home","tmp"] {
            try Disk.make(root.appendingPathComponent(path+suffix), under:root)
        }
        if let x64 {
            if appleOwner==nil {try Disk.make(x64.cache(root),under:root)}
            return
        }
        try Disk.make(root.appendingPathComponent("cache/vkd3d-3.2"),under:root)
        try configureGames(library.scan(),reusing:cache,overrides:options)
    }
    private func metalCache() throws -> String {
        var buf = [CChar](repeating:0,count:4096)
        let n = confstr(_CS_DARWIN_USER_CACHE_DIR,&buf,buf.count)
        guard n > 1 && n <= buf.count, let resolved = realpath(buf,nil) else {throw Disk.unsafe}
        defer {free(resolved)}
        let path = String(cString:resolved)
        guard path.hasPrefix("/private/var/folders/") else {throw Disk.unsafe}
        return path
    }
    func process(_ args: [String], server: Bool = false, steam: Bool = false) throws -> Process {
        let cwd = steam ? library.steam : root
        guard Disk.directory(prefix), Disk.directory(cwd), Disk.directory(binaryRoot) else {throw Disk.unsafe}
        if steam && x64 != nil {try checkSharedClient(create:false)}
        let engine=binaryRoot
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/sandbox-exec")
        p.currentDirectoryURL = cwd
        p.arguments = [
            "-D","ROOT=\(root.path)", "-D","ENGINE=\(engine.path)",
            "-D","PEER=\(peer.path)", "-D","SHARED=\(library.steam.path)",
            "-D","SOCKETS=/private/tmp/.wine-\(getuid())","-D","CACHE=\(try metalCache())",
            "-D","USER_HOME=\(Disk.fm.homeDirectoryForCurrentUser.path)","-f",policy.path,
            engine.appendingPathComponent(server ? "bin/wineserver":(largeImageEngine==nil ? "bin/wine":"bin/wine4k")).path
        ] + args
        p.environment = [
            "USER":NSUserName(), "LOGNAME":NSUserName(), "LANG":"zh_CN.UTF-8",
            "HOME":root.appendingPathComponent("home"+suffix).path, "TMPDIR":root.appendingPathComponent("tmp"+suffix).path + "/",
            "PATH":"\(engine.path)/bin:/usr/bin:/bin", "WINEPREFIX":prefix.path,
            "WINEDEBUG":"-all","WINEDLLOVERRIDES":"winemenubuilder.exe=;winedbg.exe="
        ]
        if steam {
            // Set once for this Steam session, including children launched
            // directly from the Steam UI after the launcher has quit.
            p.environment?["WINBRIDGE_MEMORY_POLICY"] = GameMemory.requestedPolicy
        }
        if let x64 {
            if args.first == "wineboot.exe" {
                // Initialize the isolated registry without the Wine update
                // dialog. The session fully exits before graphics are enabled.
                p.environment?["WINEDLLOVERRIDES"]="winemenubuilder.exe=;winedbg.exe=;mscoree=;mshtml=;winemac.drv=;winex11.drv=;winewayland.drv="
            }
            if steam {
                let playing=args.dropFirst().starts(with:["-applaunch",String(x64.id)])
                p.environment?.merge(x64.environment(root,launchingGame:playing)) { _,new in new }
            }
        } else {
            p.environment?["WINEMSYNC"]="1"
            p.environment?["FEX_HARDWARE_TSO"]="1"
            p.environment?["VKD3D_SHADER_CACHE_PATH"]=root.appendingPathComponent("cache/vkd3d-3.2").path
            p.environment?["WINE_COMPATDB_FILE"]=profiles.file.path
        }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        if appleOwner != nil {
            guard largeImageEngine==nil,benchmarkOwner==nil,let x64,root.path==apple11Root.path else {throw Disk.unsafe}
            if steam,args.dropFirst().first=="-applaunch" {
                guard apple11Requested,args==[Self.steamPath,"-applaunch",String(x64.id)] else {throw Disk.unsafe}
            }
            // configureApple11 revalidates the selected image at launch.
            try configureApple11(p,steam:steam,args:args)
            return p
        }
        if largeImageEngine != nil {
            guard x64?.id == Game.wukongBenchmark,root.lastPathComponent=="large-images" else {throw Disk.unsafe}
            guard engine.path==bundledLarge.path && hasLargeHost else {throw Disk.unsafe}
            p.environment?["WINESERVER"]=engine.appendingPathComponent("bin/wineserver").path
            p.environment?["WINE_4K_PAGES"]="1"
            p.environment?["WB_LARGE_IMAGES"]="1"
            p.environment?["WINEMSYNC"]="1"
            p.environment?["GRAPHICS_BACKEND"]="mullion"
            p.environment?["FEX_HARDWARE_TSO"]="0"
        }
        if benchmarkOwner != nil {
            guard largeImageEngine==nil, x64?.id==Game.wukongBenchmark, root.path==benchmarkRoot.path,
                  engine.path==bundledRosetta.path, hasBenchmarkHost else {throw Disk.unsafe}
            p.environment?["WINESERVER"]=engine.appendingPathComponent("bin/wineserver").path
            p.environment?["WINEMSYNC"]="1"
            p.environment?["GRAPHICS_BACKEND"]="dxmt"
            p.environment?["DXMT_RUNTIME_DIR"]=engine.appendingPathComponent("lib/dxmt").path
        }
        return p
    }
    // Only the wait helper may be cancelled. Never signal a Wine server or game.
    func waitForIdle(seconds: Double) throws -> Bool {
        // A new server already holds the prefix lock before its first registry
        // flush. Missing system.reg does not imply an idle first installation.
        guard Disk.directory(prefix) else {throw Disk.unsafe}
        let proc = try process(["-w"], server:true)
        let done = DispatchSemaphore(value:0)
        proc.terminationHandler = { _ in done.signal() }
        try proc.run()
        if done.wait(timeout:.now() + seconds) == .timedOut && proc.isRunning {
            proc.terminate()
            return false
        }
        guard proc.terminationStatus == 0 else {throw SteamError.message("无法确认 Windows Steam 的运行状态。")}
        return true
    }
    func step(_ args:[String], failure:String) throws {
        let command = try process(args)
        let done = DispatchSemaphore(value:0)
        command.terminationHandler = {_ in done.signal()}
        try command.run()
        guard done.wait(timeout:.now()+180) == .success, command.terminationStatus == 0 else {
            throw SteamError.message(failure)
        }
    }
    var displayMarker:URL {root.appendingPathComponent("screen"+suffix+".txt")}
    func matchesDisplay(_ mode:ScreenMode,highDensity:Bool) -> Bool {
        let expected=Data("retina-v1:\(mode.dpi(highDensity:highDensity))\n".utf8)
        return (try? Disk.read(displayMarker,max:64)) == expected
    }
    func display(_ mode: ScreenMode, highDensity:Bool, force:Bool) throws {
        let dpi = mode.dpi(highDensity:highDensity)
        let signature = Data("retina-v1:\(dpi)\n".utf8)
        if !force, matchesDisplay(mode,highDensity:highDensity) {return}
        for cmd in mode.commands(highDensity:highDensity) {
            try step(cmd, failure:"显示设置未完整写入，请退出 Windows Steam 后重试。")
        }
        guard try waitForIdle(seconds:35) else {throw SteamError.message("显示切换仍在等待退出，请稍后重试。")}
        try Disk.replace(signature,displayMarker)
    }
    func install() async throws {
        guard x64 == nil else {throw Disk.unsafe}
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 120
        config.httpCookieStorage = nil
        let session = URLSession(configuration:config)
        defer { session.finishTasksAndInvalidate() }
        let (temp, response) = try await session.download(from:Valve.download)
        defer {try? Disk.fm.removeItem(at:temp)}
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.url?.scheme == "https" else { throw SteamError.message("未能从 Valve 下载安装包，请检查网络。") }
        let package = try Disk.read(temp.resolvingSymlinksInPath(), max:16*1024*1024)
        try Valve.setup(package)
        try Disk.replace(package, installer)
        try Valve.setup(Disk.read(installer,max:16*1024*1024))
        try step([installer.path,"/S"],failure:"Steam 安装器未完成，请检查磁盘空间后重试。")
        try verify()
    }
    func command(_ action:Action, options:[UInt32:GameOptions]=[:]) throws -> [String] {
        var args = [Self.steamPath]
        switch action {
        case .install, .repair: args += ["-language", "schinese"]
        case .downloads: args.append("steam://nav/downloads")
        case .fallout: args.append("steam://nav/games/details/377160")
        case .benchmark: args.append("steam://store/3132990")
        case .store(let id):
            guard library.game(id) != nil else {throw SteamError.message("游戏已从本地库移除。")}
            args.append("steam://store/\(id)")
        case .manage(let id):
            guard library.game(id) != nil else {throw SteamError.message("游戏已从本地库移除。")}
            args.append("steam://nav/games/details/\(id)")
        case .game(let id):
            if appleOwner != nil {
                guard apple11Requested,x64?.id==id,x64?.apple11Executable != nil else {throw Disk.unsafe}
            }
            args += try library.play(id)
            if benchmarkOwner != nil {
                guard id==Game.wukongBenchmark, x64?.id==id else {throw Disk.unsafe}
                let settings=options[id] ?? .defaults(for:id)
                args.append(settings.benchmarkGraphics.argument)
            }
        case .open, .library, .applyDisplay: args.append("steam://open/games")
        }
        return args
    }
    // An already running client passes its own environment to games. A new
    // helper cannot change that policy. Only a cold start writes this marker.
    var memorySession:URL {root.appendingPathComponent("steam-memory"+suffix+".txt")}
    func matchesMemorySession(_ requested:String) -> Bool {
        guard let bytes=try? Disk.read(memorySession,max:16) else {return false}
        return bytes==Data(requested.utf8)
    }

    @discardableResult
    func send(_ args:[String],restoring:ClientWindows.Executables?=nil,
              expectedBuild:InstalledBuild?=nil) throws -> Date {
        try verify()
        let ids=try steamWindows.inspect()
        let host=try clientHost(ids)
        if let restoring {
            guard restoring.canRestore(try steamWindows.inspect()) else {
                throw SteamError.message("Steam 正在切换窗口，请稍后再试。")
            }
        }
        if host.appleOwner != nil, host.binaryRoot.path != bundledApple11.path,
           args.starts(with:[Self.steamPath,"-applaunch"]) {
            throw SteamError.message("请先从 Steam 菜单退出旧版客户端，再从 \(Edition.name) 启动游戏。")
        }
        let command = try host.process(args, steam:true)
        guard let policy=command.environment?["WINBRIDGE_MEMORY_POLICY"] else {throw Disk.unsafe}
        if !ids.running, args != [Self.steamPath,"-shutdown"] {
            guard restoring == nil, try !steamWindows.inspect().running else {throw SteamQuitRequest.changed}
            try Disk.replace(Data(policy.utf8),memorySession)
        }
        if args.starts(with:[Self.steamPath,"-applaunch"]) {
            if policy == "guard" {
                guard host.binaryRoot.path == engine.path || host.binaryRoot.path == bundledRosetta.path ||
                      (host.appleOwner != nil && host.binaryRoot.path == bundledApple11.path) else {
                    throw SteamError.message("当前 Steam 会话不支持紧急内存保护。请先在 Windows Steam 菜单中退出，再从新版 \(Edition.name) 打开。")
                }
            }
            if let expectedBuild {
                guard args.dropFirst(2).first==String(expectedBuild.id) else {throw Disk.unsafe}
                if ids.running {
                    guard matchesMemorySession(policy),ids.canRestore(try steamWindows.inspect()) else {
                        throw SteamQuitRequest.changed
                    }
                }
                try expectedBuild.requireCurrent(in:library)
            }
            try GameMemory.checkStart()
        }
        let submitted=Date()
        try command.run()
        // The updater can hand off to a new x64 client and return a nonzero
        // status. Creating a process is not evidence that login or play succeeded.
        Thread.sleep(forTimeInterval:0.35)
        if !command.isRunning && command.terminationStatus != 0 && command.terminationStatus != 254 {
            throw SteamError.message("Windows Steam 没有正常启动，请稍后重试或修复客户端。")
        }
        return submitted
    }
    func launch(_ action:Action, options:[UInt32:GameOptions], mode:ScreenMode, highDensity:Bool,
                reusing cache:PreparedGames = [:],liveGameClient:ClientWindows.Executables?=nil,
                history:DX11History?=nil,expectedBuild:InstalledBuild?=nil) async throws -> String {
        if appleOwner != nil {
            if case .game(let id)=action {
                guard apple11Requested,x64?.id==id else {throw Disk.unsafe}
            } else {
                // Navigation can address a live client after opt-out, but
                // must never prepare or restart this host on its own.
                guard let liveGameClient else {throw SteamQuitRequest.changed}
                if case .manage=action {await presentLibrary(liveGameClient)}
                try send(command(action),restoring:liveGameClient)
                return "已将请求交给 Windows Steam。"
            }
        }
        // Steam may finish unpacking a launcher or repair missing files
        // without a build number change. Recheck just the requested title.
        var reusable=cache
        if case .game(let id)=action {reusable=cache.filter {$0.key.id != id}}
        try prepare(options:options,reusing:reusable)
        // send() still verifies Valve's client, the loaded engine and the
        // same live processes after preparation. A changed PID cancels play.
        var idle = liveGameClient == nil ? try waitForIdle(seconds:0.55) : false
        if appleOwner != nil && liveGameClient==nil && !idle {throw SteamQuitRequest.changed}
        switch action {
        case .install, .repair:
            guard idle else {throw SteamError.message("请先在 Windows Steam 菜单选择退出，再开始安装或修复。")}
            if case .install = action, present {throw SteamError.message("本机已安装 Windows Steam。")}
            try await install()
            idle = try waitForIdle(seconds:35)
            guard idle else {throw SteamError.message("安装器正在退出，请稍后点击打开 Steam。")}
        case .applyDisplay:
            if !idle {
                if !library.scan().isEmpty {try requireSwitchIdle()}
                try send([Self.steamPath,"-shutdown"])
                idle = try waitForClientShutdown()
                guard idle else {throw SteamError.message("仍有游戏或客户端在运行。请正常退出后重试，未强制关闭进程。")}
            }
        default: break
        }
        if liveGameClient==nil {try verify()}
        if x64 != nil {
            try setupSharedClient(idle:idle)
            if idle,appleOwner != nil {try prepareApple11Alias()}
        }
        if idle {
            let force: Bool
            switch action { case .install, .repair, .applyDisplay: force = true; default: force = false }
            let leavingStandard = x64==nil && matchesDisplay(.standard,highDensity:false) &&
                mode.dpi(highDensity:highDensity)>96
            try display(mode, highDensity:highDensity, force:force)
            if leavingStandard {
                try configureGames(library.scan(),reusing:reusable,overrides:options)
            }
        }
        let args=try command(action,options:options)
        if case .manage=action,!idle {await presentLibrary(try steamWindows.inspect())}
        if let x64, idle {try Disk.replace(x64.record,sessionFile)}
        let submitted=try send(args,restoring:liveGameClient,expectedBuild:expectedBuild)
        if case .game(let id)=action,appleOwner != nil,let path=applePlayerPath,
           let game=library.game(id),game.ready,InstalledBuild(game)==expectedBuild,var history {
            // Never resubmit a successful request if storage fails.
            do {try history.record(game,path:path,since:submitted)}
            catch {return "启动请求已发送，未能保存本次启动记录。"}
        }
        if idle, x64 != nil, !Disk.exists(prefix.appendingPathComponent("drive_c/Program Files (x86)/Common Files/Steam/SteamService.exe")) {
            return "请在 Steam 窗口登录。如果出现「Steam 服务错误」，请在该窗口选择「安装服务」。"
        }
        switch action {
        case .game: return "已请求 Steam 启动。首次运行可能需要安装游戏组件。"
        case .install, .repair: return "请等待 Steam 更新，随后在 Steam 窗口登录。"
        case .applyDisplay: return "设置已应用，正在重新打开 Windows Steam。"
        default: return "已将请求交给 Windows Steam。"
        }
    }
}
