// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import Darwin

enum GraphicsMode: String, Codable, Identifiable, CaseIterable, Sendable {
    case automatic, standard, direct, metal3
    var id: Self {self}
    func resolved(for id: UInt32) -> Self {
        guard self == .automatic else {return self}
        return id == Game.wukongBenchmark ? .direct : .standard
    }
    var title: String {
        switch self {
        case .automatic: return "自动选择"
        case .standard: return "DXMT + VKD3D"
        case .direct: return "Mullion · Metal"
        case .metal3: return "Mullion · Metal 3"
        }
    }
    func label(for id:UInt32) -> String {
        switch self {
        case .automatic: return id == Game.wukongBenchmark ? "自动 · Mullion" : "自动 · DXMT"
        case .standard where id == Game.fallout: return "DXMT"
        default: return title
        }
    }
    var note: String {
        switch self {
        case .automatic: return "按游戏选择图形引擎。"
        case .standard: return "DX11 使用 DXMT，DX12 通过 VKD3D 转到 Vulkan。DX12 游戏也可以试用 Mullion。"
        case .direct: return "Mullion 把 DX12 直接转到 Metal。M3 及更新芯片优先使用 Metal 4。"
        case .metal3: return "DX12 使用 Metal 3。适合在 Metal 4 出现兼容问题时对照。"
        }
    }
}

