// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Darwin
import Foundation

// The benchmark writes a history entry after a completed pass. Use its aggregate
// results only. Do not collect account, device or individual frame records.
struct BenchmarkScore: Equatable, Sendable {
    struct Stamp: Equatable, Sendable {
        let url: URL
        let date: Date
        let bytes: Int64
        var inode: UInt64 = 0
        var changed: Date = .distantPast
    }
    let stamp: Stamp
    let average, minimum, maximum: Double
    let resolution: String?
    let generated: Bool?
    // Optional aggregates reported by the tool. FPS95 is the lower
    // threshold exceeded 95% of the time, not the 95th percentile of FPS.
    var floor95: Double? = nil
    var quality: Int? = nil
    var clarity: Int? = nil
    var qualityLabel: String? {
        switch quality {
        case 1:return "低"
        case 2:return "中"
        case 3:return "高"
        default:return nil
        }
    }

    static let limit=12*1024*1024
    static func decode(_ data: Data, stamp: Stamp) -> Self? {
        struct Values: Decodable {
            let FPSAvg, FPSMin, FPSMax: Double
            // A tool update changing an optional field's type must not hide a
            // valid average or invalidate other, unrelated optional fields.
            let ScreenResolution: Soft<String>?
            let InsertFrame, QualityLevel, ImageQuality: Soft<Int>?
            let FPS95: Soft<Double>?
        }
        guard data.count<=limit, let s=try? JSONDecoder().decode(Values.self,from:data),
              s.FPSMin >= 0, s.FPSMin <= s.FPSAvg, s.FPSAvg <= s.FPSMax, s.FPSAvg > 0, s.FPSMax < 10_000 else {return nil}
        var resolution: String?
        if let label=s.ScreenResolution?.value, label.utf8.count<=30 {
            let parts = label.components(separatedBy:CharacterSet(charactersIn:"xX×*")).map {
                $0.trimmingCharacters(in:.whitespaces)
            }
            if parts.count==2,let w=Int(parts[0]),let h=Int(parts[1]),
               (64...32768).contains(w),(64...32768).contains(h) {resolution="\(w) × \(h)"}
        }
        return Self(stamp:stamp,average:s.FPSAvg,minimum:s.FPSMin,maximum:s.FPSMax,
                    resolution:resolution,generated:s.InsertFrame?.value.flatMap{$0==0 ? false : $0==1 ? true : nil},
                    floor95:s.FPS95?.value.flatMap{(s.FPSMin...s.FPSMax).contains($0) ? $0 : nil},
                    quality:s.QualityLevel?.value.flatMap{(1...3).contains($0) ? $0 : nil},
                    clarity:s.ImageQuality?.value.flatMap{(1...100).contains($0) ? $0 : nil})
    }
    private struct Soft<T:Decodable>:Decodable {
        let value:T?
        init(from decoder:Decoder) throws {
            value=try? decoder.singleValueContainer().decode(T.self)
        }
    }
    private static func stamp(_ url:URL) -> Stamp? {
        var s=stat()
        guard lstat(url.path,&s)==0,s.st_mode & S_IFMT == S_IFREG,s.st_nlink==1,
              s.st_uid==getuid(),s.st_size>0,s.st_size<=limit else {return nil}
        func date(_ t:timespec) -> Date {
            Date(timeIntervalSince1970:Double(t.tv_sec)+Double(t.tv_nsec)*1e-9)
        }
        return Stamp(url:url,date:date(s.st_mtimespec),bytes:s.st_size,
                     inode:s.st_ino,changed:date(s.st_ctimespec))
    }
    private static func candidates(_ root: URL) -> [Stamp] {
        guard Disk.directory(root),let files=try? Disk.fm.contentsOfDirectory(atPath:root.path) else {return []}
        return files.compactMap { name -> Stamp? in
            let digits=name.hasSuffix(".json") ? String(name.dropLast(5)) : name
            guard (9...17).contains(digits.count),digits.utf8.allSatisfy({(48...57).contains($0)}) else {return nil}
            return stamp(root.appendingPathComponent(name))
        }
    }
    private static func read(_ entry:Stamp,previous:Self?) -> Self? {
        if let previous,previous.stamp==entry {return previous}
        guard Disk.directory(entry.url.deletingLastPathComponent()),
              let data=try? Disk.read(entry.url,max:limit),data.count==entry.bytes,
              stamp(entry.url)==entry else {return nil}
        return decode(data,stamp:entry)
    }
    private static func newest(_ a:Stamp,_ b:Stamp) -> Bool {
        a.date==b.date ? a.url.path>b.url.path : a.date>b.date
    }
    static func latest(in root: URL, previous: Self?) -> Self? {
        candidates(root).sorted(by:newest).prefix(3).lazy.compactMap{read($0,previous:previous)}.first
    }
    static func history(_ rt:Runtime, large:Bool=false, legacy:Bool=false) -> URL {
        let session=X64Session(id:Game.wukongBenchmark,options:.defaults(for:Game.wukongBenchmark))
        return rt.selecting(session,large:large,legacy:legacy).prefix.appendingPathComponent("drive_c/users/\(NSUserName())/AppData/Local/Temp/b1/BenchMarkHistory/Tool")
    }
    static func latest(_ rt:Runtime,previous:Self?) -> Self? {
        roots(rt).compactMap{latest(in:$0,previous:previous)}
            .sorted{newest($0.stamp,$1.stamp)}.first
    }
    private static func roots(_ rt:Runtime) -> Set<URL> {
        Set([history(rt),history(rt,large:true),history(rt,legacy:true)])
    }
    struct Row: Equatable, Sendable {
        let score: BenchmarkScore
        let request: BenchmarkRequest?
        // A valid result may be written before a later abnormal shutdown.
        // Keep the Steam session status separate from its measured frame rate.
        var exitCode: UInt32? = nil
        var exitLabel:String {
            guard let exitCode else {return "—"}
            return exitCode == 0 ? "正常" : String(format:"0x%08X",exitCode)
        }
    }
    // The extended list is read only when the player opens it. Keep the
    // regular background refresh limited to the most recent valid result.
    static func recent(_ rt:Runtime) -> [Row] {
        let log=BenchmarkProcessLog.read(rt.library.steam)
        let recent=roots(rt).flatMap{candidates($0)}.sorted(by:newest).prefix(12)
        var rows=[Row]()
        for stamp in recent {
            if Task.isCancelled {return []}
            guard let score=read(stamp,previous:nil) else {continue}
            let run=log.session(at:score.stamp.date)
            rows.append(Row(score:score,request:run?.requested,exitCode:run?.code))
            if rows.count==5 {break}
        }
        return rows
    }
}

