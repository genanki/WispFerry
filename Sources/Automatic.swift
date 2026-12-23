// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import Darwin

/// Reuse the PE scan for one installation. Evaluate exits separately.
struct InstalledBuild: Hashable, Sendable {
    let id: UInt32
    let build: UInt64
    let folder: String
    let ready: Bool
    let installedAt: UInt64
    init(_ game: Game) {
        id=game.id
        build=game.build
        folder=game.folder
        ready=game.ready
        installedAt=game.installedAt
    }
}

typealias PreparedGames = [InstalledBuild:GameOptions]

extension Runtime {
    /// Cache imports in memory. Only retain the bounded recovery step on disk.
    @discardableResult
    func configureGames(_ games:[Game], reusing cache:PreparedGames = [:],
                        overrides:[UInt32:GameOptions] = [:],history:GameExits?=nil) throws -> PreparedGames {
        var prepared=PreparedGames()
        var rules=overrides
        let exits=history ?? BenchmarkProcessLog.read(library.steam).exits
        let standardDPI=matchesDisplay(.standard,highDensity:false)
        let file=root.appendingPathComponent("render-trials-v1.json")
        typealias Trials=[String:RenderTrial]
        let previous=(try? JSONDecoder().decode(Trials.self,from:Disk.read(file,max:1024*1024))) ?? [:]
        var trials=Trials()
        for game in games {
            let key=InstalledBuild(game)
            let id=String(game.id)
            // A mod or Steam repair can introduce a wrapper without changing
            // the manifest. Recheck the affected player after a fault.
            // Steam may close the launcher after the player. Never let its
            // position in the process list hide the player's actual failure.
            let path=cache[key]?.target?.path ?? previous[id]?.target.path
            let runs=exits.games[game.id] ?? []
            let last=runs.last(where:{path==nil || $0.path==path})
            let graphics=(last?.abnormal==true || last?.graphicsFailure==true) ? last?.end:nil
            // A dependency error can originate in a bootstrapper before the
            // game even runs. Refresh the imports without changing the API.
            let dependency=runs.lazy.filter {
                $0.dependencyFailure && $0.start.timeIntervalSince1970>=Double(game.installedAt)
            }.map(\.end).max()
            let fault=[graphics,dependency].compactMap{$0}.max()
            let recheck=fault != nil && fault != cache[key]?.checkedFailure
            var options=overrides[game.id] ?? (recheck ? nil:cache[key]) ??
                AutomaticGraphics.options(game,in:library,runtime:self)
            if let target=options.target {
                let trial=RenderTrial.next(game,target:target,history:exits,previous:previous[id],standardDPI:standardDPI)
                trials[id]=trial
                options.recovery=trial?.route
            } else if !game.ready || overrides[game.id] != nil {
                trials[id]=previous[id]
            }
            options.checkedFailure=fault
            prepared[key]=options
            rules[game.id]=options
        }
        // Steam can replace a manifest in several writes. Don't forget an
        // already-tested fallback when a scan catches a partial manifest.
        let listed=Set(games.map{String($0.id)})
        for (id,trial) in previous where !listed.contains(id) {
            guard let app=UInt32(id),app>0,String(app)==id else {continue}
            if !Disk.directory(library.apps) || Disk.exists(library.apps.appendingPathComponent("appmanifest_\(app).acf")) {
                trials[id]=trial
            }
        }
        try profiles.update(games,options:rules)
        if trials != previous,let data=try? JSONEncoder().encode(trials), data.count<=1024*1024 {
            // An unavailable history file must not prevent Steam from launching.
            try? Disk.replace(data,file)
        }
        return prepared
    }
}

/// Reuse the bounded PE scan for graphics and common runtime imports. Steam
/// still owns game installation, native redistributables and first-run setup.
enum AutomaticGraphics {
    private static let otherAPIs:Set<String> = [
        "d3d8.dll","d3d9.dll","d3d10.dll","d3d10_1.dll","d3d11.dll","vulkan-1.dll","opengl32.dll"
    ]
    private static let graphicsAPIs=otherAPIs.union(["d3d12.dll"])
    private static let wrappers=graphicsAPIs.union(["dxgi.dll","d3d12core.dll"])
    private static let deviceFunctions:[String:Set<String>]=[
        "d3d9.dll":["Direct3DCreate9","Direct3DCreate9Ex"],
        "d3d11.dll":["D3D11CreateDevice","D3D11CreateDeviceAndSwapChain"],
        "d3d12.dll":["D3D12CreateDevice"]
    ]

