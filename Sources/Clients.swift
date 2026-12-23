// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import AppKit
import Foundation
import Darwin

/// Match mapped executables at the *exact* WispFerry paths. A Wine service can
/// have an ordinary handle to an exe. Only the txt records represent processes
/// running it. Never use a process name to find somebody else's Steam.
struct ClientWindows: Sendable {
    struct Executables: Equatable, Sendable {
        var primary=Set<pid_t>()
        var helpers=Set<pid_t>()
        var running:Bool {!primary.isEmpty || !helpers.isEmpty}
        var all:Set<pid_t> {primary.union(helpers)}
        /// The UI lives in the browser helper. The broker has a hidden
        /// placeholder even after Steam's close button sends it to the tray.
        func storefront(in rows:[[String:Any]]) -> pid_t? {
            var best:pid_t?,area=0.0
            for row in rows {
                guard let pid=(row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,helpers.contains(pid),
                      row[kCGWindowIsOnscreen as String] as? Bool == true,
                      (row[kCGWindowLayer as String] as? NSNumber)?.intValue==0,
                      (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                      let rect=row[kCGWindowBounds as String] as? [String:Any],
                      let w=rect["Width"] as? Double,let h=rect["Height"] as? Double,
                      w>=300,h>=220,w*h>area else {continue}
                best=pid
                area=w*h
            }
            return best
        }
        func canRestore(_ current:Self) -> Bool {
            primary.count==1 && current.primary==primary && !helpers.isDisjoint(with:current.helpers)
        }
        @MainActor func visibleSteam() -> pid_t? {
            let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
            return storefront(in:rows as? [[String:Any]] ?? [])
        }
    }
    let primary:URL
    let helper:URL

    fileprivate static func lsof(_ args:[String]) throws -> String {
        let command=Process(), pipe=Pipe()
        command.executableURL=URL(fileURLWithPath:"/usr/sbin/lsof")
        command.arguments=["-nP"]+args
        command.standardOutput=pipe
        command.standardError=pipe
        try command.run()
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        // lsof returns 1 when just one of several paths is open.
        guard command.terminationReason == .exit,[0,1].contains(command.terminationStatus),
              data.count < 256*1024, let text=String(data:data,encoding:.utf8),
              !text.split(separator:"\n").contains(where:{$0.hasPrefix("lsof:")}) else {
            throw SteamError.message("无法核实已有的 Windows 窗口。为避免重复启动，请稍后再试。")
        }
        return text
    }

    func parse(_ text:String) -> Executables {
        var p:pid_t?, executable=false, result=Executables()
        for line in text.split(separator:"\n") {
            switch line.first {
            case "p": p=pid_t(line.dropFirst());executable=false
            case "f": executable=line=="ftxt"
            case "n":
                guard executable,let p,p>1 else {continue}
                let name=line.dropFirst()
                if name==primary.path || name==primary.resolvingSymlinksInPath().path {result.primary.insert(p)}
                if name==helper.path || name==helper.resolvingSymlinksInPath().path {result.helpers.insert(p)}
            default:break
            }
        }
        return result
    }
    func inspect() throws -> Executables {
        let files=[primary,helper].filter{Disk.exists($0)}
        guard !files.isEmpty else {return Executables()}
        for f in files {
            guard Disk.regularFile(f) else {
                throw Disk.unsafe
            }
        }
        return try parse(Self.lsof(["-Fpfn"]+files.map(\.path)))
    }

    /// Prefer the largest actual app window. Steam's window normally belongs
    /// to steamwebhelper, while the launcher and renderer children are headless.
    @MainActor static func activate(_ clients:Executables) -> Bool {
        guard clients.running else {return false}
        let known=["app.mach9.loader","org.winehq.wine","com.metalsharp.wine"]
        let ids=clients.all
        var sizes=[pid_t:Double]()
        if let list=CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] {
            for row in list {
                guard let pid=(row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,ids.contains(pid),
                      (row[kCGWindowLayer as String] as? NSNumber)?.intValue==0,
                      let rect=row[kCGWindowBounds as String] as? [String:Any],
                      let w=rect["Width"] as? Double, let h=rect["Height"] as? Double,w>=128,h>=80 else {continue}
                sizes[pid]=max(sizes[pid] ?? 0,w*h)
            }
        }
        let ordered=ids.sorted { a,b in
            let aa=sizes[a] ?? 0,bb=sizes[b] ?? 0
            if aa != bb {return aa>bb}
            if clients.helpers.contains(a) != clients.helpers.contains(b) {return clients.helpers.contains(a)}
            return a<b
        }
        for pid in ordered {
            guard let app=NSRunningApplication(processIdentifier:pid),!app.isTerminated,
                  let ident=app.bundleIdentifier,known.contains(ident),
                  app.activationPolicy == .regular || (app.activationPolicy == .accessory && sizes[pid] != nil)
            else {continue}
            if app.isHidden {_=app.unhide()}
            if app.isActive || app.activate(options:[.activateAllWindows]) {return true}
        }
        return false
    }
}

/// A matching Windows name alone cannot distinguish two Wine prefixes.
/// Never start an executable from this list. Only match PIDs which actually
/// map a regular EXE in a verified Steam library directory.
struct GameWindows: Sendable {
    let library: Library

