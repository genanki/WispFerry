// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation

// Pure state model for the newer session policy. The beta launcher does
// not call this module. It has no process-control or system-log access.
// Steam can stop tracking a game before its publisher's client leaves Wine.
// Only retain lifecycle events and installation directories, never arguments.
struct PlayEvents {
    var pending=Set<UInt32>()
    var workshopBusy=false
    private var lastRemoval:Date?
    var stopping=[UInt32:Date]()
    var publishers=Set<String>()
    var lastStart=[UInt32:String]()
    var gameImages=[UInt32:Set<String>]()

    init(processes:String,content:String,since:Date) {
        let fmt=DateFormatter()
        fmt.locale=Locale(identifier:"en_US_POSIX")
        fmt.dateFormat="yyyy-MM-dd HH:mm:ss"
        let first=fmt.string(from:since)
        for line in processes.split(whereSeparator:\.isNewline) where line.hasPrefix("[") && line.dropFirst(20).hasPrefix("] ") {
            guard line.dropFirst().prefix(19)>=first[...] else {continue}
            let parts=line.dropFirst(22).split(separator:" ",maxSplits:2)
            guard parts.count==3,let id=UInt32(parts[1]),id>0 else {continue}
            if parts[0]=="Remove",parts[2]=="from running list" {
                pending.remove(id)
                lastRemoval=fmt.date(from:String(line.dropFirst().prefix(19)))
                continue
            }
            guard parts[0]=="AppID",parts[2].hasPrefix("adding PID ") else {continue}
            if !pending.contains(id) {gameImages[id]=[]}
            pending.insert(id)
            // Steam reports whole seconds. A different process added during the
            // same second must still invalidate a previous cleanup plan.
            let token=parts[2].dropFirst("adding PID ".count).prefix(while:{$0.isNumber})
            let pid=UInt32(token) ?? 0
            lastStart[id]=String(line.dropFirst().prefix(19))+"#"+String(pid)
            guard let mark=parts[2].range(of:"as a tracked process \"") else {continue}
            let path=parts[2][mark.upperBound...].drop(while:{$0=="\""}).prefix(while:{$0 != "\""})
            guard path.utf8.count<1024 else {continue}
            var exe=path.lowercased().replacingOccurrences(of:"\\",with:"/")
            if exe.hasPrefix("//?/") {exe=String(exe.dropFirst(4))}
            guard exe.hasPrefix("c:/"),exe.hasSuffix(".exe") else {continue}
            let home="c:/program files (x86)/steam/steamapps/common/"
            if exe.hasPrefix(home) {
                gameImages[id,default:[]].insert(String(exe.dropFirst(home.count)))
                continue
            }
            let components=exe.dropFirst(3).split(separator:"/",omittingEmptySubsequences:false)
            guard components.count>=3, ["program files","program files (x86)"].contains(components[0]),
                  !["steam","common files"].contains(components[1]),
                  components.allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(":")}) else {continue}
            publishers.insert(components.dropLast().joined(separator:"/")+"/")
        }
        var workshop=Set<UInt32>()
        for line in content.split(whereSeparator:\.isNewline) where line.contains(" state changed : ") || line.contains(" Workshop update changed : ") {
            let stamp=line.dropFirst().prefix(19)
            guard line.first=="[",line.dropFirst(20).hasPrefix("] AppID "),stamp>=first[...] else {continue}
            let fields=line.dropFirst(28).split(separator:" ",maxSplits:1)
            guard fields.count==2,let id=UInt32(fields[0]),id>0 else {continue}
            if fields[1].hasPrefix("Workshop update changed : ") {
                if fields[1]=="Workshop update changed : None" || fields[1]=="Workshop update changed : None," {workshop.remove(id)}
                else {workshop.insert(id)}
                continue
            }
            guard fields[1].hasPrefix("state changed : ") else {continue}
            let bits=fields[1].dropFirst("state changed : ".count).split(separator:",")
            stopping.removeValue(forKey:id)
            if pending.contains(id),let start=lastStart[id],start.prefix(19) < stamp,bits.contains("App Running"),bits.contains("Terminating"),let time=fmt.date(from:String(stamp)) {
                stopping[id]=time
            }
        }
        workshopBusy = !workshop.isEmpty
    }
    func awaitingExit(now:Date) -> Bool {
        // Cloud uploads can begin just after Steam removes a game.
        if let lastRemoval,now.timeIntervalSince(lastRemoval)<3 {return true}
        return !pending.isSubset(of:stalled(now:now))
    }
    func stalled(now:Date) -> Set<UInt32> {
        Set(stopping.compactMap {now.timeIntervalSince($0.value)>=30 ? $0.key:nil})
    }
    func isPublisher(_ path:String) -> Bool {
        guard let slash=path.lastIndex(of:"/"),path.hasSuffix(".exe") else {return false}
        return publishers.contains(String(path[...slash]))
    }
    func launcher(_ path:String,stopped:Set<UInt32>) -> Bool {
        let prefix="program files (x86)/steam/steamapps/common/"
        guard path.hasPrefix(prefix) else {return false}
        let relative=String(path.dropFirst(prefix.count))
        for id in stopped {
            for exe in gameImages[id] ?? [] {
                let stem=String(exe.dropLast(4))
                if ["_be.exe","_launcher.exe","-launcher.exe","launcher.exe"].contains(where:{relative==stem+$0}) {return true}
            }
        }
        return false
    }
}

