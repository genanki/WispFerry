// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI
import AppKit
import Darwin
import notify

// While a verified game is in front, don't launch ps/lsof and decode the
// whole Steam library on every timer tick. Any uncertainty forces a scan.
struct PlaybackWatch {
    private struct Stamp:Equatable {
        let device:dev_t
        let inode:ino_t
        let size:off_t
        let modified,modifiedNanos,changed,changedNanos:Int
        init?(_ url:URL,_ type:mode_t) {
            var s=stat()
            guard lstat(url.path,&s)==0,s.st_mode & S_IFMT == type else {return nil}
            device=s.st_dev
            inode=s.st_ino
            size=s.st_size
            modified=s.st_mtimespec.tv_sec
            modifiedNanos=s.st_mtimespec.tv_nsec
            changed=s.st_ctimespec.tv_sec
            changedNanos=s.st_ctimespec.tv_nsec
        }
    }
    private struct Start:Equatable {
        let seconds,micros:UInt64
        init?(_ pid:pid_t) {
            var info=proc_bsdinfo()
            let count=Int32(MemoryLayout<proc_bsdinfo>.size)
            guard pid>1,proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,count)==count,
                  info.pbi_pid==UInt32(pid),info.pbi_status != SZOMB,info.pbi_start_tvsec>0 else {return nil}
            seconds=info.pbi_start_tvsec
            micros=info.pbi_start_tvusec
        }
    }
    private let apps:URL
    private let stamp:Stamp
    private let since:TimeInterval
    private var starts=[pid_t:Start]()
    private var manifests=[URL:Stamp]()
    private var transfers:(pending:Set<UInt32>,ready:Set<InstalledBuild>,running:Set<UInt32>)?
    init?(apps:URL,now:TimeInterval) {
        guard let stamp=Stamp(apps,S_IFDIR) else {return nil}
        self.apps=apps
        self.stamp=stamp
        since=now
    }
    // The extended interval is only for PIDs just verified by GameWindows.
    // Bound the metadata checks on the UI thread even for large libraries.
    func tracking(_ processes:[UInt32:Set<pid_t>],installed:[UInt32]=[]) -> Self? {
        guard !processes.isEmpty else {return self}
        var watch=self
        let pids=Set(processes.values.joined())
        guard pids.count<=32,processes.values.allSatisfy({!$0.isEmpty}) else {return self}
        for pid in pids {
            guard let start=Start(pid) else {return nil}
            watch.starts[pid]=start
        }
        var ids=Set(processes.keys)
        if installed.count<=32 {ids.formUnion(installed)}
        for id in ids {
            let file=apps.appendingPathComponent("appmanifest_\(id).acf")
            guard let stamp=Stamp(file,S_IFREG) else {return nil}
            watch.manifests[file]=stamp
        }
        return watch
    }
    private func unchanged(_ log:BenchmarkProcessLog) -> Bool {
        log.unchanged &&
            starts.allSatisfy {Start($0.key)==$0.value} &&
            manifests.allSatisfy {Stamp($0.key,S_IFREG)==$0.value}
    }
    func canDefer(log:BenchmarkProcessLog,now:TimeInterval) -> Bool {
        let interval:TimeInterval=starts.isEmpty ? 32 : 120
        return transfers==nil && (0..<interval).contains(now-since) &&
            Stamp(apps,S_IFDIR)==stamp && unchanged(log)
    }

    // A download can atomically replace its manifest every tick. Keep reading
    // progress, but only repeat ps/lsof when the verified players may change.
    static func activity(_ games:[Game],watch:Self?,previous:Self?,priorLog:BenchmarkProcessLog,
                         inspect:() throws -> [UInt32:Set<pid_t>]) -> (Set<UInt32>?,Self?) {
        let pending=Set(games.lazy.filter{!$0.ready}.map(\.id))
        let ready=games.filter(\.ready)
        if let watch,let previous,let last=previous.transfers,
           (0..<32).contains(watch.since-previous.since),previous.apps==watch.apps,
           previous.stamp.device==watch.stamp.device,previous.stamp.inode==watch.stamp.inode,
           pending==last.pending,Set(ready.map(InstalledBuild.init))==last.ready,previous.unchanged(priorLog) {
            return (last.running,previous) // Never extend the original deadline.
        }
        guard let processes=try? inspect() else {return (nil,nil)}
        let running=Set(processes.keys)
        var tracked=watch?.tracking(processes,installed:ready.map(\.id))
        if !pending.isEmpty {
            guard tracked?.starts.isEmpty==false else {return (running,nil)}
            tracked?.transfers=(pending,Set(ready.map(InstalledBuild.init)),running)
        }
        return (running,tracked)
    }
}