// Keep only allow-listed observations from a bounded tail of Valve's
// process log. Never persist command lines, account IDs or arguments.
enum BenchmarkRequest: String, Sendable {
    case dx11 = "DX11", dx12 = "DX12"

    // Accept only complete requests from the fixed benchmark launcher.
    // Window dimensions describe only a request. Even the tool's reported
    // size can differ from the DXGI swap chain on a Retina desktop.
    static func requested(_ tail: Substring) -> Self? {
        guard tail.first==" ",tail.last=="\"" else {return nil}
        var args=tail.dropFirst().dropLast()
        if args.hasPrefix("b1 ") {args=args.dropFirst(3)}
        // Old QA runs in the log have two known lowercase suffixes.
        // Never construct launch arguments from this historical data.
        for end in [" -windowed -resx=1920 -resy=1080"," -windowed -resx=1280 -resy=720"] {
            if args.hasSuffix(end) {
                args=args.dropLast(end.count)
                break
            }
        }
        switch args {
        case "-dx12","-dx12 -slno":return .dx12
        case "-dx11":return .dx11
        default:return nil
        }
    }
}

struct BenchmarkProcessLog: Sendable {
    struct Run: Sendable {
        let start, end: Date
        let code: UInt32
        let requested: BenchmarkRequest?
        let identifiedGame: Bool
    }
    var completed: [Run] = []
    var exits=GameExits()
    var latest: Run?
    private struct Stamp: Equatable, Sendable {
        let file:URL, inode:UInt64, size:Int64
        let modified, changed: [Int]
        init(_ file:URL,_ s:stat) {
            self.file=file
            inode=s.st_ino
            size=s.st_size
            modified=[s.st_mtimespec.tv_sec,s.st_mtimespec.tv_nsec]
            changed=[s.st_ctimespec.tv_sec,s.st_ctimespec.tv_nsec]
        }
    }
    private var stamp:Stamp?
    init() {}

