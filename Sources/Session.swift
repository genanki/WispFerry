// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Darwin
import Foundation
import AppKit

/// One x64 Steam session inherits one graphics configuration. Never pretend a
/// second invocation of Steam.exe changed the environment of its first process.
struct X64Session: Equatable, Codable, Sendable {
    let id: UInt32
    let metal3: Bool
    let hud: Bool
    let fps: TargetRate
    // Older session records have no compact display. Leave the field absent
    // for both the disabled state and the explicit, full diagnostic HUD.
    let fpsOnly: Bool?
    let apple11Executable: String?

    init(id:UInt32, options:GameOptions, showFPS:Bool=false, apple11Executable:String?=nil) {
        self.id = id
        self.apple11Executable=apple11Executable
        metal3 = apple11Executable==nil && options.renderer(for:id) == .metal3
        hud = options.hud || showFPS
        fpsOnly = showFPS && !options.hud ? true : nil
        fps = options.fps
    }

    func cache(_ root:URL) -> URL {
        // Do not replay pipelines compiled with the old sampler path or
        // another Wine engine. Keep the previous cache intact for rollback.
        let version = id == Game.wukongBenchmark && root.lastPathComponent == "IntelQA16"
            ? "mullion-744b3941-wb6" : "mullion-0.5.1"
        return root.appendingPathComponent("cache/x64/\(version)/\(id)/\(metal3 ? "metal3":"auto")")
    }
    func environment(_ root:URL, launchingGame:Bool=true) -> [String:String] {
        var values = [String:String]()
        if apple11Executable==nil {
            values["MULLION_SHADER_CACHE_PATH"]=cache(root).path
            if metal3 {values["MULLION_D3D12_METAL4"]="0"}
            if fps != .game {values["MULLION_CONFIG"]="d3d11.preferredMaxFrameRate=\(fps.rawValue);d3d12.preferredMaxFrameRate=\(fps.rawValue);"}
        }
        if hud && (fpsOnly != true || launchingGame) {
            values["MTL_HUD_ENABLED"]="1"
            if fpsOnly==true {
                values["MTL_HUD_ELEMENTS"]="fps"
                values["MTL_HUD_ALIGNMENT"]="topright"
            }
        }
        return values
    }
    var record:Data {
        get throws {try JSONEncoder().encode(self)}
    }
}

struct SessionChange: LocalizedError, Identifiable, Sendable {
    let id: UInt32
    let x64: Bool
    var large: Bool = false
    var displayOnly:Bool = false
    var standard:Bool = false
    var handoff:DX11Handoff?
    var title: String {"重新打开 Steam 以启动游戏？"}
    var errorDescription: String? {
        if let handoff {
            if handoff.from==handoff.to && handoff.source==handoff.destination {
                return "Steam 将在空闲时重启以应用新设置。你可能需要重新登录。"
            }
            return "本次启动会使用单独的本地存档和设置。请先确认 Steam 云同步已完成。Steam 只会在空闲时重启，可能需要重新登录。"
        }
        return "这款游戏需要重新打开 Windows Steam。请先保存并退出其他游戏，等待下载完成。Steam 可能需要你重新登录。"
    }
}

extension InstalledBuild {
    /// A Steam update can finish during the confirmation prompt or shutdown
    /// without changing the executable's path. Re-read the manifest at each boundary.
    @discardableResult
    func requireCurrent(in library:Library) throws -> Game {
        guard let game=library.game(id), game.ready, InstalledBuild(game)==self else {
            throw SteamError.message("游戏安装信息已变化，已暂停启动。请等 Steam 完成更新后重新点击开始游戏。")
        }
        return game
    }
}

/// A restart prompt is valid only for this installation, client and pair of environments.
struct DX11Handoff: Sendable {
    let owners:ClientWindows.Executables
    let from,to:URL
    let source,destination:X64Session?
    let build:InstalledBuild

    init(_ ids:ClientWindows.Executables,from active:Runtime,to target:Runtime,build:InstalledBuild) {
        owners=ids
        from=active.prefix
        to=target.prefix
        source=active.x64
        destination=target.x64
        self.build=build
    }

    func matches(_ current:Self) -> Bool {
        build==current.build && owners.canRestore(current.owners) && from==current.from && to==current.to &&
            source==current.source && destination==current.destination
    }
}