// Coalesce optional work without blocking library, transfer or PID updates.
// Remember a log change even when the next scan has the same log stamp.
struct LibraryMaintenance {
    private(set) var rules=false
    private(set) var artwork=false
    private(set) var rescan=false

    mutating func schedule(rules:Bool,artwork:Bool,reload:Bool) {
        self.rules = self.rules || rules || reload
        self.artwork = self.artwork || artwork || reload
        rescan = rescan || reload
    }
    mutating func prepared() {rules=false;rescan=false}
    mutating func refreshedArt() {artwork=false}
    func canPrepare(playing:Bool,installationChanged:Bool,preferenceChanged:Bool,pressure:Int32?) -> Bool {
        rules && pressure==1 && (!playing || installationChanged || preferenceChanged || rescan)
    }
    func canLoadArt(playing:Bool,pressure:Int32?) -> Bool {
        artwork && pressure==1 && (!playing || rescan)
    }
}

enum LibrarySection: Hashable { case library, favorites, game, tools }
enum LibraryLayout: String, CaseIterable { case covers, list }

@MainActor
final class LibraryModel: ObservableObject {
    private(set) var runtime: Runtime
    #if TESTING
    @Published var engineReady = true
    #else
    @Published var engineReady = false
    #endif
    @Published var engineError: String?
    @Published var setupStatus = "正在检查本地运行环境…"

    func prepareRuntime() async {
        guard !engineReady, !busy else { return }
        busy = true
        engineError = nil
        defer { busy = false }
        do {
            let rt = runtime
            try await CommunityRuntime.install(for: rt) { message in
                await MainActor.run { self.setupStatus = message }
            }
            engineReady = true
            steam = runtime.present
        } catch {
            engineError = error.localizedDescription
        }
    }

