// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation

/// Only complete, paired Steam events count. The path is a comparison key,
/// never a command. Do not retain arguments, account data or the raw log.
struct GameExits: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        let path:String, start:Date, end:Date, code:UInt32
        // A game can fault during teardown after the player chose Quit.
        // Preserve the raw failure for diagnostics and component rescans.
        var ambiguousShutdown=false
        var suggestsRendererChange:Bool {graphicsFailure || (abnormal && !ambiguousShutdown)}
        var abnormal:Bool {
            // Exclude cancellation, routine non-zero exits, invalid images
            // and missing dependencies. An exit code isn't a diagnosis.
            // Do not include the whole 0x8000xxxx range (e.g. E_FAIL).
            [0x80000001,0x80000002,0x80000003,0x80000004,0x80000101,0x8000dead,
             0xc0000005,0xc0000374,0xc0000409,0xc00000fd].contains(code)
        }
        var dependencyFailure:Bool {
            // Invalid image, missing DLL, ordinal, entry point or DLL init.
            [0xc000007b,0xc0000135,0xc0000138,0xc0000139,0xc0000142].contains(code)
        }
        var graphicsFailure:Bool {
            // D3D9 driver error, lost/unavailable device or DXGI
            // unsupported/removed/hung/reset. Don't pin a broken fallback.
            [0x88760827,0x88760868,0x8876086a].contains(code) ||
                (0x887a0004...0x887a0007).contains(code)
        }
    }
    private(set) var games=[UInt32:[Run]]()
    init() {}
    init(_ text:String, formatter:DateFormatter) {
        struct Attempt {
            var starts=[UInt32:(String,Date)]()
            var completed=[UInt32:Run]()
            var invalid=false
        }
        var attempts=[UInt32:Attempt]()
        let tracked = #"as a tracked process ""#
        let root = #"c:\program files (x86)\steam\steamapps\common\"#
        for line in text.split(whereSeparator:\.isNewline) {
            guard line.hasPrefix("["),line.dropFirst(20).hasPrefix("] ") else {continue}
            let fields=line.dropFirst(22).split(separator:" ",maxSplits:2)
            guard fields.count==3,let id=UInt32(fields[1]),id>0 else {continue}
            let body=fields[2], closing=fields[0]=="Remove" && body=="from running list"
            guard closing || (fields[0]=="AppID" &&
                    (body.hasPrefix("adding PID ") || body.hasPrefix("no longer tracking PID "))) else {continue}
            let stamp=String(line.dropFirst().prefix(19))
            guard let time=formatter.date(from:stamp),formatter.string(from:time)==stamp else {
                attempts[id,default:Attempt()].invalid=true
                continue
            }
            if closing {
                guard let attempt=attempts.removeValue(forKey:id),!attempt.invalid,
                      attempt.starts.count==attempt.completed.count else {continue}
                let runs=attempt.completed.values.filter{!$0.path.isEmpty}
                let byPath=Dictionary(grouping:runs,by:\.path)
                let unique=runs.filter{$0.end<=time && byPath[$0.path]?.count==1}
                let launchers=unique.filter{$0.code==0 && $0.path.hasSuffix("launcher.exe")}
                for var run in unique.sorted(by:{$0.path<$1.path}) {
                    if run.code==0xc0000005,run.end.timeIntervalSince(run.start)>=90,
                       launchers.count==1,let launcher=launchers.first,
                       launcher.start<=run.start,launcher.end==run.end,
                       launcher.path.prefix(while:{$0 != "\\"})==run.path.prefix(while:{$0 != "\\"}) {
                        run.ambiguousShutdown=true
                    }
                    games[id,default:[]].append(run)
                }
            } else if body.hasPrefix("adding PID ") {
                let fields=body.dropFirst("adding PID ".count).split(separator:" ",maxSplits:1)
                guard fields.count==2,let pid=UInt32(fields[0]),pid>0,
                      attempts[id]?.starts[pid]==nil else {
                    attempts[id,default:Attempt()].invalid=true
                    continue
                }
                var value=fields[1][...]
                var key=""
                if value.hasPrefix(tracked) {
                    value=value.dropFirst(tracked.count)
                    if value.first=="\"" {value=value.dropFirst()}
                    if value.hasPrefix(#"\\?\"#) || value.hasPrefix(#"\??\"#) {value=value.dropFirst(4)}
                    if let end=value.firstIndex(of:"\""),value[..<end].utf8.count<=root.utf8.count+1024 {
                        let name=value[..<end].lowercased().replacingOccurrences(of:"/",with:"\\")
                        let path=name.dropFirst(root.count)
                        let parts=path.split(separator:"\\",omittingEmptySubsequences:false)
                        if name.hasPrefix(root),path.hasSuffix(".exe"),parts.count>=2,
                           parts.allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(":")}) {
                            key=String(path)
                        }
                    }
                }
                attempts[id,default:Attempt()].starts[pid]=(key,time)
            } else {
                let parts=body.dropFirst("no longer tracking PID ".count).components(separatedBy:", exit code ")
                guard parts.count==2,let pid=UInt32(parts[0]),
                      let (path,start)=attempts[id]?.starts[pid],start<=time,
                      attempts[id]?.completed[pid]==nil,
                      let code=Int32(parts[1]).map({UInt32(bitPattern:$0)}) ?? UInt32(parts[1]) else {
                    attempts[id,default:Attempt()].invalid=true
                    continue
                }
                attempts[id]?.completed[pid]=Run(path:path,start:start,end:time,code:code)
            }
        }
    }
}