/// A confirmation belongs to one live client and the activity the user saw.
/// Never reuse it after a client handoff or for a newly started game.
struct SteamQuitWarning: LocalizedError, Identifiable, Sendable {
    let id=UUID()
    let request:SteamQuitRequest
    let games:Set<pid_t>
    let launchPending:Bool
    let transfers:Bool
    var title:String {"退出 Windows Steam？"}
    var errorDescription:String? {
        var lines=[String]()
        if launchPending || !games.isEmpty {
            lines.append("有游戏正在运行或启动。退出 Steam 可能中断游戏，请先保存进度。")
        }
        if transfers {
            lines.append("Steam 可能正在下载、安装或更新。退出会暂停这些任务，重新打开后可继续。")
        }
        return lines.joined(separator:"\n")
    }
}

struct SteamQuitRequest: Sendable {
    let owners:ClientWindows.Executables
    let prefix:URL

    static let changed=SteamError.message("Windows Steam 正在启动、切换或退出，未发送退出请求。")
    func matches(_ ids:ClientWindows.Executables) -> Bool {
        owners.canRestore(ids)
    }
    func submit(current:ClientWindows.Executables,games:Set<pid_t>,launchPending:Bool,
                transfers:Bool,confirmed:SteamQuitWarning?,via send:([String]) throws -> Void) throws {
        guard matches(current) else {throw Self.changed}
        if let confirmed {
            guard confirmed.request.prefix==prefix,
                  confirmed.request.matches(current) else {throw Self.changed}
        }
        if !games.isSubset(of:confirmed?.games ?? []) ||
            (launchPending && confirmed?.launchPending != true) ||
            (transfers && confirmed?.transfers != true) {
            throw SteamQuitWarning(request:self,games:games,launchPending:launchPending,transfers:transfers)
        }
        try send([Runtime.steamPath,"-shutdown"])
    }
}

