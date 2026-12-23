// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI
import AppKit

@main @MainActor
struct Preview {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance=NSAppearance(named:.darkAqua)
        let base=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let rt=Runtime(base:base,root:base.appendingPathComponent(".build/fixtures"),
                       engine:base.appendingPathComponent("unused/engine"),policy:base.appendingPathComponent("unused/policy"))
        let defaultsName="local.wispferry.community.preview-"+UUID().uuidString
        let defaults=UserDefaults(suiteName:defaultsName)!
        defer {defaults.removePersistentDomain(forName:defaultsName)}
        let art=SteamArtwork(steam:rt.library.steam)
        let model=LibraryModel(runtime:rt,settings:defaults,artwork:art)
        model.finishPreviewScan()
        model.testAction = {_ in fatalError("Preview cannot run any Steam command")}
        // Only render the shipped layout with fixtures.
        let first=Game(id:Game.fallout,name:"Fallout 4",folder:"Fallout 4",ready:true,size:38308066801,build:1)
        let tool=Game(id:Game.wukongBenchmark,name:"Benchmark",folder:"Benchmark",ready:true,size:8800000000,build:1)
        let download=Game(id:902341,name:"新游戏 · 安装示例",folder:"Example",ready:false,size:0,build:0,
                          transfer:SteamTransfer(phase:.download,completed:6000000000,total:10000000000))
        let interaction=LibraryModel(runtime:rt,settings:defaults,artwork:art)
        interaction.games=[first,tool,download]
        var requests=[Runtime.Action]()
        interaction.testAction={requests.append($0)}
        for _ in 0..<10 {interaction.play(first)}
        interaction.play(tool)
        interaction.run(.applyDisplay)
        precondition(requests == [.game(first.id)] && interaction.games.first?.activity == .starting)
        print("PASS repeated launch and client switch coalesced while Steam is starting a game")
        let now=ProcessInfo.processInfo.systemUptime
        interaction.games=interaction.activities(interaction.games,running:[first.id],now:now)
        precondition(interaction.games.first?.playTitle == "返回游戏")
        interaction.games=interaction.activities(interaction.games,running:[],now:now)
        precondition(interaction.games.first?.activity == .idle)
        interaction.play(tool)
        interaction.games=interaction.activities(interaction.games,running:[],now:now+60)
        precondition(interaction.games[1].activity == .idle && requests.last == .game(tool.id))
        print("PASS running, stopped and canceled first-run dialog transitions")
        requests=[]
        for _ in 0..<10 {interaction.play(download)}
        for _ in 0..<10 {interaction.run(.library)}
        for _ in 0..<10 {interaction.run(.open)}
        precondition(requests == [.downloads,.library,.open])
        print("PASS repeated install, download and open commands merged")
        interaction.requestUninstall(download)
        precondition(interaction.pendingUninstall==nil)
        interaction.requestUninstall(tool)
        precondition(interaction.pendingUninstall==nil)
        interaction.games=[first,tool]
        interaction.choose(first.id)
        interaction.requestUninstall(tool)
        precondition(interaction.pendingUninstall==tool && interaction.selection==first.id)
        interaction.pendingUninstall=nil
        precondition(interaction.games==[first,tool] && !interaction.busy)
        print("PASS cancel uninstall keeps the selection and both titles")
        interaction.games=interaction.activities(interaction.games,running:[tool.id],now:now+62)
        interaction.requestUninstall(interaction.games[1])
        precondition(interaction.pendingUninstall==nil)
        interaction.uninstall(tool)
        precondition(!interaction.busy && requests==[.downloads,.library,.open])
        print("PASS reject busy, downloading or changed game before uninstall")
        guard !CommandLine.arguments.contains("--checks-only") else { return }
        let standard=NSSize(width:1050,height:720)
        let named=Set(CommandLine.arguments.dropFirst())
        for (name,size) in [("library",standard),("light",standard),("list",standard),("tools",standard),("large",NSSize(width:1380,height:810)),("empty",standard),("none",standard),("fallback",standard),("favorite",standard),("prefs",NSSize(width:480,height:450)),("minimum",NSSize(width:818,height:568)),("window",NSSize(width:932,height:674)),("ready",NSSize(width:932,height:674)),("benchmark",NSSize(width:932,height:674)),
                             ("favorite-notice",NSSize(width:818,height:606)),("favorite-large",NSSize(width:1380,height:810)),
                             ("search-empty",NSSize(width:818,height:568)),
                             ("small",NSSize(width:818,height:568)),("fixture",NSSize(width:818,height:674)),
                             ("active",standard),("transfer",NSSize(width:818,height:568)),
                             ("start",NSSize(width:932,height:674)),("history",NSSize(width:720,height:328))] {
            if !named.isEmpty && !named.contains(name) {continue}
            let isLight=["light","list","ready","minimum","tools","favorite","prefs","fallback","none"].contains(name)
            app.appearance=NSAppearance(named:isLight ? .aqua:.darkAqua)
            model.steam=name != "start"
            model.selection=["library","ready"].contains(name) ? first.id : tool.id
            model.games = [tool,first]
            if name=="favorite-notice" {
                model.games.append(Game(id:250900,name:"The Binding of Isaac: Rebirth",folder:"The Binding of Isaac Rebirth",
                                        ready:true,size:1666886747,build:1))
            }
            if name=="active" || name=="transfer" {
                model.games[0].activity = .running
                model.games.append(download)
                if name=="transfer" {model.selection=download.id}
            }
            if name=="none" || name=="empty" {model.games=[]}
            if name=="fallback" {
                let example=Game(id:12223333,name:"Steam 游戏示例 · 离线图标测试",folder:"Example",ready:false,size:0,build:1)
                model.games.append(example)
                model.selection=example.id
            }
            if ["ready","benchmark","transfer"].contains(name) {model.focus(model.current!)}
            else if ["tools","fixture","small"].contains(name) {model.navigate(.tools)}
            else if ["favorite","favorite-notice","favorite-large"].contains(name) {model.navigate(.favorites)}
            else {model.navigate(.library)}
            if name=="search-empty" {model.filter="Portal"}
            if name=="light" || name=="minimum" {model.selection=first.id}
            model.layout = ["list","active"].contains(name) ? .list:.covers
            await model.prepareArt(for:model.games)
            model.benchmark=name == "fixture" ? BenchmarkScore(
                stamp:.init(url:base,date:Date(timeIntervalSince1970:0),bytes:0),average:50,minimum:40,maximum:60,
                resolution:"1920 × 1080",generated:false) : nil
            model.benchmarkRequest=name=="fixture" ? .dx12:nil
            model.benchmarkIssue=name=="small" ? .init(date:Date(),code:0xc0000409,requested:.dx12):nil
            model.notice=name=="fixture" ? "界面测试用示例数据" : ""
            if name=="favorite-notice" {model.notice="已将请求交给 Windows Steam。"}
            let panel:AnyView
            if name=="prefs" {
                panel=AnyView(ControlPanel(model:model,scale:.auto).background(Color(nsColor:.windowBackgroundColor)))
            } else if name=="history" {
                var rows=[BenchmarkScore.Row]()
                for n in 0..<5 {
                    let stamp=BenchmarkScore.Stamp(url:base.appendingPathComponent("fixture-\(n)"),
                        date:Date(timeIntervalSince1970:Double(3600-n*120)),bytes:0)
                    let score=BenchmarkScore(stamp:stamp,average:Double(35-n),minimum:12,maximum:52,
                        resolution:n==4 ? nil:"1920 × 1080",generated:n==4 ? nil:n%2==0,
                        floor95:20,quality:n%3+1,clarity:n==1 ? 100:66)
                    rows.append(.init(score:score,request:n==4 ? nil:.dx12,
                                      exitCode:n==4 ? nil:n==1 ? 0xc0000409:0))
                }
                panel=AnyView(BenchmarkHistoryView(runtime:rt,fixtures:rows).background(Color(nsColor:.windowBackgroundColor)))
            } else {
                panel=AnyView(LibraryView(model:model))
            }
            let view=NSHostingView(rootView:panel.environment(\.locale,Locale(identifier:"zh-Hans")).environment(\.colorScheme,isLight ? .light:.dark))
            let bounds=NSRect(origin:.zero,size:name=="prefs" ? view.fittingSize : size)
            view.frame=bounds
            let window=NSWindow(contentRect:bounds,styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false
            window.contentView=view
            window.appearance=app.appearance
            for _ in 0..<4 {
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                try await Task.sleep(for:.milliseconds(85))
            }
            let pixels=bounds.integral.size
            guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2*Int(pixels.width),pixelsHigh:2*Int(pixels.height),
                 bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else {exit(1)}
            rep.size=pixels
            view.cacheDisplay(in:bounds,to:rep)
            guard let png=rep.representation(using:.jpeg,properties:[.compressionFactor:0.88]) else {exit(2)}
            try png.write(to:base.appendingPathComponent(".build/preview-\(name).jpg"))
            print("PASS \(name) \(png.count) bytes")
            window.close()
        }
    }
}