enum Recovery:String,Codable,Sendable {case nativeGL, wine9, sync9, metal3, vulkan12}

struct RenderTarget:Codable,Equatable,Sendable {
    enum API:String,Codable,Sendable {
        case gl, dx9, dx11, dx12, dxgi
        var alternatives:[Recovery] {
            switch self {
            case .gl:return [.nativeGL]
            case .dx9:return [.wine9,.sync9]
            case .dx12:return [.metal3,.vulkan12]
            // An exit code cannot establish a rendering defect or tell us
            // which API a mixed player used. DXGI overrides affect the
            // entire Steam application, including its launcher.
            case .dx11, .dxgi:return []
            }
        }
    }
    let path:String
    let api:API
}

/// The index only moves forward within an installation. A failed final
/// alternative restores the default and stays there until the next update.
struct RenderTrial:Codable,Equatable,Sendable {
    let target:RenderTarget
    let build:UInt64
    let installedAt:UInt64
    let since:Date
    let index:Int
    var route:Recovery? {
        let list=target.api.alternatives
        return list.indices.contains(index) ? list[index]:nil
    }
    static func next(_ game:Game, target:RenderTarget, history:GameExits, previous:Self?,
                     standardDPI:Bool, now:Date=Date()) -> Self? {
        // Drop saved indices from older policies before considering history.
        guard game.ready,game.installedAt>0,game.build>0,
              !target.api.alternatives.isEmpty else {return nil}
        let runs=(history.games[game.id] ?? []).filter {
            $0.path==target.path && $0.start.timeIntervalSince1970>=Double(game.installedAt) &&
            $0.end<=now && now.timeIntervalSince($0.end)<=7*86400
        }
        // WineD3D's GL fullscreen blit can crop the scene on a Retina
        // desktop. Skip it unless the Wine prefix is known to use 96 DPI.
        func select(_ index:Int) -> Self {
            let step = index==0 && target.api == .dx9 && !standardDPI ? 1:index
            return Self(target:target,build:game.build,installedAt:game.installedAt,since:now,index:step)
        }
        func repeated(_ attempts:[GameExits.Run]) -> Bool {
            guard let last=attempts.last else {return false}
            for run in attempts.dropLast().suffix(4).reversed() {
                if run.code==0 && run.end.timeIntervalSince(run.start)<90 {continue}
                return run.suggestsRendererChange && run.code==last.code && run.end<last.start
            }
            return false
        }
        if let old=previous, old.target==target,old.build==game.build,old.installedAt==game.installedAt {
            if old.route == .wine9 && !standardDPI {return select(old.index+1)}
            guard old.route != nil,let last=runs.last,last.start>old.since,
                  last.suggestsRendererChange else {return old}
            // A proven route survives an isolated, non-specific crash. Only
            // count sessions that actually ran after this trial began.
            let trialRuns=runs.filter{$0.start>old.since}
            if !last.graphicsFailure,trialRuns.contains(where:{
                $0.code==0 && $0.end.timeIntervalSince($0.start)>=90 && $0.end<last.start
            }),!repeated(trialRuns) {return old}
            return select(old.index+1)
        }
        guard let last=runs.last,last.suggestsRendererChange else {return nil}
        // Only a startup rejection from the matching graphics API permits
        // switching on a single exit. Device loss can be transient.
        let unsupported = (target.api == .dx9 && last.code==0x8876086a) ||
            (target.api == .dx12 && last.code==0x887a0004)
        if unsupported && last.end.timeIntervalSince(last.start)<=30 {return select(0)}
        return repeated(runs) ? select(0):nil
    }
}

