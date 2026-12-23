// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import Darwin

// All library input is local to this prefix. Never treat paths, command lines
// or launch options in an ACF as an executable or as command arguments.
enum Disk {
    static var fm: FileManager { .default }
    static let unsafe = SteamError.message("\(Edition.name) 目录无效或包含链接，未操作其他位置。")
    static func directory(_ url: URL) -> Bool {
        var s = stat()
        return lstat(url.path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR &&
            url.standardizedFileURL.path == url.resolvingSymlinksInPath().path
    }
    static func exists(_ url: URL) -> Bool {
        var s = stat()
        return lstat(url.path, &s) == 0
    }
    // APFS may preserve Valve's lower-case "steam.exe" after an update.
    // lstat checks the final component without following a symlink. The
    // parent hierarchy still has to be canonical and unique.
    static func regularFile(_ url:URL) -> Bool {
        var s=stat()
        return directory(url.deletingLastPathComponent()) && lstat(url.path,&s)==0 &&
               s.st_mode & S_IFMT == S_IFREG && s.st_nlink==1
    }
    // macOS lsof can print a matching PID *and* return status 1 when only a
    // subset of paths is open. Require no matches and no diagnostics.
    static func noOpenFiles(_ paths:[URL],recursive:Bool=false) throws -> Bool {
        guard !paths.isEmpty, !recursive || paths.count==1 else {throw unsafe}
        let check=Process()
        check.executableURL=URL(fileURLWithPath:"/usr/sbin/lsof")
        check.arguments=["-nP","-t"] + (recursive ? ["+D"]:[]) + paths.map(\.path)
        let report=Pipe()
        check.standardOutput=report
        check.standardError=report
        try check.run()
        let contents=report.fileHandleForReading.readDataToEndOfFile()
        check.waitUntilExit()
        return check.terminationReason == .exit && check.terminationStatus==1 && contents.isEmpty
    }
    static func make(_ url: URL, under base: URL) throws {
        let start = base.path
        guard directory(base), url.standardizedFileURL.path.hasPrefix(start + "/") else { throw unsafe }
        var current = base
        for part in url.standardizedFileURL.path.dropFirst(start.count).split(separator: "/") {
            current.appendPathComponent(String(part), isDirectory: true)
            if !exists(current) {
                guard mkdir(current.path, 0o700) == 0 || errno == EEXIST else { throw unsafe }
            }
            guard directory(current) else { throw unsafe }
        }
    }
    static func read(_ url: URL, max: Int) throws -> Data {
        guard directory(url.deletingLastPathComponent()) else { throw unsafe }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw unsafe }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var s = stat()
        guard fstat(fd,&s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size > 0, s.st_size <= max,
              s.st_nlink == 1, s.st_size < Int.max,
              let data = try input.read(upToCount: Int(s.st_size) + 1), data.count == s.st_size else {throw unsafe}
        return data
    }
    static func replace(_ data: Data, _ dest: URL) throws {
        guard directory(dest.deletingLastPathComponent()) else {throw unsafe}
        if exists(dest) {
            let old = try read(dest, max: max(16*1024*1024,data.count))
            if old == data { return }
        }
        try data.write(to: dest, options: .atomic)
    }
}

// Steam records network transfer and the installation of decompressed files
// separately. Report only a measured phase. The two totals aren't additive.
struct SteamTransfer: Equatable, Sendable {
    enum Phase: String, Sendable { case download = "下载", staging = "安装" }
    let phase: Phase
    let completed: UInt64
    let total: UInt64
    var fraction: Double {Double(completed) / Double(total)}
    var label: String {"\(phase.rawValue) \(min(99,Int(fraction * 100)))%"}
    var detail: String {
        let bytes = [completed,total].map {
            ByteCountFormatter.string(fromByteCount:Int64(clamping:$0),countStyle:.file)
        }
        return label + "  ·  " + bytes.joined(separator:" / ")
    }
    static func read(_ fields: [String:String]) -> (complete:Bool, progress:SteamTransfer?) {
        for (phase,total,done) in [(Phase.download,"bytestodownload","bytesdownloaded"),
                                   (Phase.staging,"bytestostage","bytesstaged")] {
            guard let a=UInt64(fields[total] ?? "0"),let b=UInt64(fields[done] ?? "0"),b<=a else {
                return (false,nil)
            }
            if b<a {return (false,SteamTransfer(phase:phase,completed:b,total:a))}
        }
        return (true,nil)
    }
}

struct Game: Identifiable, Equatable, Sendable {
    static let fallout: UInt32 = 377160
    static let wukongBenchmark: UInt32 = 3132990
    let id: UInt32
    let name: String
    let folder: String
    let ready: Bool
    let size: Int64
    let build: UInt64
    var transfer: SteamTransfer? = nil
    var installedAt: UInt64 = 0
    enum Activity: Sendable { case idle, starting, running }
    var activity: Activity = .idle
    var title: String {
        switch id {
        case Self.fallout: return "辐射 4"
        case Self.wukongBenchmark: return "黑神话：悟空 性能测试工具"
        default: return name
        }
    }
    var eyebrow: String {
        switch id {
        case Self.fallout: return "FALLOUT  4"
        case Self.wukongBenchmark: return "BLACK MYTH  /  BENCHMARK"
        default: return "STEAM  /  \(id)"
        }
    }
    var detail: String {
        guard ready else { return transfer?.detail ?? "等待 Steam 完成安装或更新" }
        let disk = size > 0 ? ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : "已安装"
        switch id {
        case Self.fallout: return "64 位   ·   DirectX 11   ·   \(disk)"
        case Self.wukongBenchmark: return "64 位   ·   性能测试   ·   \(disk)"
        default: return "Steam   ·   \(disk)"
        }
    }
}

// Valve's quoted KeyValues subset used by appmanifest files. Only retain
// selected direct properties of AppState. Skip nested depot/user dictionaries.
private struct KeyValues {
    enum ParseError: Error { case invalid }
    let b: [UInt8]
    var i = 0
    init(_ data: Data) {
        b = Array(data)
        if b.starts(with: [239,187,191]) { i = 3 }
    }
    mutating func spaces() {
        while i < b.count {
            switch b[i] {
            case 9,10,13,32: i += 1
            case 47 where i+1 < b.count && b[i+1] == 47:
                while i < b.count && b[i] != 10 {i += 1}
            default: return
            }
        }
    }
    mutating func eat(_ x: UInt8) -> Bool {
        spaces()
        guard i < b.count && b[i] == x else { return false }
        i += 1
        return true
    }
    mutating func quoted(keep: Bool) throws -> String {
        guard eat(34) else { throw ParseError.invalid }
        var result: [UInt8] = []
        while i < b.count {
            let ch = b[i]; i += 1
            if ch == 34 {
                guard let value = String(bytes: result, encoding: .utf8) else {throw ParseError.invalid}
                return value
            }
            guard ch >= 32 else {throw ParseError.invalid}
            if ch == 92 {
                guard i < b.count else {throw ParseError.invalid}
                let next = b[i]; i += 1
                if keep {
                    guard next == 92 || next == 34 else { throw ParseError.invalid }
                    result.append(next)
                }
            } else if keep {result.append(ch)}
            guard result.count <= 1024 else {throw ParseError.invalid}
        }
        throw ParseError.invalid
    }
    mutating func values(_ depth: Int = 0) throws -> [String:String] {
        guard depth <= 16, eat(123) else { throw ParseError.invalid }
        var out = [String:String]()
        while !eat(125) {
            let key = try quoted(keep: depth == 0).lowercased()
            spaces()
            guard i < b.count else { throw ParseError.invalid }
            if b[i] == 123 { _ = try values(depth + 1); continue }
            switch key {
            case "appid","name","installdir","stateflags","sizeondisk","buildid","lastupdated","bytestodownload","bytesdownloaded","bytestostage","bytesstaged":
                guard out[key] == nil else {throw ParseError.invalid}
                out[key] = try quoted(keep: true)
            default: _ = try quoted(keep: false)
            }
        }
        return out
    }
    mutating func app() throws -> [String:String] {
        guard try quoted(keep: true).lowercased() == "appstate" else {throw ParseError.invalid}
        let out = try values()
        spaces()
        guard i == b.count else { throw ParseError.invalid }
        return out
    }
}

struct Library: Sendable {
    let steam: URL
    var apps: URL { steam.appendingPathComponent("steamapps", isDirectory:true) }
    func common(_ folder: String) -> URL { apps.appendingPathComponent("common").appendingPathComponent(folder) }
    func game(_ id: UInt32) -> Game? {
        guard id != 0, id != 228980 else { return nil }
        let file = apps.appendingPathComponent("appmanifest_\(id).acf")
        guard let data = try? Disk.read(file, max: 2*1024*1024) else { return nil }
        var parser = KeyValues(data)
        guard let fields = try? parser.app(), fields["appid"] == String(id),
              let name = fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.count <= 200, name.rangeOfCharacter(from: .controlCharacters) == nil,
              let folder = fields["installdir"], !folder.isEmpty, folder != ".", folder != "..",
              !folder.hasSuffix("."), !folder.hasSuffix(" "),
              folder.rangeOfCharacter(from: CharacterSet(charactersIn:"/\\:*?\"<>|").union(.controlCharacters)) == nil,
              let state = UInt32(fields["stateflags"] ?? ""), state != 1 else {return nil}
        let build = UInt64(fields["buildid"] ?? "") ?? 0
        let transfer = SteamTransfer.read(fields)
        let installed = state == 4 && transfer.complete && build > 0 && Disk.directory(common(folder))
        return Game(id:id, name:name, folder:folder, ready:installed,
                    size:max(0,Int64(fields["sizeondisk"] ?? "") ?? 0), build:build,transfer:transfer.progress,
                    installedAt:UInt64(fields["lastupdated"] ?? "") ?? 0)
    }
    func scan() -> [Game] {
        guard Disk.directory(apps), let items = try? Disk.fm.contentsOfDirectory(atPath:apps.path) else {return []}
        return items.compactMap { item -> Game? in
            guard item.hasPrefix("appmanifest_"), item.hasSuffix(".acf"),
                  let id = UInt32(item.dropFirst(12).dropLast(4)),
                  item == "appmanifest_\(id).acf" else {return nil}
            return game(id)
        }.sorted { a,b in
            if a.ready != b.ready { return a.ready }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    func play(_ id: UInt32) throws -> [String] {
        guard game(id)?.ready == true else {
            throw SteamError.message("游戏还没有安装完成，请到 Windows Steam 查看下载或更新。")
        }
        return ["-applaunch", String(id)]
    }
    // An uninstall must account for hidden shared redistributables too.
    // A broken manifest cannot establish exclusive ownership of a folder.
    func ownsDirectory(_ game:Game) throws -> Bool {
        guard game.ready,game.activity == .idle,self.game(game.id)==game,
              game.folder.lowercased() != "steamworks shared",Disk.directory(apps) else {return false}
        var target=stat()
        guard lstat(common(game.folder).path,&target)==0 else {return false}
        let files=try Disk.fm.contentsOfDirectory(atPath:apps.path)
        let own="appmanifest_\(game.id).acf"
        guard files.contains(own) else {return false}
        for file in files where file != own && file.lowercased().hasPrefix("appmanifest_") && file.lowercased().hasSuffix(".acf") {
            var parser=KeyValues(try Disk.read(apps.appendingPathComponent(file),max:2*1024*1024))
            let fields=try parser.app()
            guard let id=UInt32(fields["appid"] ?? ""),file=="appmanifest_\(id).acf",id != game.id,
                  let folder=fields["installdir"], !folder.isEmpty,folder != ".",folder != "..",
                  !folder.contains("/"),!folder.contains("\\"),!folder.contains(":"),
                  folder.caseInsensitiveCompare(game.folder) != .orderedSame else {return false}
            var other=stat()
            if lstat(common(folder).path,&other)==0 {
                guard other.st_mode & S_IFMT == S_IFDIR,
                      target.st_dev != other.st_dev || target.st_ino != other.st_ino else {return false}
            } else if errno != ENOENT {return false}
        }
        return true
    }
    // Fail closed if a manifest is malformed or Steam has staged work in progress.
    func clearForSwitch(allowEmpty:Bool=false) -> Bool {
        guard Disk.directory(apps),let list=try? Disk.fm.contentsOfDirectory(atPath:apps.path) else {return false}
        let downloads=apps.appendingPathComponent("downloading")
        if Disk.exists(downloads) {
            guard Disk.directory(downloads), let entries=try? Disk.fm.contentsOfDirectory(atPath:downloads.path),
                  entries.allSatisfy({$0==".DS_Store"}) else {return false}
        }
        let items=list.filter{$0.hasPrefix("appmanifest_") && $0.hasSuffix(".acf")}
        guard allowEmpty || !items.isEmpty else {return false}
        for name in items {
            guard let id=UInt32(name.dropFirst(12).dropLast(4)),id>0,name=="appmanifest_\(id).acf",
                  let bytes=try? Disk.read(apps.appendingPathComponent(name),max:2*1024*1024) else {return false}
            var parser=KeyValues(bytes)
            guard let fields=try? parser.app(), fields["appid"]==String(id),fields["stateflags"]=="4" else {return false}
            guard SteamTransfer.read(fields).complete else {return false}
        }
        return true
    }

    // A finished game can still be uploading its save. The ACF alone cannot
    // show this. Only consider recent transfer events (never file names or
    // accounts). This is an extra veto, not proof of successful cloud sync.
    func requireCloudIdle(now:Date=Date()) throws {
        let file=steam.appendingPathComponent("logs/cloud_log.txt")
        guard Disk.exists(file) else {return} // Cloud may be disabled.
        let busy=SteamError.message("Steam 云存档可能仍在同步。请检查 Steam 云状态，同步完成后再试。")
        let fd=open(file.path,O_RDONLY|O_NOFOLLOW_ANY|O_CLOEXEC|O_NONBLOCK)
        guard fd>=0 else {throw busy}
        defer {close(fd)}
        var s=stat(),after=stat()
        guard fstat(fd,&s)==0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink==1,
              s.st_uid==getuid(),s.st_size>=0 else {throw busy}
        if s.st_size==0 {return}
        let length=Int(min(s.st_size,128*1024)), offset=s.st_size-Int64(length)
        var bytes=Data(count:length)
        guard bytes.withUnsafeMutableBytes({pread(fd,$0.baseAddress,length,offset)})==length,
              fstat(fd,&after)==0, after.st_size==s.st_size,
              after.st_mtimespec.tv_sec==s.st_mtimespec.tv_sec,after.st_mtimespec.tv_nsec==s.st_mtimespec.tv_nsec,
              bytes.last==10 else {throw busy}
        if offset>0 {
            guard let first=bytes.firstIndex(of:10) else {throw busy}
            bytes.removeSubrange(...first)
        }
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.dateFormat="yyyy-MM-dd HH:mm:ss"
        var uploads=Set<UInt32>(),downloads=Set<UInt32>()
        for line in String(decoding:bytes,as:UTF8.self).split(whereSeparator:\.isNewline) {
            guard line.first=="[", line.dropFirst(20).hasPrefix("] [AppID "),
                  let end=line.dropFirst(29).firstIndex(of:"]"),
                  let id=UInt32(line.dropFirst(29)[..<end]), id>0 else {continue}
            let text=line[end...].dropFirst(2)
            if text=="Upload complete, result OK" || text=="Upload complete in build list" {
                uploads.remove(id)
            } else if text=="Download complete, result OK" || text=="Download complete in build list" {
                downloads.remove(id)
            } else if text.hasPrefix("Starting sync ("),text.last==")" {
                let flags=text.dropFirst(15).dropLast().split(separator:",")
                guard flags.contains("up") || flags.contains("down"),
                      let time=formatter.date(from:String(line.dropFirst().prefix(19))),
                      (-5...300).contains(now.timeIntervalSince(time)) else {continue}
                if flags.contains("up") {uploads.insert(id)}
                if flags.contains("down") {downloads.insert(id)}
            }
        }
        guard uploads.isEmpty && downloads.isEmpty else {throw busy}
    }
}