enum ScreenMode: String, CaseIterable, Identifiable, Sendable {
    case auto, retina200, retina175, retina150, standard
    var id: Self {self}
    var title: String {
        switch self {
        case .auto: return "自动匹配显示器"
        case .retina200: return "Retina  ·  200%"
        case .retina175: return "Retina  ·  175%"
        case .retina150: return "Retina  ·  150%"
        case .standard: return "标准  ·  100%"
        }
    }
    func dpi(highDensity: Bool) -> Int {
        switch self {
        case .auto: return highDensity ? 192 : 96
        case .retina200: return 192
        case .retina175: return 168
        case .retina150: return 144
        case .standard: return 96
        }
    }
    func commands(highDensity: Bool) -> [[String]] {
        let p = dpi(highDensity: highDensity)
        func reg(_ key: String,_ name: String,_ type: String,_ value: String) -> [String] {
            ["reg.exe","add","HKCU\\" + key,"/v",name,"/t",type,"/d",value,"/f"]
        }
        return [
            reg(#"Software\Wine\X11 Driver"#,"EmulateModeset","REG_SZ","Y"),
            reg(#"Software\Wine\Mac Driver"#,"RetinaMode","REG_SZ",p > 96 ? "Y":"N"),
            reg(#"Control Panel\Desktop"#,"LogPixels","REG_DWORD",String(p))
        ]
    }
}

enum TargetRate: Int, CaseIterable, Codable, Identifiable, Sendable {
    case game = 0, thirty = 30, sixty = 60, ninety = 90, high = 120
    var id: Self { self }
    var title: String { self == .game ? "由游戏决定" : "\(rawValue) FPS" }
}

enum BenchmarkGraphics:String, CaseIterable, Identifiable, Sendable {
    case dx11, dx12, dx12Metal3
    var id:Self {self}
    var label:String {
        switch self {
        case .dx11:return "DX11  ·  Mullion"
        case .dx12:return "DX12  ·  Mullion"
        case .dx12Metal3:return "DX12  ·  Metal 3"
        }
    }
    var argument:String {self == .dx11 ? "-dx11" : "-dx12"}
}

// A Wine desktop has one DPI for all its processes. Apply the game policy
// only to separate Rosetta sessions. The main Steam prefix stays sharp.
enum GameScale: String, CaseIterable, Identifiable, Sendable {
    case automatic, single, desktop
    var id:Self {self}
    var label:String {
        switch self {
        case .automatic:return "自动选择"
        case .single:return "1 倍  ·  标准显示"
        case .desktop:return "跟随 Steam 缩放"
        }
    }
    func resolve(desktop:ScreenMode,highDensity:Bool) -> ScreenMode {
        switch self {
        case .automatic:return highDensity ? .standard : desktop
        case .single:return .standard
        case .desktop:return desktop
        }
    }
}


struct GameOptions: Codable, Equatable, Sendable {
    var hud: Bool
    var fps: TargetRate
    var cursorInput: Bool? = nil
    var recoverPointer: Bool? = nil
    var graphics: GraphicsMode? = nil
    var x64: Bool? = nil
    var largeImages: Bool? = nil
    var benchmarkDX11: Bool? = nil
    var scaleOverride: String? = nil
    var builtinDLLs: [String]? = nil
    var target: RenderTarget? = nil
    var recovery: Recovery? = nil
    // In-memory scan stamp. Do not re-open all of a failed game's DLLs
    // each time Steam updates a different title.
    var checkedFailure: Date? = nil
    var gameScale: GameScale {
        get { GameScale(rawValue:scaleOverride ?? "") ?? .automatic }
        set { scaleOverride = newValue == .automatic ? nil : newValue.rawValue }
    }
    func separateDisplay(for id:UInt32) -> Bool {
        needsSeparateSession(id) && !(id == Game.wukongBenchmark && largeImages == true)
    }
    func gameDisplay(for id:UInt32, desktop:ScreenMode, highDensity:Bool) -> ScreenMode {
        guard separateDisplay(for:id) else {return desktop}
        return gameScale.resolve(desktop:desktop,highDensity:highDensity)
    }
    var benchmarkGraphics:BenchmarkGraphics {
        get {
            if graphics == .metal3 {return .dx12Metal3}
            return benchmarkDX11 == true ? .dx11 : .dx12
        }
        set {
            benchmarkDX11 = newValue == .dx11
            graphics = newValue == .dx12Metal3 ? .metal3:.direct
        }
    }
    func needsSeparateSession(_ id:UInt32) -> Bool {
        if id == Game.wukongBenchmark {return true}
        return id != Game.fallout && x64 == true
    }
    func renderer(for id:UInt32) -> GraphicsMode {
        if needsSeparateSession(id) {return graphics == .metal3 ? .metal3 : .direct}
        if recovery == .metal3 {return .metal3}
        if recovery == .vulkan12 {return .standard}
        return (graphics ?? .automatic).resolved(for:id)
    }
    static func defaults(for id: UInt32) -> Self {
        id == Game.fallout ? Self(hud:false, fps:.game, cursorInput:true, recoverPointer:true) :
            Self(hud:false, fps:.game)
    }
}

struct Profiles: Sendable {
    let root: URL
    var showFPS = false
    var file: URL {root.appendingPathComponent("game-rules.conf")}
    func dxmt(_ id: UInt32) -> URL {root.appendingPathComponent("cache/dxmt-0.4.0/\(id)")}
    func vkd3d(_ id: UInt32) -> URL {root.appendingPathComponent("cache/vkd3d-3.2/\(id)")}
    func mullion(_ id: UInt32, mode:GraphicsMode) -> URL {
        root.appendingPathComponent("cache/mullion-0.5.1/\(id)/\(mode == .metal3 ? "metal3" : "auto")")
    }
    // Mach9 compatdb uses %-escaped UTF-8 fields. Paths may contain a
    // delimiter. Never let a local path supply a new field or rule.
    static func quote(_ value: String) -> String {
        var bytes: [UInt8] = []
        for c in value.utf8 {
            if c < 32 || c == 127 || c == 37 || c == 59 {
                bytes += String(format:"%%%02X",c).utf8
            } else {bytes.append(c)}
        }
        return String(decoding: bytes, as: UTF8.self)
    }
    // Do not run SQLite repair, delete a WAL, or copy a possibly live DB.
    // A regular, empty DB can be in the middle of its first initialization.
    private func usable(_ folder:URL, sqlite:Bool) -> Bool {
        do {try Disk.make(folder,under:root)} catch {return false}
        guard access(folder.path,W_OK|X_OK)==0,
              let entries=try? Disk.fm.contentsOfDirectory(atPath:folder.path) else {return false}
        for name in entries {
            let lower=name.lowercased()
            if sqlite && !(lower.hasPrefix("shaders_") && lower.contains(".db")) {continue}
            let path=folder.appendingPathComponent(name).path
            var s=stat()
            guard lstat(path,&s)==0 else {
                if errno==ENOENT {continue} // sidecar disappeared
                return false
            }
            guard s.st_mode & S_IFMT == S_IFREG,s.st_nlink==1,s.st_uid==getuid() else {return false}
            guard sqlite && lower.hasSuffix(".db") else {continue}
            let fd=open(path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
            guard fd>=0 else {return false}
            defer {close(fd)}
            var actual=stat()
            guard fstat(fd,&actual)==0,actual.st_dev==s.st_dev,actual.st_ino==s.st_ino else {return false}
            if actual.st_size==0 {continue}
            var header=[UInt8](repeating:0,count:16)
            guard pread(fd,&header,16,0)==16,header.elementsEqual("SQLite format 3\0".utf8) else {return false}
        }
        return true
    }
    private func prepare(_ folder:URL,sqlite:Bool=true) throws -> URL {
        if usable(folder,sqlite:sqlite) {return folder}
        // Keep engine, version, AppID and Metal mode in the alternate path.
        // A broken DXMT DB must not invalidate this game's VKD3D cache.
        let base=root.appendingPathComponent("cache").path+"/"
        guard folder.path.hasPrefix(base) else {throw Disk.unsafe}
        let fallback=root.appendingPathComponent("cache/recovered-v1")
            .appendingPathComponent(String(folder.path.dropFirst(base.count)))
        guard usable(fallback,sqlite:sqlite) else {throw Disk.unsafe}
        return fallback
    }
    func line(id: UInt32, options: GameOptions, caches:[URL:URL]=[:]) -> String {
        func path(_ url:URL) -> String {Self.quote((caches[url] ?? url).path)}
        var result = ["exe=steam:\(id)"]
        switch options.recovery {
        case .nativeGL:
            result.append("opengl=cgl")
        case .wine9:
            result += ["large_address_aware=true","d3d9=wined3d","wined3d=gl","opengl=cgl"]
        case .sync9:
            result += ["large_address_aware=true","d3d9=mtld3d",
                       "env="+Self.quote("MTLD3D_CONFIG=caps.dfFormats=false;shader.asyncCompile=false")]
        default: break
        }
        for dll in options.builtinDLLs ?? [] where GameComponents.supported.contains(dll) {
            result.append("dll_overrides=\(dll.dropLast(4))=b")
        }
        let mode = options.renderer(for:id)
        let direct = mode == .direct || mode == .metal3
        if direct {
            result.append("dxgi=mullion")
            if mode == .metal3 {result.append("env=MULLION_D3D12_METAL4=0")}
            result.append("env=MULLION_SHADER_CACHE_PATH=" + path(mullion(id,mode:mode)))
        } else if options.recovery == .vulkan12 || id == Game.fallout || options.graphics == .standard || id == Game.wukongBenchmark {
            result.append("dxgi=dxmt")
        }
        if let cursor = options.cursorInput {result.append("gcmouse=" + (cursor ? "false":"true"))}
        // The per-AppID rule is read by the next process even when Steam is
        // already running. Explicit diagnostic runs keep the full Metal HUD.
        result.append("metal_hud=" + (options.hud || showFPS ? "true":"false"))
        if showFPS && !options.hud {
            // compatdb expands metal_hud before this rule's explicit env.
            result += ["env=MTL_HUD_ELEMENTS=fps","env=MTL_HUD_ALIGNMENT=topright"]
        }
        // Fallout 4 chooses a multi-refresh interval on high-Hz displays.
        // DXMT's preferredMaxFrameRate divides the cap by that interval.
        if options.fps != .game && id != Game.fallout {
            if direct {
                result.append("env=" + Self.quote("MULLION_CONFIG=d3d11.preferredMaxFrameRate=\(options.fps.rawValue);d3d12.preferredMaxFrameRate=\(options.fps.rawValue);"))
            } else {
                result.append("env=" + Self.quote("DXMT_CONFIG=d3d11.preferredMaxFrameRate=\(options.fps.rawValue);"))
                result.append("env=VKD3D_FRAME_RATE=\(options.fps.rawValue)")
            }
        }
        if !direct {
            result.append("env=DXMT_SHADER_CACHE_PATH=" + path(dxmt(id)))
            if id != Game.fallout {result.append("env=VKD3D_SHADER_CACHE_PATH=" + path(vkd3d(id)))}
        }
        return result.joined(separator:";")
    }
    func update(_ games:[Game], options:[UInt32:GameOptions]) throws {
        // A download can finish and start from the Steam UI with WispFerry closed.
        // The two built-in profiles do not grant launch rights.
        let ids = Set(games.map(\.id)).union([Game.fallout,Game.wukongBenchmark]).sorted()
        var lines = ""
        for id in ids {
            let value = options[id] ?? .defaults(for:id)
            let mode = value.renderer(for:id)
            var caches=[URL:URL]()
            if mode == .direct || mode == .metal3 {
                let dir=mullion(id,mode:mode)
                caches[dir]=try prepare(dir)
            } else {
                caches[dxmt(id)]=try prepare(dxmt(id))
                if id != Game.fallout {caches[vkd3d(id)]=try prepare(vkd3d(id),sqlite:false)}
            }
            lines += line(id:id, options:value,caches:caches) + "\n"
        }
        // Only the actual game, not its launcher, the store or other titles.
        if options[Game.fallout]?.recoverPointer != false {
            lines += "exe=Fallout4.exe;env=WINBRIDGE_GAME_CURSOR=1\n"
        }
        guard lines.utf8.count <= 1024*1024 else {throw SteamError.message("游戏配置超过引擎读取上限，未覆盖原配置。")}
        try Disk.replace(Data(lines.utf8), file)
    }
}