    // A bootstrap and its UE project often have different names. Look for
    // packaged players in fixed locations, not by traversing the game tree.
    private static func players(_ root:URL, extras:inout [URL]) throws -> [URL] {
        var candidates=[URL]()
        var packaged=[URL]()
        let files=try Disk.fm.contentsOfDirectory(atPath:root.path)
        guard files.count<=1024 else {throw Invalid.image}
        let folders=["","pc","bin","x64","bin/x64","bin/Win64","Bin64","Win64","Binaries/Win64",
                     "x86","bin/x86","bin/Win32","Bin32","Win32","Binaries/Win32",
                     "Game","Game/bin","Game/bin/Win64","bin/x64_shipping"]
        for suffix in folders {
            let dir=suffix.isEmpty ? root : root.appendingPathComponent(suffix)
            guard Disk.exists(dir) else {continue}
            guard Disk.directory(dir) else {throw Invalid.image}
            let items=suffix.isEmpty ? files : try Disk.fm.contentsOfDirectory(atPath:dir.path)
            guard items.count<=1024 else {throw Invalid.image}
            for name in items {
                let lower=name.lowercased()
                guard lower.hasSuffix(".exe"),
                      lower != "removesaves.exe",
                      !["unins","crashreport","crashhandler","crash_uploader","redist","setup","updater","webhelper"]
                        .contains(where:lower.contains) else {continue}
                if lower.contains("launcher") {
                    guard extras.count<4 else {throw Invalid.image}
                    extras.append(dir.appendingPathComponent(name))
                    continue
                }
                guard candidates.count<8 else {throw Invalid.image}
                candidates.append(dir.appendingPathComponent(name))
            }
        }
        // Limit the extra filesystem work to a small number of project folders.
        var checked=0
        for name in files where !name.contains(".") && name.lowercased() != "engine" {
            let project=root.appendingPathComponent(name)
            guard Disk.directory(project) else {continue}
            checked+=1
            guard checked<=64 else {throw Invalid.image}
            let dir=project.appendingPathComponent("Binaries/Win64")
            guard Disk.directory(dir),Disk.directory(project.appendingPathComponent("Content/Paks")) else {continue}
            let items=try Disk.fm.contentsOfDirectory(atPath:dir.path)
            guard items.count<=1024 else {throw Invalid.image}
            for file in items where file.lowercased().hasSuffix("-win64-shipping.exe") {
                guard packaged.isEmpty else {throw Invalid.image}
                packaged.append(dir.appendingPathComponent(file))
            }
        }
        if let inner=packaged.first {
            // Allow at most one neutral bootstrap. Mixed or malformed
            // programs must not force a new renderer for the entire AppID.
            guard candidates.count<=1 else {throw Invalid.image}
            if let outer=candidates.first {
                extras.append(outer)
            }
            return [inner]
        }
        return candidates
    }

    /// Match the selected player only. Never use this path to bypass Steam.
    /// A renderer inferred from a plug-in, Unity or a launcher isn't enough.
    static func apple11Executable(_ game:Game, in library:Library) -> String? {
        func safe(_ part:String) -> Bool {
            part.wholeMatch(of:/[A-Za-z0-9_][A-Za-z0-9_ .()+-]*/) != nil &&
            !part.hasSuffix(".") && !part.hasSuffix(" ") &&
            part.lowercased().firstMatch(of:/^(con|prn|aux|nul|com[0-9]|lpt[0-9]) *(\.|$)/) == nil
        }
        guard game.ready,game.build>0,game.transfer==nil,safe(game.folder) else {return nil}
        let root=library.common(game.folder)
        var extras=[URL]()
        guard Disk.directory(root),let files=try? players(root,extras:&extras),
              files.count==1,let player=files.first else {return nil}
        let parts=[game.folder]+Array(player.pathComponents.dropFirst(root.pathComponents.count))
        let path = #"C:\Program Files (x86)\Steam\steamapps\common\"# + parts.joined(separator:"\\")
        guard path.utf16.count<260,parts.allSatisfy(safe) else {return nil}

        let blocked=wrappers.union(["unityplayer.dll"])
        var folders=Set([root])
        var components=GameComponents()
        for file in files+extras {
            folders.insert(file.deletingLastPathComponent())
            guard let image=try? dependencies(file,checkDevice:true,apple11Layer:true),
                  !image.x86,!image.dll else {return nil}
            let allowed:Set<String> = file==player ? ["d3d11.dll","dxgi.dll"]:[]
            guard image.imports.intersection(blocked).isSubset(of:allowed),
                  file != player || (image.createsDevice && image.imports.contains("d3d11.dll")) else {return nil}
            let modules=components.modules(image.imports,x86:false,beside:file,runtime:nil)
            // Both exports of the layer create a device. A sibling importing
            // d3d11 either creates another device or requires an absent export.
            guard components.complete,modules.allSatisfy({
                !$0.createsDevice && !$0.imports.contains("d3d11.dll") &&
                    $0.imports.intersection(blocked).isSubset(of:allowed)
            }) else {return nil}
        }
        for folder in folders {
            guard let names=try? Disk.fm.contentsOfDirectory(atPath:folder.path),names.count<=1024,
                  !names.contains(where:{blocked.contains($0.lowercased())}) else {return nil}
        }
        return path
    }