    // Only a hint for reducing background work. Never authorize a launch
    // or a session switch from a file stamp.
    var unchanged:Bool {
        guard let stamp else {return false}
        var s=stat()
        return lstat(stamp.file.path,&s)==0 && s.st_mode & S_IFMT == S_IFREG &&
            s.st_nlink==1 && Stamp(stamp.file,s)==stamp
    }

    // Metadata about a command request, not proof of the actual graphics
    // backend. Never infer it from today's preferences or from other sessions.
    func request(at date: Date) -> BenchmarkRequest? {
        session(at:date)?.requested
    }
    func session(at date:Date) -> Run? {
        let hits=completed.filter{$0.identifiedGame && $0.start<=date && date<$0.end.addingTimeInterval(1)}
        return hits.count==1 ? hits.first:nil
    }

    func issue(after score: Date?, now: Date = Date()) -> BenchmarkIssue? {
        guard let run=latest, run.start>(score ?? .distantPast),
              (0...21600).contains(now.timeIntervalSince(run.end)),
              [1,3,777006,0xc0000018,0xc0000135,0xc0000409].contains(run.code)
        else {return nil}
        return BenchmarkIssue(date:run.end,code:run.code,requested:run.requested)
    }

    static func read(_ steam:URL,previous:Self?=nil) -> Self {
        let url=steam.appendingPathComponent("logs/gameprocess_log.txt")
        guard Disk.directory(url.deletingLastPathComponent()) else {return Self()}
        let fd=open(url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
        guard fd>=0 else {return Self()}
        defer {close(fd)}
        var s=stat()
        guard fstat(fd,&s)==0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink==1,
              s.st_size>0, s.st_uid==getuid() else {return Self()}
        let stamp=Stamp(url,s)
        if let previous,previous.stamp==stamp {return previous}
        let length=Int(min(s.st_size,256*1024))
        let offset=s.st_size-Int64(length)
        var bytes=Data(count:length), after=stat()
        guard bytes.withUnsafeMutableBytes({pread(fd,$0.baseAddress,length,offset)})==length,
              fstat(fd,&after)==0, after.st_nlink==1, Stamp(url,after)==stamp else {return Self()}
        // A clipped first line might have been a launch. Drop exactly the
        // clipped fragment, never synthesize a launch time or a return code.
        if offset>0 {
            guard let nl=bytes.firstIndex(of:10) else {return Self()}
            bytes.removeSubrange(...nl)
        }
        guard let last=bytes.lastIndex(of:10) else {return Self()}
        var result=parse(String(decoding:bytes[...last],as:UTF8.self))
        result.stamp=stamp
        return result
    }

    private enum Role {case game, launcher, unspecified, helper}
    private struct ProcessEntry {
        var start: Date
        var role: Role
        var requested: BenchmarkRequest?
        var end: Date?
        var code: UInt32?
    }
    private struct Attempt {
        var processes: [UInt32: ProcessEntry] = [:]
        var invalid=false
        mutating func add(_ fields:Substring, at date:Date) {
            let item=fields.split(separator:" ",maxSplits:1,omittingEmptySubsequences:false)
            guard item.count==2,let pid=UInt32(item[0]),pid>0, processes[pid]==nil else {invalid=true;return}
            let body=item[1].lowercased()
            let prefix="as a tracked process \"\"c:\\program files (x86)\\steam\\steamapps\\common\\black myth wukong benchmark tool\\"
            let main=prefix+"b1\\binaries\\win64\\b1-win64-shipping.exe\""
            let launcher=prefix+"b1_benchmark.exe\""
            var role=Role.helper
            var request:BenchmarkRequest?
            if body.hasPrefix(main+" ") || body==main+"\"" {
                role = .game
                request=BenchmarkRequest.requested(body.dropFirst(main.count))
            } else if body.hasPrefix(launcher+" ") || body==launcher+"\"" {
                role = .launcher
            } else if body=="as a tracked process" {
                role = .unspecified
            }
            processes[pid]=ProcessEntry(start:date,role:role,requested:request)
        }
        mutating func finish(_ fields:Substring, at date:Date) {
            let item=fields.split(separator:" ",omittingEmptySubsequences:false)
            guard item.count==4,item[0].last==",",let pid=UInt32(item[0].dropLast()),
                  item[1]=="exit",item[2]=="code",let value=Int64(item[3]),
                  value>=Int64(Int32.min), value<=Int64(UInt32.max),
                  var proc=processes[pid],proc.end==nil,date>=proc.start else {invalid=true;return}
            proc.end=date
            proc.code=UInt32(truncatingIfNeeded:value)
            processes[pid]=proc
        }
        func close(at date:Date) -> Run? {
            guard !invalid else {return nil}
            // The game takes precedence even if a launcher or a crash
            // reporter is the last process to leave the Steam group.
            let game=processes.values.filter{$0.role == .game}
            let launcher=processes.values.filter{$0.role == .launcher}
            let selected:ProcessEntry
            if game.count==1,let p=game.first {selected=p}
            else if game.isEmpty, launcher.count==1, let p=launcher.first {selected=p}
            else if processes.count==1,let p=processes.values.first,p.role == .unspecified {selected=p}
            else {return nil}
            guard let end=selected.end,let code=selected.code, end<=date else {return nil}
            return Run(start:selected.start,end:end,code:code,requested:selected.requested,
                       identifiedGame:selected.role == .game)
        }
    }
    private static func parse(_ text:String) -> Self {
        let id=Game.wukongBenchmark
        let added="AppID \(id) adding PID ", removed="AppID \(id) no longer tracking PID "
        let done="Remove \(id) from running list"
        var result=Self(), attempt=Attempt()
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.dateFormat="yyyy-MM-dd HH:mm:ss"
        formatter.isLenient=false
        result.exits=GameExits(text,formatter:formatter)
        for line in text.split(whereSeparator:\.isNewline) {
            guard line.first=="[",line.dropFirst(20).hasPrefix("] ") else {continue}
            let body=line.dropFirst(22)
            guard body==done || body.hasPrefix(added) || body.hasPrefix(removed) else {continue}
            result.latest=nil
            let stamp=String(line.dropFirst().prefix(19))
            guard let time=formatter.date(from:stamp),formatter.string(from:time)==stamp else {
                attempt.invalid=true
                continue
            }
            if body==done {
                if let run=attempt.close(at:time) {
                    result.latest=run
                    result.completed.append(run)
                }
                attempt=Attempt()
            } else if body.hasPrefix(added) {
                attempt.add(body.dropFirst(added.count),at:time)
            } else {
                attempt.finish(body.dropFirst(removed.count),at:time)
            }
        }
        return result
    }
}

struct BenchmarkIssue: Equatable, Sendable {
    let date: Date
    let code: UInt32
    var requested: BenchmarkRequest? = nil

    var detail: String {
        switch code {
        case 1,3: return "测试工具已退出，未找到本次成绩。"
        case 0xc0000409: return "测试工具异常退出，未找到本次成绩。"
        case 777006: return "引擎在初始化时退出，尚未开始跑分。"
        case 0xc0000018: return "加载位置冲突，无法启动测试工具。"
        case 0xc0000135: return "启动时找不到所需组件。可先在 Steam 中验证工具文件。"
        default: return "测试工具提前退出。"
        }
    }
    var label: String {code<=777006 ? String(code) : String(format:"0x%08X",code)}

    static func recent(_ steam:URL, after score:Date?, now:Date = Date()) -> Self? {
        BenchmarkProcessLog.read(steam).issue(after:score,now:now)
    }
}