extension Runtime {
    var sessionFile:URL {root.appendingPathComponent("session-x64.json")}
    var alias:URL {prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")}
    func selecting(_ value:X64Session?, large:Bool=false, legacy:Bool=false) -> Runtime {
        let hybrid = large && value?.id==Game.wukongBenchmark
        if !hybrid, !legacy, value?.id==Game.wukongBenchmark, Disk.exists(bundledRosetta) {
            return Runtime(base:base, root:benchmarkRoot, engine:engine, policy:policy, x64:value,
                           benchmarkOwner:sharedRoot,showFPS:showFPS)
        }
        return Runtime(base:base,root:hybrid ? sharedRoot.appendingPathComponent("large-images"):sharedRoot,
                       engine:engine,policy:policy,x64:value,largeImageEngine:hybrid ? bundledLarge:nil,
                       showFPS:showFPS)
    }
    func system(for id:UInt32, options:[UInt32:GameOptions]) -> Runtime {
        let p=options[id] ?? .defaults(for:id)
        return selecting(p.needsSeparateSession(id) ? X64Session(id:id,options:p,showFPS:showFPS):nil,
                         large:p.largeImages==true)
    }
    var systems:[Runtime] {
        let compat=X64Session(id:Game.wukongBenchmark,options:.defaults(for:Game.wukongBenchmark))
        var list=[selecting(nil),selecting(compat,legacy:true)]
        if Disk.exists(bundledRosetta) {list.append(selecting(compat))}
        if Disk.exists(bundledLarge) {list.append(selecting(compat,large:true))}
        return list
    }
    func matches(_ other:Runtime) -> Bool {
        prefix.path==other.prefix.path && x64==other.x64
    }

    // The single intentional link lives under a fixed, checked parent. The
    // canonical Valve path is used for all reading and signature validation.
    func checkSharedClient(create:Bool) throws {
        guard x64 != nil, Disk.directory(library.steam),
              Disk.directory(alias.deletingLastPathComponent()) else {throw Disk.unsafe}
        if !Disk.exists(alias) && create {
            try Disk.fm.createSymbolicLink(at:alias, withDestinationURL:library.steam)
        }
        guard let path=try? Disk.fm.destinationOfSymbolicLink(atPath:alias.path),
              path == library.steam.path, alias.resolvingSymlinksInPath().path == library.steam.path else {
            throw SteamError.message("Steam 目录异常，已保留原有文件。")
        }
    }
    func setupSharedClient(idle:Bool) throws {
        guard x64 != nil else {throw Disk.unsafe}
        if idle && !Disk.exists(prefix.appendingPathComponent("system.reg")) {
            try step(["wineboot.exe","-u"],failure:largeImageEngine==nil ? "无法创建 64 位 Windows 环境。请检查 Rosetta。" : "无法创建 Apple 芯片实验环境。")
            guard try waitForIdle(seconds:60) else {throw SteamError.message("64 位 Windows 正在初始化，请稍后重试。")}
        }
        try checkSharedClient(create:idle)
        if idle {try prepareChineseFonts()}
        if !idle {
            let data=try Disk.read(sessionFile,max:2048)
            guard try JSONDecoder().decode(X64Session.self,from:data) == x64 else {
                throw SteamError.message("当前 64 位 Steam 使用了其他设置，请先正常退出它。")
            }
        }
    }
    // Steam's native dialogs use Arial, unlike its browser windows. Link
    // missing Chinese glyphs to macOS fonts and leave prior values in place.
    static let chineseFonts:[(String,String,String,String)] = {
        let link = #"HKLM\Software\Microsoft\Windows NT\CurrentVersion\FontLink\SystemLink"#
        let family = #"HKCU\Software\Wine\Fonts\Replacements"#
        return ["Arial","Verdana","Segoe UI"].map{(link,$0,"REG_MULTI_SZ","STHeiti Light.ttc")}
           + ["SimSun","Microsoft YaHei"].map{(family,$0,"REG_SZ","Heiti SC")}
    }()
    func prepareChineseFonts() throws {
        guard x64 != nil, Disk.exists(URL(fileURLWithPath:"/System/Library/Fonts/STHeiti Light.ttc")) else {return}
        let marker=root.appendingPathComponent("fonts-x64.txt")
        let data=Data("system-heiti-v1\n".utf8)
        if (try? Disk.read(marker,max:256))==data {return}
        let error="无法设置 Steam 对话框中文字体，稍后请重试。"
        for (key,name,kind,value) in Self.chineseFonts {
            let query=try process(["reg.exe","query",key,"/v",name])
            let end=DispatchSemaphore(value:0)
            query.terminationHandler={_ in end.signal()}
            try query.run()
            guard end.wait(timeout:.now()+30) == .success && query.terminationReason == .exit else {
                throw SteamError.message(error)
            }
            if query.terminationStatus==0 {continue}
            guard query.terminationStatus==1 else {throw SteamError.message(error)}
            try step(["reg.exe","add",key,"/v",name,"/t",kind,"/d",value,"/f"],failure:error)
        }
        guard try waitForIdle(seconds:35) else {throw SteamError.message(error)}
        try Disk.replace(data,marker)
    }
    func lock() throws -> Int32 {
        guard Disk.directory(sharedRoot) else {throw Disk.unsafe}
        let file=sharedRoot.appendingPathComponent(".session.lock")
        let fd=open(file.path,O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_CREAT,0o600)
        guard fd >= 0 else {throw Disk.unsafe}
        var s=stat()
        guard fstat(fd,&s)==0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink==1, s.st_uid==getuid() else {
            close(fd);throw Disk.unsafe
        }
        guard flock(fd,LOCK_EX | LOCK_NB)==0 else {
            close(fd);throw SteamError.message("正在处理上一次启动，请稍后再试。")
        }
        return fd
    }
    func isActive() throws -> Bool {
        guard Disk.exists(prefix) else {return false}
        guard Disk.directory(prefix) else {throw Disk.unsafe}
        // First use can include Rosetta translation and bundle verification.
        // The empty-registry case still probes the server to avoid the gap
        // between wineboot acquiring the prefix lock and its registry flush.
        let created=Disk.exists(prefix.appendingPathComponent("system.reg"))
        if try waitForIdle(seconds:created ? 0.85 : 5) {return false}
        // macOS may still be verifying a newly staged app when the first
        // wait helper times out. Retry the read-only probe once. A timeout
        // on both attempts is always treated as busy.
        if !created {return try !waitForIdle(seconds:5)}
        return true
    }
    func activeSession() throws -> Runtime? {
        var running=try systems.filter{try $0.isActive()}
        if running.count>1 {running=try running.filter{try !$0.waitForIdle(seconds:2.5)}}
        guard running.count<=1 else {throw SteamError.message("检测到多个 Windows Steam 客户端，请先正常退出。")}
        guard var active=running.first else {return nil}
        if active.x64 != nil {
            guard let bytes=try? Disk.read(active.sessionFile,max:2048),
                  let current=try? JSONDecoder().decode(X64Session.self,from:bytes),
                  current.id != 0, (active.appleOwner != nil)==(current.apple11Executable != nil),
                  active.appleOwner != nil || current.id != Game.fallout,
                  (active.largeImageEngine==nil && active.benchmarkOwner==nil) || current.id==Game.wukongBenchmark else {
                throw SteamError.message("Steam 正在启动或退出。请稍后重试。")
            }
            active.x64=current
        }
        return active
    }
    func requireSwitchIdle() throws {
        let message=SteamError.message("仍有游戏、下载或更新，或无法确认空闲。已保留 Windows Steam。")
        guard library.clearForSwitch() else {throw message}
        let common=library.apps.appendingPathComponent("common")
        guard Disk.directory(common) else {throw message}
        guard try Disk.noOpenFiles([common],recursive:true), library.clearForSwitch() else {throw message}
    }
    func switchOut() throws {
        try verify()
        try requireSwitchIdle()
        if try !isActive() {return}
        try send([Self.steamPath,"-shutdown"])
        guard try waitForClientShutdown() else {
            throw SteamError.message("Steam 尚未退出。请稍后再试。")
        }
    }

    /// User-initiated quit. Never go through launch(), prepare a prefix,
    /// reopen Steam or address other Wine installations by process name.
    func quitSteam(confirmed:SteamQuitWarning?=nil,launchPending:Bool=false) throws -> String {
        let closed="Windows Steam 已退出。"
        guard Disk.exists(sharedRoot) else {return closed}
        let fd=try lock()
        defer {close(fd)}
        let owners=try steamWindows.inspect()
        guard owners.running else {return closed}
        guard owners.canRestore(owners),
              let active=try activeSession() else {throw SteamQuitRequest.changed}
        let request=SteamQuitRequest(owners:owners,prefix:active.prefix)
        try active.verify()
        let host=try active.clientHost(owners)
        // Check activity last. Validating an older, pinned host may take
        // several seconds, during which Steam can launch or update a game.
        let playing=try GameWindows(library:library).inspect(library.scan())
        let transfers = !library.clearForSwitch(allowEmpty:true)
        try request.submit(current:steamWindows.inspect(),games:Set(playing.values.flatMap{$0}),
                           launchPending:launchPending,transfers:transfers,confirmed:confirmed) {args in
            try host.process(args,steam:true).run()
        }
        // Steam can ask the user to finish a running game. Don't keep the
        // UI locked for the full session-switch timeout when that happens.
        if try !active.waitForIdle(seconds:12), active.x64 != nil {
            try? active.requestRendererQuit()
        }
        guard try !steamWindows.inspect().running else {
            return "已请求 Windows Steam 退出。若仍在运行，请检查 Steam 窗口中的提示。"
        }
        return closed
    }

    // On x64 an invisible Chromium renderer sometimes outlives the Steam
    // browser and keeps the prefix busy. Only after the requested shutdown,
    // ask this one app to quit normally. Ambiguous state means wait.
    func waitForClientShutdown() throws -> Bool {
        guard x64 != nil else {return try waitForIdle(seconds:90)}
        if try waitForIdle(seconds:12) {return true}
        try? requestRendererQuit()
        return try waitForIdle(seconds:78)
    }
    static func isRenderer(_ args:String) -> Bool {
        let fields=args.split(whereSeparator:\.isWhitespace).filter{$0.hasPrefix("--type=")}
        return fields==["--type=renderer"]
    }
    private func requestRendererQuit() throws {
        guard x64 != nil,try Disk.noOpenFiles([client]) else {return}
        try requireSwitchIdle()
        let web=library.steam.appendingPathComponent("bin/cef/cef.win64/steamwebhelper.exe")
        let arch=largeImageEngine==nil ? "x86_64":"aarch64"
        let wine=binaryRoot.appendingPathComponent("lib/wine/\(arch)-unix/ntdll.so")
        guard [web,wine].allSatisfy({Disk.exists($0) && $0.resolvingSymlinksInPath().path==$0.path}) else {return}
        func result(_ path:String, _ args:[String]) throws -> String {
            let command=Process(), pipe=Pipe()
            command.executableURL=URL(fileURLWithPath:path)
            command.arguments=args
            command.standardOutput=pipe
            command.standardError=FileHandle.nullDevice
            try command.run()
            let data=pipe.fileHandleForReading.readDataToEndOfFile()
            command.waitUntilExit()
            guard command.terminationReason == .exit,command.terminationStatus==0,
                  data.count<131072, let text=String(data:data,encoding:.utf8) else {throw Disk.unsafe}
            return text.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        func processIDs(_ file:URL) throws -> Set<pid_t> {
            let lines=try result("/usr/sbin/lsof",["-nP","-t",file.path]).split(separator:"\n")
            let values=lines.compactMap{pid_t($0)}
            guard lines.count==values.count else {throw Disk.unsafe}
            return Set(values)
        }
        let helpers=try processIDs(web).intersection(processIDs(wine))
        guard helpers.count==1,let pid=helpers.first,pid>1,
              let running=NSRunningApplication(processIdentifier:pid),
              running.bundleIdentifier==(largeImageEngine==nil ? "org.winehq.wine":"com.metalsharp.wine"), !running.isActive,
              try result("/bin/ps",["-p",String(pid),"-o","ppid="])=="1",
              try result("/bin/ps",["-p",String(pid),"-o","comm="]).lowercased() ==
                #"c:\program files (x86)\steam\bin\cef\cef.win64\steamwebhelper.exe"#,
              try Self.isRenderer(result("/bin/ps",["-p",String(pid),"-o","args="])),
              let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]],
              !windows.contains(where:{($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==pid})
        else {return}
        try requireSwitchIdle()
        guard try Disk.noOpenFiles([client]),try processIDs(web).intersection(processIDs(wine))==helpers,
              !running.isTerminated,!running.isActive else {return}
        _=running.terminate()
    }

    // The Steam parent owns the render environment. Never send a second
    // launch to a different parent, even if the user confirmed an earlier switch.
    private func switchDX11(_ host:Runtime,handoff:DX11Handoff) throws {
        try verify()
        let stop=try host.process([Self.steamPath,"-shutdown"],steam:true)
        try GameMemory.checkStart()
        try requireSwitchIdle()
        guard try GameWindows(library:library).inspect(library.scan()).values.allSatisfy({$0.isEmpty}),
              handoff.owners.canRestore(try steamWindows.inspect()),library.clearForSwitch() else {
            throw SteamQuitRequest.changed
        }
        try handoff.build.requireCurrent(in:library)
        try library.requireCloudIdle()
        try GameMemory.checkStart()
        try stop.run()
        guard try waitForClientShutdown(),try !steamWindows.inspect().running,try Disk.noOpenFiles([client]) else {
            throw SteamError.message("Steam 尚未正常退出，已停止切换，没有强制关闭。")
        }
        try GameMemory.checkStart()
        try handoff.build.requireCurrent(in:library)
        try library.requireCloudIdle()
    }

    func perform(_ action:Action, options:[UInt32:GameOptions], mode:ScreenMode, highDensity:Bool,
                 allowSwitch:Bool=false, resumeOnly:Bool=false, standard:Bool=false,
                 confirmed:SessionChange?=nil, reusing cache:PreparedGames = [:]) async throws -> String {
        try Disk.make(root,under:base)
        let fd=try lock()
        defer {close(fd)}
        if case .open=action, let message=try await showExistingSteam() {return message}
        if case .game(let id)=action {
            let running = try GameWindows(library:library).inspect(library.scan())
            if let pids=running[id], !pids.isEmpty {
                return await ClientWindows.activate(.init(primary:pids))
                    ? "已返回游戏。" : "游戏已在运行或启动中，未重复启动。"
            }
            if resumeOnly {return "游戏已经退出。需要重玩时，请点击开始游戏。"}
            try GameMemory.checkStart()
        }
        let active=try activeSession()
        let target:Runtime
        var route=DX11Route.regular
        // Capture the last result before a shared Steam log can receive
        // events from a different provider, including a cold library open.
        var history:DX11History?
        var liveGameClient:ClientWindows.Executables?
        var expectedBuild:InstalledBuild?
        var launchMode=mode
        switch action {
        case .game(let id):
            try verify()
            _=try command(action)
            guard let game=library.game(id),game.ready else {throw SteamQuitRequest.changed}
            let build=InstalledBuild(game)
            expectedBuild=build
            if apple11Requested {
                throw Disk.unsafe
            } else {
                (target,route)=chooseDX11(id,options:options,standard:standard,history:history)
            }
            try GameMemory.checkStart()
            if target.largeImageEngine != nil {
                guard target.hasLargeHost else {throw SteamError.message("缺少游戏所需的组件，请重新安装 \(Edition.name)。已保留当前 Steam。")}
            } else if target.x64 != nil {
                guard target.benchmarkOwner==nil || target.hasBenchmarkHost,
                      Disk.directory(target.binaryRoot),
                      Disk.fm.isExecutableFile(atPath:target.binaryRoot.appendingPathComponent("bin/wine").path),
                      Disk.exists(URL(fileURLWithPath:"/Library/Apple/usr/libexec/oah/libRosettaRuntime")) else {
                    throw SteamError.message("请确认已安装 Rosetta 和完整的 \(Edition.name)。已保留当前 Steam。")
                }
            }
            let profile=options[id] ?? .defaults(for:id)
            let separate=target.appleOwner != nil || profile.separateDisplay(for:id)
            launchMode=separate ? profile.gameScale.resolve(desktop:mode,highDensity:highDensity) : mode
            let needsDisplay=separate && !target.matchesDisplay(launchMode,highDensity:highDensity)
            if let prior=confirmed?.handoff {
                guard let active,confirmed?.id==id,confirmed?.standard==standard,
                      try prior.matches(DX11Handoff(steamWindows.inspect(),from:active,to:target,build:build)) else {
                    throw SteamQuitRequest.changed
                }
            }
            // A change to the emergency guard also needs a new Steam parent,
            // even when the selected DX11 backend stays the same.
            let needsMemoryChange=active.map { !$0.matchesMemorySession(GameMemory.requestedPolicy) } ?? false
            if target.appleOwner != nil || active?.appleOwner != nil || needsMemoryChange {
                let ids=try steamWindows.inspect()
                if let active {
                    guard ids.canRestore(ids) else {throw SteamQuitRequest.changed}
                    let host=try active.clientHost(ids)
                    if target.matches(active),!needsDisplay,!needsMemoryChange,host.binaryRoot.path==target.binaryRoot.path {
                        liveGameClient=ids
                    } else {
                        let change=DX11Handoff(ids,from:active,to:target,build:build)
                        guard let prior=confirmed?.handoff else {
                            guard library.clearForSwitch() else {
                                throw SteamError.message("Steam 仍在下载或更新，暂时无法切换。")
                            }
                            try library.requireCloudIdle()
                            throw SessionChange(id:id,x64:target.x64 != nil,standard:standard,handoff:change)
                        }
                        guard prior.matches(change) else {throw SteamQuitRequest.changed}
                        try active.switchDX11(host,handoff:change)
                        try history?.finish(in:library,clientClosed:true)
                    }
                } else if ids.running {throw SteamQuitRequest.changed}
            } else if let active, !target.matches(active) || needsDisplay {
                if try !active.waitForIdle(seconds:2) {
                    guard allowSwitch || confirmed?.id==id else {throw SessionChange(id:id,x64:target.x64 != nil,large:target.largeImageEngine != nil,
                                                               displayOnly:target.matches(active) && needsDisplay,standard:standard)}
                    try active.switchOut()
                }
            } else if active != nil, target.x64==nil {
                // A confirmed primary and web helper in this exact session
                // can receive -applaunch without another server timeout.
                let ids=try target.steamWindows.inspect()
                if ids.canRestore(ids) {liveGameClient=ids}
            }
        case .install,.repair:
            guard active == nil else {throw SteamError.message("请先从 Windows Steam 菜单退出，再安装或修复。")}
            target=selecting(nil)
        default:
            target=active ?? selecting(nil)
            if target.appleOwner != nil {
                let ids=try steamWindows.inspect()
                guard action != .applyDisplay,ids.canRestore(ids) else {
                    throw SteamError.message("请先从 Steam 菜单退出，再应用设置。")
                }
                liveGameClient=ids
            }
        }
        // Never start a new server while its counterpart holds the shared client.
        for other in systems where other.prefix.path != target.prefix.path {
            guard try !other.isActive() else {throw SteamError.message("Windows Steam 仍在运行，请先正常退出。")}
        }
        if let expectedBuild {
            try GameMemory.checkStart()
            try expectedBuild.requireCurrent(in:library)
        }
        let message=try await target.launch(action,options:options,mode:launchMode,highDensity:highDensity,
                                            reusing:cache,liveGameClient:liveGameClient,history:history,expectedBuild:expectedBuild)
        switch route {
        case .apple:return "本次使用独立的本地存档。" + message
        case .recovered:return "上次启动异常，已自动调整兼容设置。" + message
        case .regular:return message
        }
    }
}