    static func options(_ game:Game, in library:Library, runtime:Runtime?=nil) -> GameOptions {
        var result=GameOptions.defaults(for:game.id)
        guard game.ready, !result.needsSeparateSession(game.id) else {return result}
        let root=library.common(game.folder)
        var extras=[URL]()
        guard Disk.directory(root),let candidates=try? players(root,extras:&extras) else {return result}
        var components=GameComponents()
        var unambiguous = !candidates.isEmpty
        var direct = game.id != Game.fallout
        var playersWithGraphics=0
        func inspect(_ file:URL) -> Image? {
            guard let image=try? dependencies(file) else {unambiguous=false;return nil}
            components.record(image,beside:file)
            return image
        }
        for file in extras+candidates {
            guard let image=inspect(file) else {continue}
            guard !image.dll else {unambiguous=false;continue}
            var imports=image.imports
            let dir=file.deletingLastPathComponent()
            let unity=dir.appendingPathComponent("UnityPlayer.dll")
            let launcher=extras.contains(file)
            if !launcher && (imports.contains("unityplayer.dll") || Disk.exists(unity)) {
                let data=file.deletingPathExtension().lastPathComponent+"_Data/globalgamemanagers"
                guard Disk.regularFile(dir.appendingPathComponent(data)),
                      let player=inspect(unity),player.dll,player.x86==image.x86 else {unambiguous=false;continue}
                imports.formUnion(player.imports)
                imports.remove("unityplayer.dll")
            }
            // Keep evidence tied to this executable, including its launcher.
            // A plug-in can merely query D3D capabilities or serialize shaders.
            // Only infer a new route from a single device-creating module.
            let modules=components.modules(imports,x86:image.x86,beside:file,runtime:runtime)
                .filter{!$0.imports.isDisjoint(with:graphicsAPIs)}
            var apis=imports.intersection(graphicsAPIs)
            if apis.isEmpty,let module=modules.first {
                apis=module.imports.intersection(graphicsAPIs)
                guard modules.count==1,apis.count==1,module.createsDevice else {unambiguous=false;continue}
            } else if modules.contains(where:{!$0.imports.intersection(graphicsAPIs).isSubset(of:apis)}) {
                unambiguous=false
            }
            guard !apis.isEmpty else {continue}
            guard !launcher else {unambiguous=false;continue}
            playersWithGraphics+=1
            if image.x86 || apis != ["d3d12.dll"] {direct=false}
            // A bundled wrapper can rely on the original renderer. Keep
            // both the initial and recovery paths untouched in that case.
            if wrappers.contains(where:{Disk.exists(dir.appendingPathComponent($0))}) {
                unambiguous=false
            }
            guard playersWithGraphics==1,unambiguous else {continue}
            let api:RenderTarget.API
            switch apis {
            case ["opengl32.dll"] where image.x86: api = .gl
            case ["d3d9.dll"] where image.x86: api = .dx9
            case ["d3d11.dll"]: api = .dx11
            case ["d3d12.dll"] where direct: api = .dx12
            case ["d3d11.dll","d3d12.dll"] where !image.x86: api = .dxgi
            default: continue
            }
            let path=game.folder+"\\"+file.path.dropFirst(root.path.count+1).replacingOccurrences(of:"/",with:"\\")
            result.target=RenderTarget(path:path.lowercased(),api:api)
        }
        if !unambiguous || !components.complete || playersWithGraphics != 1 {result.target=nil}
        if result.target?.api == .dx12 {result.graphics = .direct}
        if let runtime {result.builtinDLLs=components.prepare(in:runtime)}
        return result
    }

