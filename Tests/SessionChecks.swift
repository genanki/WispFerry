// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation

@main
struct SessionChecks {
    static func expect(_ value: Bool, _ name: String) {
        precondition(value, name)
        print("PASS "+name)
    }
    static func main() throws {
        try libraryChecks()
        let first:UInt32=905861, second:UInt32=905862
        let since=Date(timeIntervalSince1970:1_705_320_000)
        let fmt=DateFormatter()
        fmt.locale=Locale(identifier:"en_US_POSIX")
        fmt.dateFormat="yyyy-MM-dd HH:mm:ss"
        func stamp(_ seconds:Int) -> String {
            "[\(fmt.string(from:since.addingTimeInterval(Double(seconds))))] "
        }
        let player = #"C:\Program Files (x86)\Steam\steamapps\common\Example\Game.exe"#
        let broker = #"C:\Program Files (x86)\Example Co\Client\Launcher.exe"#
        func add(_ id:UInt32,_ seconds:Int,_ path:String) -> String {
            stamp(seconds)+"AppID \(id) adding PID \(100+seconds) as a tracked process \"\"\(path)\" -open\"\r\n"
        }
        func remove(_ id:UInt32,_ seconds:Int) -> String {
            stamp(seconds)+"Remove \(id) from running list\r\n"
        }
        func state(_ id:UInt32,_ seconds:Int,_ bits:String="App Running,Terminating,") -> String {
            stamp(seconds)+"AppID \(id) state changed : Fully Installed,\(bits)\r\n"
        }
        func events(_ processes:String,_ content:String) -> PlayEvents {
            PlayEvents(processes:processes,content:content,since:since)
        }
        let start=add(first,1,player), stop=state(first,5)
        let now=since.addingTimeInterval(40)
        let updating=stamp(1)+"AppID 42 Workshop update changed : Running Update,Staging,\r\n"
        let finished=stamp(2)+"AppID 42 Workshop update changed : None\r\n"
        expect(events("",updating).workshopBusy && !events("",updating+finished).workshopBusy,
                "workshop updates prevent a restart until the same download finishes")
        let pair=events(start+add(first,2,broker)+add(second,3,player),stop+state(second,25))
        expect(pair.pending==[first,second] && pair.stalled(now:now)==[first],
                "only the game with a long-running stop is stalled")
        expect(pair.stalled(now:since.addingTimeInterval(34)).isEmpty &&
                pair.stalled(now:since.addingTimeInterval(56))==[first,second],
                "each Steam game has its own exit grace period")
        let helper="program files (x86)/example co/client/helper.exe"
        expect(pair.isPublisher(helper) && !pair.isPublisher("program files (x86)/example co/client2/helper.exe")
                && !pair.isPublisher("program files (x86)/example co/client/web/other.exe"),
                "only direct siblings of the tracked publisher client are recognized")
        let folder="program files (x86)/steam/steamapps/common/example/"
        expect(pair.launcher(folder+"game_launcher.exe",stopped:[first]) &&
                pair.launcher(folder+"game_be.exe",stopped:[first]) &&
                !pair.launcher(folder+"game.exe",stopped:[first]) &&
                !pair.launcher(folder+"unknown.exe",stopped:[first]) &&
                !pair.launcher(folder+"game_be.exe",stopped:[]),
                "only a matching launcher of an explicitly stopping game can be considered")
        let left=events(add(first,1,broker)+remove(first,4)+add(second,8,player),stop)
        expect(left.isPublisher(helper) && left.pending==[second] && left.stalled(now:now).isEmpty,
                "a publisher may outlive a completed game without making the next game stalled")
        expect(!events(start+add(second,2,Runtime.steamPath),"").isPublisher("program files (x86)/steam/steam.exe") &&
                !pair.isPublisher("program files (x86)/steam/steamapps/common/example/game.exe"),
                "Steam and game directories are never treated as external launchers")
        let old=events(add(first,-5,broker),state(first,-2))
        expect(old.pending.isEmpty && old.stalled(now:now).isEmpty && !old.isPublisher(helper),
                "previous Windows sessions do not authorize recovery")
        expect(events(add(second,1,player),stop).stalled(now:now).isEmpty,
                "a stop without an earlier start of the same game is not actionable")
        expect(events(start,stop+state(first,7,"")).stalled(now:now).isEmpty,
                "a completed Steam exit clears a stale stopping flag")
        for t in [5,6] {
            let done=events(start+remove(first,t),stop)
            let again=events(start+remove(first,4)+add(first,t,player),stop)
            expect(done.awaitingExit(now:since.addingTimeInterval(Double(t)+2)) &&
                    !done.awaitingExit(now:since.addingTimeInterval(Double(t)+3)) &&
                    again.awaitingExit(now:now),
                    "allow time for a cloud upload after exit and keep waiting on any new game")
            expect(done.pending.isEmpty && done.stalled(now:now).isEmpty,
                    "a concurrent or later removal cancels a stop at offset \(t)")
            expect(again.pending==[first] && again.stalled(now:now).isEmpty,
                    "a concurrent or later launch cannot inherit a stop at offset \(t)")
        }
        let build=InstalledBuild(Game(id:second,name:"Other",folder:"Other",ready:true,size:1,build:10))
        let watched=events(add(second,1,player)+add(second,2,broker),"")
        for ticks:UInt64 in [24_000_000, 1_000_000_000] {
            expect(PlayedSession.busy(before:1,after:ticks,wallTicks:ticks) &&
                    !PlayedSession.busy(before:0,after:ticks*35/100,wallTicks:ticks) &&
                    !PlayedSession.busy(before:90,after:20,wallTicks:ticks) &&
                    !PlayedSession.busy(before:0,after:ticks,wallTicks:0),
                    "CPU load uses a single unit at \(ticks) Mach ticks per second")
        }
        var exit=PlayedSession(build:build,service:722,started:123,owners:[701],players:[743],starts:watched.lastStart)
        let changed=events(add(second,1,player)+add(second,2,broker).replacingOccurrences(of:"PID 102 ",with:"PID 103 "),"")
        expect(!exit.matches(service:722,started:123,primary:[701],events:changed),
                "an added PID in the same second cannot inherit a cleanup plan")
        expect(!exit.foreground(743,now:0) && !exit.foreground(nil,now:8) &&
                !exit.due(now:30,idle:true) && !exit.due(now:75,idle:true),
                "a short hand-off window never authorizes automatic shutdown")
        expect(!exit.foreground(742,now:76) && !exit.foreground(743,now:77) &&
                !exit.foreground(743,now:92) && exit.foreground(743,now:93) &&
                !exit.foreground(nil,now:94) && exit.confirmed,
                "only the verified foreground player qualifies and switching away stops the heartbeat")
        expect(!exit.due(now:99,idle:true) && !exit.due(now:138,idle:true) &&
                exit.due(now:139,idle:true) && !exit.due(now:140,idle:true),
                "cleanup waits for exit and throttles retries")
        expect(!exit.due(now:150,idle:false) && !exit.due(now:151,idle:true) &&
                !exit.due(now:170,idle:true) && !exit.due(now:500,idle:true),
                "a transfer resets the grace period and exit evidence expires")
        expect(exit.matches(service:722,started:123,primary:[701],events:watched) &&
                !exit.matches(service:722,started:124,primary:[701],events:watched) &&
                !exit.matches(service:723,started:123,primary:[701],events:watched) &&
                !exit.matches(service:722,started:123,primary:[703],events:watched) &&
                !exit.matches(service:722,started:123,primary:[701],events:events(add(second,8,player),"")) &&
                !exit.matches(service:722,started:123,primary:[701],events:pair),
                "only the previously verified client, service and play instance can retire")
    }
}