// Evidence gathered while an actual game executable was mapped. A
// launcher or Steam log alone cannot authorize unattended shutdown.
struct PlayedSession: Sendable, Equatable {
    let build:InstalledBuild
    let service:pid_t
    let started:UInt64
    let owners:Set<pid_t>
    let players:Set<pid_t>
    let starts:[UInt32:String]
    var missingSince:TimeInterval?
    var nextAttempt:TimeInterval=0
    private(set) var confirmed=false
    private var foregroundSince:TimeInterval?
    private var foregroundPlayer:pid_t?

    init(build:InstalledBuild,service:pid_t,started:UInt64,owners:Set<pid_t>,players:Set<pid_t>,starts:[UInt32:String]) {
        self.build=build
        self.service=service
        self.started=started
        self.owners=owners
        self.players=players
        self.starts=starts
    }

    // Brief hand-off windows are not proof that a full session has ended.
    mutating func foreground(_ pid:pid_t?,now:TimeInterval) -> Bool {
        guard missingSince==nil,let pid,players.contains(pid) else {
            foregroundSince=nil
            foregroundPlayer=nil
            return false
        }
        if foregroundPlayer != pid {foregroundPlayer=pid;foregroundSince=now}
        if let first=foregroundSince,now-first>=16 {confirmed=true}
        return confirmed
    }

    // PROC_PIDTASKINFO reports accumulated CPU time in Mach ticks.
    // Use the same clock for the elapsed interval (24 MHz on M4).
    static func busy(before:UInt64,after:UInt64,wallTicks:UInt64) -> Bool {
        guard after>=before,wallTicks>0 else {return false}
        return Double(after-before)>0.35 * Double(wallTicks)
    }

    mutating func due(now:TimeInterval, idle:Bool) -> Bool {
        guard confirmed,idle else {missingSince=nil;return false}
        guard let since=missingSince else {missingSince=now;return false}
        guard now-since>=40,now-since<=300,now>=nextAttempt else {return false}
        nextAttempt=now+20
        return true
    }

    func matches(service:pid_t,started:UInt64,primary:Set<pid_t>,events:PlayEvents) -> Bool {
        self.service==service && self.started==started && owners==primary &&
        starts==events.lastStart && events.pending.isSubset(of:[build.id]) && !events.workshopBusy
    }
}