    struct Image {
        let x86:Bool
        let dll:Bool
        let imports:Set<String>
        let createsDevice:Bool
    }
    private enum Invalid:Error {case image}
    static func dependencies(_ file:URL,checkDevice:Bool=false,apple11Layer:Bool=false) throws -> Image {
        guard Disk.regularFile(file) else {throw Invalid.image}
        let fd=open(file.path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd>=0 else {throw Invalid.image}
        defer {close(fd)}
        var status=stat()
        guard fstat(fd,&status)==0, status.st_mode & S_IFMT == S_IFREG,status.st_nlink==1 else {throw Invalid.image}
        // Import names are usually packed together. Keep one window for this
        // descriptor only. Read ahead only after overlapping small requests
        // and never beyond the backing section or the original file length.
        var window=[UInt8]()
        var startOffset=0
        func read(_ offset:Int,_ size:Int,available:Int=0) throws -> [UInt8] {
            guard offset>=0,size>0,size<=8192,offset+size<=status.st_size else {throw Invalid.image}
            let delta=offset-startOffset
            if delta>=0,delta+size<=window.count {return Array(window[delta..<(delta+size)])}
            let nearby = available>0 && size<=256 && delta>=0 && delta<window.count
            let count=nearby ? min(1024,available,Int(status.st_size)-offset) : size
            var block=[UInt8](repeating:0,count:count)
            guard pread(fd,&block,count,off_t(offset))==count else {throw Invalid.image}
            if available>0 && size<=256 {
                window=block
                startOffset=offset
            }
            return count==size ? block:Array(block.prefix(size))
        }
        func short(_ bytes:[UInt8],_ offset:Int) -> Int {
            Int(bytes[offset]) | (Int(bytes[offset+1])<<8)
        }
        func word(_ bytes:[UInt8],_ offset:Int) -> Int {
            short(bytes,offset) | (short(bytes,offset+2)<<16)
        }
        let dos=try read(0,64)
        let pe=word(dos,60)
        guard short(dos,0)==0x5a4d,pe>=64,pe<=1024*1024 else {throw Invalid.image}
        let header=try read(pe,152)
        let count=short(header,6),length=short(header,20)
        let directory:Int
        switch (short(header,4),short(header,24)) {
        case (0x8664,0x20b):directory=24+112
        case (0x14c,0x10b):directory=24+96
        default:throw Invalid.image
        }
        let entries=word(header,directory-4)
        guard word(header,0)==0x4550,(1...96).contains(count),length<=4096,
              entries>=2,directory+entries*8<=24+length else {throw Invalid.image}
        let sections=try read(pe+24+length,count*40)
        func region(_ address:Int,_ limit:Int) throws -> [UInt8] {
            for base in stride(from:0,to:sections.count,by:40) {
                let delta=address-word(sections,base+12),raw=word(sections,base+16)
                guard delta>=0,delta<raw else {continue}
                return try read(word(sections,base+20)+delta,min(limit,raw-delta),available:raw-delta)
            }
            throw Invalid.image
        }
        // Inspect only named imports from the matching D3D descriptor. The
        // lookup table contains RVAs even in PE32+, not virtual addresses.
        var createsDevice=false
        var symbolsLeft=64
        func importsDevice(_ rva:Int,_ functions:Set<String>,requireAll:Bool) -> Bool {
            let width=directory==24+96 ? 4:8
            guard rva>0,symbolsLeft>0,let table=try? region(rva,symbolsLeft*width) else {return false}
            for i in 0..<(table.count/width) {
                let offset=i*width,entry=word(table,offset)
                symbolsLeft-=1
                // The optional forwarding PE exposes only two named entry
                // points. Do not guess ordinals, or accept an unterminated table.
                if width==8 && word(table,offset+4) != 0 {
                    if requireAll {return false}
                    continue
                }
                if entry==0 {return requireAll && i>0}
                guard entry<0x80000000,let symbol=try? region(entry+2,48),
                      let nul=symbol.firstIndex(of:0),
                      let name=String(bytes:symbol[..<nul],encoding:.ascii) else {
                    if requireAll {return false}
                    continue
                }
                if functions.contains(name) {
                    if !requireAll {return true}
                } else if requireAll {return false}
            }
            return false
        }
        func names(_ rva:Int,_ extent:Int,delayed:Bool) throws -> Set<String> {
            if rva==0 && extent==0 {return []}
            let strideSize=delayed ? 32:20
            guard rva>0,extent>=strideSize else {throw Invalid.image}
            let table=try region(rva,min(strideSize*129,extent))
            var result=Set<String>()
            guard table.count>=strideSize else {throw Invalid.image}
            for start in stride(from:0,through:table.count-strideSize,by:strideSize) {
                if table[start..<(start+strideSize)].allSatisfy({$0==0}) {return result}
                // Ignore legacy absolute-address delay descriptors.
                if delayed && word(table,start) != 1 {throw Invalid.image}
                let name=word(table,start+(delayed ? 4:12))
                guard name>0 else {throw Invalid.image}
                let data=try region(name,256)
                guard let end=data.firstIndex(of:0),end>0,
                      let dll=String(bytes:data[..<end],encoding:.ascii) else {throw Invalid.image}
                let key=dll.lowercased()
                result.insert(key)
                // Check every d3d11 descriptor, including delay imports after
                // a successful normal import. Other routes need just one match.
                let strict=apple11Layer && key=="d3d11.dll"
                if (strict || (checkDevice && !createsDevice)),let functions=deviceFunctions[key] {
                    var lookup=word(table,start+(delayed ? 16:0))
                    if !delayed && lookup==0 {lookup=word(table,start+16)}
                    let found=importsDevice(lookup,functions,requireAll:strict)
                    if strict && !found {throw Invalid.image}
                    createsDevice=found
                }
            }
            throw Invalid.image
        }
        var result=try names(word(header,directory+8),word(header,directory+12),delayed:false)
        if entries>=14 {
            let delay=try read(pe+directory+13*8,8)
            result.formUnion(try names(word(delay,0),word(delay,4),delayed:true))
        }
        // Reject in-place updates and atomic replacement during the scan.
        var final=stat(),path=stat()
        guard fstat(fd,&final)==0,final.st_size==status.st_size,final.st_nlink==1,
              final.st_mtimespec.tv_sec==status.st_mtimespec.tv_sec,
              final.st_mtimespec.tv_nsec==status.st_mtimespec.tv_nsec,
              final.st_ctimespec.tv_sec==status.st_ctimespec.tv_sec,
              final.st_ctimespec.tv_nsec==status.st_ctimespec.tv_nsec,
              lstat(file.path,&path)==0,path.st_dev==status.st_dev,path.st_ino==status.st_ino else {throw Invalid.image}
        return Image(x86:short(header,4)==0x14c,dll:short(header,22)&0x2000 != 0,
                     imports:result,createsDevice:createsDevice)
    }
}

/// Only Wine's own components can be restored. Never copy a game DLL into
/// the shared prefix or start an installer found in a game directory.
struct GameComponents {
    static let supported:Set<String> = {
        var names=["dinput8","dsound","xinput9_1_0","vcruntime140","vcruntime140_1",
                   "concrt140","msvcp140_1","msvcp140_2","msvcp140_atomic_wait",
                   "msvcp140_codecvt_ids","d3dcompiler_46","d3dcompiler_47"]
        for (prefix,range) in [("d3dx9_",24...43),("d3dx10_",33...43),("d3dx11_",42...43),
                               ("d3dcompiler_",33...43),("xinput1_",1...4),("xaudio2_",0...9),
                               ("x3daudio1_",0...7),("xapofx1_",1...5)] {
            names += range.map {prefix+String($0)}
        }
        for v in [80,90,100,110,120,140] {
            names.append("msvcp\(v)")
            if v != 140 {names.append("msvcr\(v)")}
            if v != 80 {names.append("vcomp\(v)")}
        }
        return Set(names.map {$0+".dll"})
    }()