    func playDemo() {
        guard !busy, engineReady else { return }
        busy = true
        notice = "正在启动 Windows 扫雷，首次初始化需要一点时间…"
        let rt = runtime
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority:.userInitiated) {
                    let game = try rt.demoGame()
                    game.waitUntilExit()
                    guard game.terminationStatus == 0 else {
                        throw SteamError.message("扫雷未能正常运行，请检查社区版运行环境。")
                    }
                    _ = try rt.waitForIdle(seconds: 20)
                }.value
                notice = "扫雷已退出，可以继续安装或打开 Steam。"
            } catch {
                notice = ""
                problem = error.localizedDescription
            }
        }
    }
    let art: SteamArtwork
    @Published private(set) var artVersion = 0
    @Published private(set) var scanned = false
    @Published var section = LibrarySection.library
    @Published var filter = ""
    @Published var layout: LibraryLayout {
        didSet { settings.set(layout.rawValue,forKey:"Library.layout") }
    }
    @Published private(set) var favorites: Set<UInt32>
    @Published var controls = false
    @Published var searchRequest = 0
    @Published private(set) var shelfVisit = 0
    @Published var steam = false
    @Published var games: [Game] = []
    @Published var selection: UInt32?
    @Published var busy = false
    @Published var notice = ""
    @Published var problem: String?
    @Published var pendingUninstall: Game?
    @Published var uninstallBackup: URL?
    @Published private(set) var sentUninstallID: UInt32?
    private var uninstallWatch: (game:Game, since:TimeInterval, message:String)?
    @Published var switchRequest: SessionChange?
    @Published var screen: ScreenMode
    @Published var showFPS: Bool {
        didSet {
            guard oldValue != showFPS else {return}
            settings.set(showFPS,forKey:"Steam.showFPS")
            runtime.showFPS=showFPS
            playback=nil
            Task {await refresh()}
        }
    }
    @Published var benchmark: BenchmarkScore?
    @Published var benchmarkRequest: BenchmarkRequest?
    @Published var benchmarkIssue: BenchmarkIssue?
    private var lastBenchmarkLog=BenchmarkProcessLog()
    private var playback:PlaybackWatch?
    private var scanning = false
    private var prepared: PreparedGames?
    private var preparedFPS: Bool?
    private var maintenance=LibraryMaintenance()
    private var preparing: Task<PreparedGames, Error>?
    private let settings: UserDefaults
    private var pending: (id:UInt32,until:TimeInterval)?
    private var recent: (action:Runtime.Action,until:TimeInterval)?
    @Published var quitWarning:SteamQuitWarning?
    #if TESTING
    var testAction: ((Runtime.Action) -> Void)?
    func finishPreviewScan() {scanned=true}
    func simulateUninstallRequest(_ game:Game, elapsed:TimeInterval=0) {
        notice="等待确认"
        sentUninstallID=game.id
        uninstallWatch=(game,ProcessInfo.processInfo.systemUptime-elapsed,notice)
    }
    #endif
    var current: Game? { games.first { $0.id == selection } }
    var searchTerm: String { filter.trimmingCharacters(in:.whitespacesAndNewlines) }
    var filtered: [Game] {
        let q=searchTerm
        return games.filter { game in
            guard section != .favorites || favorites.contains(game.id) else {return false}
            return q.isEmpty || game.title.localizedCaseInsensitiveContains(q) ||
                game.name.localizedCaseInsensitiveContains(q) || String(game.id)==q
        }
    }
    var featured: Game? {
        let items = filtered
        return items.first { $0.id == selection } ?? items.first
    }
    func favorite(_ game: Game) {
        if !favorites.insert(game.id).inserted {favorites.remove(game.id)}
        settings.set(favorites.sorted().map(Int.init),forKey:"Library.favorites")
    }
    func navigate(_ target:LibrarySection) {
        filter = ""
        section = target
    }
    func focus(_ game: Game) {
        shelfVisit &+= 1
        choose(game.id)
        navigate(.game)
    }
    func play(_ game:Game) {
        guard !busy, let actual=games.first(where:{$0.id==game.id}) else {return}
        choose(actual.id)
        run(actual.ready ? .game(actual.id):.downloads)
    }
    var highDensity: Bool { (NSScreen.main?.backingScaleFactor ?? 1) >= 1.5 }
    var scaleLabel: String {
        let dpi = screen.dpi(highDensity:highDensity)
        return dpi > 96 ? "主 Steam · Retina \(dpi * 100 / 96)%" : "主 Steam · 100%"
    }

    init(runtime: Runtime = .installed, settings d:UserDefaults = .standard, artwork:SteamArtwork? = nil) {
        self.settings = d
        self.art = artwork ?? SteamArtwork(steam:runtime.library.steam)
        favorites = Set((d.array(forKey:"Library.favorites") as? [Int] ?? []).compactMap {UInt32(exactly:$0)})
        layout = LibraryLayout(rawValue:d.string(forKey:"Library.layout") ?? "") ?? .covers
        var configured=runtime
        configured.showFPS=d.bool(forKey:"Steam.showFPS")
        self.runtime=configured
        showFPS=configured.showFPS
        steam = self.runtime.present
        screen = ScreenMode(rawValue:d.string(forKey:"Steam.scale") ?? "") ?? .auto
        selection = UInt32(exactly: d.integer(forKey:"Steam.selection"))
    }
    func quitSteam(confirmed:SteamQuitWarning?=nil) {
        guard !busy,pendingUninstall==nil,switchRequest==nil else {return}
        quitWarning=nil
        busy=true
        notice="正在退出 Windows Steam…"
        uninstallBackup=nil
        let rt=runtime,work=preparing
        Task {
            _=try? await work?.value
            let launching=(pending?.until ?? 0)>ProcessInfo.processInfo.systemUptime
            do {
                notice=try await Task.detached(priority:.userInitiated) {
                    try rt.quitSteam(confirmed:confirmed,launchPending:launching)
                }.value
                recent=nil
            } catch let warning as SteamQuitWarning {
                notice=""
                quitWarning=warning
            } catch {
                notice=error.localizedDescription
            }
            busy=false
            await refresh()
        }
    }
    func choose(_ id:UInt32) {
        selection = id
        settings.set(Int(id), forKey:"Steam.selection")
        uninstallBackup=nil
        notice = ""
    }
    func requestUninstall(_ game:Game) {
        guard !busy,pendingUninstall==nil,sentUninstallID != game.id,
              game.ready,game.activity == .idle,games.contains(game) else {return}
        guard pending==nil,games.allSatisfy({$0.activity == .idle && $0.ready}) else {
            notice="请等游戏退出、下载和更新完成后再卸载。"
            return
        }
        pendingUninstall=game
    }
    func uninstall(_ game:Game) {
        pendingUninstall=nil
        guard !busy,pending==nil,sentUninstallID != game.id,game.ready,game.activity == .idle,games.contains(game) else {return}
        busy=true
        uninstallBackup=nil
        notice="正在检查「\(game.title)」的存档并打开 Windows Steam…"
        let rt=runtime,work=preparing
        Task {
            _=try? await work?.value
            do {
                uninstallBackup=try await Task.detached(priority:.userInitiated) {try await rt.uninstall(game)}.value
                notice="请在 Windows Steam 中确认卸载「\(game.title)」。如提示删除存档，请选「否」。"
                sentUninstallID=game.id
                uninstallWatch=(game,ProcessInfo.processInfo.systemUptime,notice)
            } catch {
                notice=""
                problem=error.localizedDescription
            }
            busy=false
            await refresh()
        }
    }
    // Steam owns the confirmation. A failed scan or an incomplete manifest
    // is not proof of removal. Never resend the request while refreshing.
    private func checkUninstall(_ items:[Game], now:TimeInterval) {
        guard let watch=uninstallWatch else {return}
        let id=watch.game.id, elapsed=now-watch.since
        if elapsed>=12,sentUninstallID != nil {sentUninstallID=nil}
        let apps=runtime.library.apps
        if steam,!items.contains(where:{$0.id==id}),Disk.directory(apps),
           let files=try? Disk.fm.contentsOfDirectory(atPath:apps.path),
           !files.contains(where:{$0.lowercased()=="appmanifest_\(id).acf"}) {
            if notice==watch.message {notice="Steam 已卸载「\(watch.game.title)」。"}
            if selection==id {settings.removeObject(forKey:"Steam.selection")}
            if !searchTerm.isEmpty,filtered.map(\.id)==[id] {filter=""}
        // A publisher's save prompt may itself run from the game directory.
        // Keep observing until Steam removes the manifest or the request expires.
        } else if elapsed>=120 {
            if notice==watch.message {notice=""}
        } else {return}
        sentUninstallID=nil
        uninstallWatch=nil
    }
    func prepareArt(for games:[Game], reload:Bool=false) async {
        await art.prepare(Set(games.map(\.id)),reload:reload)
        artVersion += 1
    }
    // Bridge the gap between Steam accepting -applaunch and the actual game
    // appearing. A canceled first-run dialog must not lock the button forever.
    private func accepted(_ action:Runtime.Action, resume:Bool, now:TimeInterval) {
        switch action {
        case .game(let id) where !resume:
            // The launch rechecked this install even if Steam kept the same
            // build number. Don't let a later refresh restore its old rules.
            prepared=prepared?.filter { $0.key.id != id }
            pending=(id,now+25)
            if let index=games.firstIndex(where:{$0.id==id}) {games[index].activity = .starting}
        case .open,.library,.downloads,.store,.manage:
            recent=(action,now+2)
        default: break
        }
    }
    func activities(_ items:[Game], running:Set<UInt32>?, now:TimeInterval) -> [Game] {
        if let p=pending, running?.contains(p.id)==true || now>=p.until ||
            !items.contains(where:{$0.id==p.id && $0.ready}) {pending=nil}
        let active=running ?? Set(games.filter{$0.activity == .running}.map(\.id))
        return items.map {game in
            var item=game
            if item.ready && active.contains(item.id) {item.activity = .running}
            else if item.id==pending?.id {item.activity = .starting}
            else {item.activity = .idle}
            return item
        }
    }
    func refresh(reloadArt:Bool=false,periodic:Bool=false) async {
        guard engineReady, !scanning, !busy else {return}
        let background=periodic && !reloadArt && !NSRunningApplication.current.isActive &&
            pending==nil && uninstallWatch==nil
        let previousWatch=background ? playback:nil
        if previousWatch?.canDefer(log:lastBenchmarkLog,now:ProcessInfo.processInfo.systemUptime)==true {
            return
        }
        playback=nil
        scanning = true
        let rt = runtime, previous = benchmark, priorLog=lastBenchmarkLog
        defer {
            scanning = false
            // A toggle may have arrived during a suspended scan. The next
            // pass can reuse its PE cache, but must write the latest HUD choice.
            if rt.showFPS != showFPS {Task {await refresh()}}
        }
        let (found, scannedGames, score, log, running, watch) = await Task.detached(priority:.utility) {
            let watch=PlaybackWatch(apps:rt.library.apps,now:ProcessInfo.processInfo.systemUptime)
            let log=BenchmarkProcessLog.read(rt.library.steam,previous:priorLog)
            let games = rt.library.scan()
            let (running,tracked)=PlaybackWatch.activity(games,watch:watch,previous:previousWatch,priorLog:priorLog) {
                try GameWindows(library:rt.library).inspect(games)
            }
            let installed=games.contains(where:{$0.id == Game.wukongBenchmark && $0.ready})
            let score=installed ? BenchmarkScore.latest(rt,previous:previous) : nil
            return (rt.present,games,score,log,running,tracked)
        }.value
        guard !busy else {return}
        let builds=Set(scannedGames.map(InstalledBuild.init))
        let changed=builds != Set(games.map(InstalledBuild.init))
        let playing=(pending?.until ?? 0)>ProcessInfo.processInfo.systemUptime ||
            (running.map{!$0.isEmpty} ?? games.contains{$0.activity == .running})
        let artworkArrived = await art.artworkArrived()
        guard !busy else {return}
        maintenance.schedule(rules:preparedFPS != rt.showFPS || builds != prepared.map({Set($0.keys)}) ||
                             log.exits != priorLog.exits || (found && !Disk.regularFile(rt.profiles.file)),
                             artwork:!scanned || changed || artworkArrived || found != steam,reload:reloadArt)
        if found && maintenance.canPrepare(playing:playing,installationChanged:scanned && changed,
                    preferenceChanged:preparedFPS != nil && preparedFPS != rt.showFPS,pressure:GameMemory.pressure()) {
            let cache = maintenance.rescan ? [:] : prepared ?? [:]
            do {
                let work = Task.detached(priority:.utility) {try rt.configureGames(scannedGames,reusing:cache,history:log.exits)}
                preparing=work
                defer {preparing=nil}
                prepared = try await work.value
                preparedFPS=rt.showFPS
                maintenance.prepared()
            } catch {
                prepared=nil
                notice="暂时无法准备游戏，下次启动时会重试。"
            }
        }
        guard !busy else {return}
        let items=activities(scannedGames,running:running,now:ProcessInfo.processInfo.systemUptime)
        if maintenance.canLoadArt(playing:playing,pressure:GameMemory.pressure()) {
            await prepareArt(for:items,reload:true)
            maintenance.refreshedArt()
            guard !busy else {return}
        }
        if !scanned {scanned=true}
        if found != steam { steam = found }
        checkUninstall(items,now:ProcessInfo.processInfo.systemUptime)
        if items != games {games = items}
        lastBenchmarkLog=log
        if running?.isEmpty==false {playback=watch}
        let issue=log.issue(after:score?.stamp.date)
        let request=score.flatMap{log.request(at:$0.stamp.date)}
        if score != benchmark {benchmark=score}
        if request != benchmarkRequest {benchmarkRequest=request}
        if issue != benchmarkIssue {benchmarkIssue=issue}
        if current == nil {
            if section == .game {section = .library}
            if selection != items.first?.id {selection = items.first?.id}
        }
        if !found {prepared = nil}
    }
    func run(_ action:Runtime.Action, scale:ScreenMode? = nil, standard:Bool=false, confirmed:SessionChange?=nil) {
        guard engineReady,!busy,pendingUninstall==nil else {return}
        uninstallBackup=nil
        let now=ProcessInfo.processInfo.systemUptime
        if let recent, recent.action==action && recent.until>now {return}
        var resume=false
        if case .game(let id)=action {
            guard let item=games.first(where:{$0.id==id}),item.ready else {
                notice="请等 Steam 完成安装或更新。"
                return
            }
            resume=item.activity == .running
            if !resume,let p=pending,p.until>now {
                notice=p.id==id ? "启动请求已发送，请在 Steam 确认是否有首次安装提示。" :
                    "Steam 正在启动另一款游戏，请稍后再切换。"
                return
            }
        }
        if case .applyDisplay=action,let p=pending,p.until>now {
            notice="Steam 正在启动游戏，请稍后再更改缩放。"
            return
        }
        #if TESTING
        if let testAction {testAction(action); accepted(action,resume:resume,now:now);return}
        #endif
        busy = true
        let rt = runtime, mode = scale ?? screen, density = highDensity, work=preparing
        switch action {
        case .install,.repair: notice = "正在从 Valve 下载并校验 Windows Steam…"
        case .applyDisplay: notice = "正在等待 Steam 正常退出并应用设置…"
        case .game: notice = resume ? "正在切回游戏…" : confirmed != nil ? "正在检查游戏和下载状态，空闲后重启 Steam…" :
            "正在准备游戏…"
        default: notice = "正在验证并打开 Windows Steam…"
        }
        Task {
            do {
                // A user can click Play during a Steam update. Finish the
                // current write before revalidating the manifest for launch.
                let cache = (try? await work?.value) ?? prepared ?? [:]
                notice = try await rt.perform(action,options:[:],mode:mode,highDensity:density,
                                              resumeOnly:resume,standard:standard,confirmed:confirmed,reusing:cache)
                accepted(action,resume:resume,now:ProcessInfo.processInfo.systemUptime)
                if let scale {
                    screen = scale
                    settings.set(scale.rawValue, forKey:"Steam.scale")
                }
            } catch let request as SessionChange {
                notice = ""
                switchRequest = request
            } catch {
                notice = ""
                problem = error.localizedDescription
            }
            busy = false
            await refresh()
        }
    }
}