    func candidates(_ list:String, games:[Game]) -> [UInt32:[pid_t:URL]] {
        let base = #"C:\Program Files (x86)\Steam\steamapps\common\"#
        let local=library.apps.appendingPathComponent("common").path+"/"
        let folders=Dictionary(grouping:games,by:{$0.folder.lowercased()})
        var result=[UInt32:[pid_t:URL]]()
        for row in list.split(separator:"\n") {
            guard row.utf8.count<=4096 else {continue}
            let pair=row.split(maxSplits:1,whereSeparator:{$0.isWhitespace})
            guard pair.count==2,let pid=pid_t(pair[0]),pid>1 else {continue}
            let raw=pair[1].drop(while:{$0.isWhitespace})
            guard raw.lowercased().hasSuffix(".exe") else {continue}
            let relative:Substring
            if raw.hasPrefix(local) {
                relative=raw.dropFirst(local.count)
            } else {
                var command=raw.replacingOccurrences(of:"/",with:"\\")[...]
                if command.hasPrefix(#"\\?\"#) || command.hasPrefix(#"\??\"#) {command=command.dropFirst(4)}
                guard command.prefix(base.count).lowercased()==base.lowercased() else {continue}
                relative=command.dropFirst(base.count)
            }
            let parts=relative.split(omittingEmptySubsequences:false,whereSeparator:{$0=="\\" || $0=="/"})
            guard parts.count>=2,parts.count<=32,let entries=folders[parts[0].lowercased()],
                  entries.count==1,let game=entries.first,game.ready,
                  let exe=parts.last?.lowercased(),
                  !["crashreportclient.exe","unitycrashhandler32.exe","unitycrashhandler64.exe","cefsubprocess.exe"].contains(exe),
                  parts.allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains(":")})
            else {continue}
            let url=parts.dropFirst().reduce(library.common(game.folder)) {$0.appendingPathComponent(String($1))}
            if Disk.regularFile(url) {result[game.id,default:[:]][pid]=url}
        }
        return result
    }

    func inspect(_ games:[Game]) throws -> [UInt32:Set<pid_t>] {
        guard games.contains(where:\.ready) else {return [:]}
        let command=Process(),pipe=Pipe()
        command.executableURL=URL(fileURLWithPath:"/bin/ps")
        // comm has only the image path, never arguments or environment.
        command.arguments=["-A","-ww","-o","pid=,comm="]
        command.standardOutput=pipe
        command.standardError=FileHandle.nullDevice
        try command.run()
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        guard command.terminationStatus==0, data.count<8*1024*1024 else {
            throw SteamError.message("无法检查游戏状态，请稍后重试。")
        }
        let possible=candidates(String(decoding:data,as:UTF8.self),games:games)
        var running=[UInt32:Set<pid_t>]()
        for (id,files) in possible {
            for (path,group) in Dictionary(grouping:files,by:{$0.value.path}) {
                let pids=group.map(\.key)
                let output=try ClientWindows.lsof(["-a","-d","txt","-p",pids.map(String.init).joined(separator:","),"-Fpf",path])
                let owned=Set(output.split(separator:"\n").compactMap {line in
                    line.first == "p" ? pid_t(line.dropFirst()) : nil
                }).intersection(pids)
                if !owned.isEmpty {running[id,default:[]].formUnion(owned)}
            }
        }
        return running
    }
}

extension Runtime {
    var steamWindows:ClientWindows {
        ClientWindows(primary:client,helper:library.steam.appendingPathComponent("bin/cef/cef.win64/steamwebhelper.exe"))
    }

    func clientHost(_ ids:ClientWindows.Executables) throws -> Runtime {
        if appleOwner != nil,ids.running,ids.primary.count != 1 {throw SteamQuitRequest.changed}
        guard ids.primary.count==1,let pid=ids.primary.first,largeImageEngine==nil else {return self}
        let loaded=try ClientWindows.lsof(["-a","-d","txt","-p",String(pid),"-Fn"])
        let paths=Set(loaded.split(separator:"\n").filter{$0.hasPrefix("n/")}.map {String($0.dropFirst())})
        let module="lib/wine/"+(x64==nil ? "aarch64":"x86_64")+"-unix/ntdll.so"
        if paths.contains(binaryRoot.appendingPathComponent(module).path) {return self}
        throw SteamError.message("无法确认当前 Steam 使用的 \(Edition.name) 版本。请在 Windows Steam 菜单中正常退出后再打开。")
    }

    func showExistingSteam() async throws -> String? {
        let ids=try steamWindows.inspect()
        guard ids.running else {return nil}
        let waiting="Windows Steam 正在启动、更新或退出，未重复启动。"
        if await focusSteam(ids) {return "已切换到当前 Windows Steam。"}
        // Activating a Wine process cannot restore a closed-to-tray window.
        // Use the client's own library command once, only on the same live
        // prefix and client. Never dispatch a Mac steam:// URL to LaunchServices.
        guard ids.canRestore(ids),let active=try activeSession(),
              ids.canRestore(try steamWindows.inspect()) else {return waiting}
        if await focusSteam(ids) {return "已切换到当前 Windows Steam。"}
        try active.send(active.command(.open),restoring:ids)
        for attempt in 0..<12 {
            if attempt>0 {try await Task.sleep(for:.milliseconds(200))}
            if await focusSteam(ids) {return "已恢复 Windows Steam 窗口。"}
        }
        let latest=try steamWindows.inspect()
        if latest.primary==ids.primary,await focusSteam(latest) {return "已恢复 Windows Steam 窗口。"}
        return "已请求 Steam 显示游戏库，暂未检测到窗口。请等客户端完成加载后再试。"
    }

    @MainActor private func focusSteam(_ ids:ClientWindows.Executables) -> Bool {
        guard let pid=ids.visibleSteam() else {return false}
        return ClientWindows.activate(.init(helpers:[pid]))
    }

    // A Steam confirmation can appear behind its own library if we raise
    // every Wine window after the URI. Focus the storefront before delivery.
    @MainActor func presentLibrary(_ ids:ClientWindows.Executables) {
        guard NSRunningApplication.current.isActive,ids.primary.count==1 else {return}
        _=focusSteam(ids)
    }
}