/// The two DX11 hosts share a Steam log. Only a submitted Apple launch
/// creates a pending observation. A completed observation cannot absorb
/// another exit, even when the next DXMT session uses the same executable.
struct Apple11Trial: Codable, Equatable, Sendable {
    private enum State: String, Codable, Sendable { case pending, failed, blocked }
    let id:UInt32
    let build:UInt64
    let installedAt:UInt64
    let path:String
    let since:Date
    private let state:State
    private let failure:UInt32?

    var pending:Bool {state == .pending}
    var blocked:Bool {state == .blocked}

    // Retire an unconfirmed launch before another provider can own the log.
    func consumingPending() -> Self? {pending ? nil:self}

    private func matches(_ game:Game, path:String, now:Date) -> Bool {
        game.ready && game.transfer == nil && game.id == id &&
        build > 0 && game.build == build && installedAt > 0 && game.installedAt == installedAt &&
        self.path == path.lowercased() && self.path.hasPrefix(game.folder.lowercased()+"\\") &&
        since.timeIntervalSince1970 >= Double(installedAt) && since <= now &&
        now.timeIntervalSince(since) <= 7*86400
    }

    static func started(_ game:Game, path:String, previous:Self?, now:Date=Date()) -> Self {
        // Carry only the immediately preceding, confirmed fault.
        let repeatable = previous?.state == .failed && previous?.matches(game,path:path,now:now) == true
        return Self(id:game.id,build:game.build,installedAt:game.installedAt,path:path.lowercased(),
                    since:now,state:.pending,failure:repeatable ? previous?.failure:nil)
    }

    static func evaluated(_ game:Game, path:String, previous:Self?, history:GameExits,
                          now:Date=Date()) -> Self? {
        guard let old=previous,old.matches(game,path:path,now:now) else {return nil}
        guard old.pending else {return old}

        // Steam timestamps have one-second precision. A hot launch can
        // start in the request second, but it must finish strictly later.
        let second=old.since.timeIntervalSince1970.rounded(.down)
        let launchWindow:TimeInterval=180, startup:TimeInterval=30
        guard let run=history.games[game.id]?.first(where:{
            $0.path==old.path && $0.start.timeIntervalSince1970>=second
        }) else {
            return now.timeIntervalSince(old.since)<=launchWindow+startup ? old:nil
        }
        guard run.end>old.since,run.end<=now,run.start.timeIntervalSince(old.since)<=launchWindow,
              !run.ambiguousShutdown else {return nil}

        // Device removed/hung/reset can happen well after loading. Only two
        // independent submissions with the same explicit DXGI result count.
        // Generic faults during play or teardown never switch providers.
        let startupFault = run.end.timeIntervalSince(run.start)<=startup &&
            (run.code==0x887a0004 || run.abnormal || run.code==3)
        guard startupFault || (0x887a0005...0x887a0007).contains(run.code) else {return nil}
        let block = run.code==0x887a0004 || run.code==old.failure
        return Self(id:old.id,build:old.build,installedAt:old.installedAt,path:old.path,
                    since:old.since,state:block ? .blocked:.failed,failure:run.code)
    }
}