    private struct Need:Hashable {
        let name:String
        let x86:Bool
    }
    private struct Probe:Hashable {
        let file:URL
        let x86:Bool
    }
    private typealias Source=(image:AutomaticGraphics.Image,file:URL)
    private var sources=[Source]()
    private var seen=Set<Probe>()
    private var images=[Probe:AutomaticGraphics.Image]()
    private var remaining=16
    private(set) var complete=true

    mutating func record(_ image:AutomaticGraphics.Image, beside file:URL) {
        sources.append((image,file))
    }

    // The runtime and graphics scans share a per-installation cache and
    // budget, but each executable walks its own reachable sibling DLLs.
    // A common renderer reached by two players must count for both.
    mutating func modules(_ imports:Set<String>,x86:Bool,beside file:URL,
                          runtime:Runtime?) -> [AutomaticGraphics.Image] {
        let folder=file.deletingLastPathComponent()
        let engine=runtime?.engine.appendingPathComponent(x86 ? "lib/wine/i386-windows":"lib/wine/aarch64-windows")
        var visited=Set<String>()
        var modules=[AutomaticGraphics.Image]()
        var index=0
        while index<=modules.count {
            let names=index==0 ? imports:modules[index-1].imports
            index+=1
            for name in names.sorted() {
                guard visited.insert(name).inserted,!Self.supported.contains(name),
                      !name.hasPrefix("api-ms-"), !name.hasPrefix("ext-ms-"),
                      name.wholeMatch(of:/[a-z0-9_][a-z0-9_.+-]*\.dll/) != nil else {continue}
                let local=folder.appendingPathComponent(name)
                let key=Probe(file:local,x86:x86)
                if let cached=images[key] {modules.append(cached);continue}
                guard !seen.contains(key) else {continue}
                guard seen.count<256 else {complete=false;return modules}
                seen.insert(key)
                guard Disk.exists(local) else {continue}
                // Never derive a route from a Wine system DLL proxy.
                if let engine,Disk.exists(engine.appendingPathComponent(name)) {continue}
                guard remaining>0 else {complete=false;return modules}
                remaining-=1
                guard let child=try? AutomaticGraphics.dependencies(local,checkDevice:true),
                      child.dll,child.x86==x86 else {complete=false;continue}
                images[key]=child
                modules.append(child)
                sources.append((child,local))
            }
        }
        return modules
    }

    func prepare(in rt:Runtime) -> [String]? {
        guard rt.x64==nil else {return nil}
        var needs=Set<Need>()
        var conflicts=Set<String>()
        var preserve=Set<String>()
        var checked=Set<Probe>()
        for (image,file) in sources {
            for name in image.imports.intersection(Self.supported) {
                let local=file.deletingLastPathComponent().appendingPathComponent(name)
                guard checked.insert(Probe(file:local,x86:image.x86)).inserted else {continue}
                if Disk.exists(local) {
                    // Rules cover the entire AppID. A valid sibling (including a
                    // launcher's copy) or an ambiguous file vetoes the override.
                    guard let sibling=try? AutomaticGraphics.dependencies(local),sibling.dll,
                          sibling.x86 != image.x86 else {
                        preserve.insert(name)
                        continue
                    }
                    conflicts.insert(name)
                }
                needs.insert(Need(name:name,x86:image.x86))
            }
        }
        var isolated=conflicts.subtracting(preserve)
        for need in needs {
            let name=need.name
            let arch=need.x86 ? "i386":"aarch64"
            let folder=need.x86 ? "syswow64":"system32"
            let src=rt.engine.appendingPathComponent("lib/wine/\(arch)-windows/\(name)")
            let dir=rt.prefix.appendingPathComponent("drive_c/windows/\(folder)")
            let dst=dir.appendingPathComponent(name)
            guard Disk.directory(dir), Disk.regularFile(src) else {
                isolated.remove(name)
                continue
            }
            // Like Wine prefix initialization, use the matching engine's PE
            // image. APFS clones are copy-on-write and fail on an existing
            // destination, even if Steam just installed a native DLL.
            if !Disk.exists(dst) {
                _ = clonefile(src.path,dst.path,UInt32(CLONE_NOFOLLOW_ANY))
            }
            // Never force a builtin if Steam supplied a different version.
            if isolated.contains(name) {
                guard let shared=try? Disk.read(dst,max:16*1024*1024),
                      let builtin=try? Disk.read(src,max:16*1024*1024), shared==builtin else {
                    isolated.remove(name)
                    continue
                }
            }
        }
        return isolated.isEmpty ? nil:isolated.sorted()
    }
}
