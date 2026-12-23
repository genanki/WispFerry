// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI
import AppKit

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    var body: some View {
        VStack(spacing:0) {
            if model.engineReady && model.steam {
                GeometryReader { size in
                    let side = min(256,max(210,size.size.width*0.218))
                    HStack(alignment:.top,spacing:0) {
                        LibrarySidebar().frame(width:side)
                        Divider()
                        mainArea(width:size.size.width-side-1,height:size.size.height)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center)
                    }
                }
            } else {
                SetupView(model:model)
            }
            if model.busy || !model.notice.isEmpty {
                Divider()
                HStack(spacing:9) {
                    if model.busy {ProgressView().controlSize(.small)}
                    else {Image(systemName:"info.circle").foregroundStyle(.secondary)}
                    Text(model.notice).font(.callout).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:10)
                    if !model.busy {
                        if let backup=model.uninstallBackup {
                            Button("查看备份"){NSWorkspace.shared.activateFileViewerSelecting([backup])}
                                .fixedSize().help("在访达中显示存档备份")
                        }
                        Button {model.notice="";model.uninstallBackup=nil} label:{Image(systemName:"xmark.circle.fill")}
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("关闭提示")
                    }
                }.padding(.horizontal,19).padding(.vertical,10)
            }
        }
        .frame(minWidth:818,minHeight:568)
        .background(Color(nsColor:.windowBackgroundColor))
        .ignoresSafeArea(.container,edges:.top)
        .disabled(model.busy)
        .environmentObject(model)
        .sheet(isPresented:$model.controls){ControlPanel(model:model,scale:model.screen)}
        .alert("退出 Windows Steam？",
               isPresented:Binding(get:{model.quitWarning != nil},set:{if !$0 {model.quitWarning=nil}}),
               presenting:model.quitWarning) { warning in
            Button("取消",role:.cancel) {}.keyboardShortcut(.defaultAction)
            Button("退出 Steam",role:.destructive) {model.quitSteam(confirmed:warning)}
        } message: { warning in
            Text(warning.localizedDescription)
        }
        .alert(Text(verbatim:"卸载「\(model.pendingUninstall?.title ?? "")」？"),
               isPresented:Binding(get:{model.pendingUninstall != nil},set:{if !$0 {model.pendingUninstall=nil}}),
               presenting:model.pendingUninstall) { game in
            Button("取消",role:.cancel) {}.keyboardShortcut(.defaultAction)
            Button("前往 Steam") {model.uninstall(game)}
                .disabled(model.busy || !model.games.contains(game))
        } message: { _ in
            Text("\(Edition.name) 会先备份游戏安装目录内识别到的存档。请在 Windows Steam 中确认卸载。\n\n如果游戏另行询问是否删除存档，请选「否」。")
        }
        .alert(item:$model.switchRequest) {request in
            Alert(title:Text(request.title),message:Text(request.localizedDescription),
                  primaryButton:.default(Text("重启并继续")) {model.run(.game(request.id),standard:request.standard,confirmed:request)},
                  secondaryButton:.cancel(Text("取消")))
        }
        .alert("操作未完成",isPresented:Binding(get:{model.problem != nil},set:{if !$0 {model.problem = nil}})){
            Button("好",role:.cancel) {}
        } message:{ Text(model.problem ?? "") }
    }

    @ViewBuilder private func mainArea(width:CGFloat,height:CGFloat) -> some View {
        let inset = min(42,max(22,width*0.038))
        if model.section == .tools {
            ScrollView {ToolsView(inset:inset)}
        } else if let game=model.featured {
            let banner = min(440,max(234,min(height*0.46,width*0.42)))
            ScrollView {
                VStack(spacing:0) {
                    GameBanner(game:game,height:banner,inset:inset)
                    GameShelf(width:width,inset:inset)
                }
            }
            .id(model.shelfVisit)
        } else if !model.scanned && model.games.isEmpty {
            ProgressView().controlSize(.small)
        } else if !model.searchTerm.isEmpty {
            ContentUnavailableView {
                Label("没有匹配的游戏",systemImage:"magnifyingglass")
            } description: {
                Text("试试中文名、英文名或 Steam 游戏编号。")
            } actions: {
                Button("清除搜索"){ model.filter="" }
            }
        } else if model.section == .favorites {
            ContentUnavailableView {
                Label("还没有收藏",systemImage:"star")
            } description: {
                Text("在游戏库中点星标，就能把常玩的游戏放在这里。")
            } actions: {
                Button("浏览游戏库"){model.navigate(.library)}
            }
        } else {
            ContentUnavailableView {
                Label("游戏库是空的",systemImage:"square.grid.2x2")
            } description: {
                Text("在 Windows Steam 的默认 C 盘安装游戏，下载后会自动显示在这里。")
            } actions: {
                Button("从 Steam 安装游戏"){model.run(.library)}.buttonStyle(.borderedProminent)
                Button("查看下载"){model.run(.downloads)}
            }
        }
    }

}

#if !TESTING
@main struct WispFerryApp: App {
    @StateObject private var model = LibraryModel()
    private let showingComponents = false
    var body: some Scene {
        Window(Edition.name, id:"main") {
            LibraryView(model:model).task {
                await model.prepareRuntime()
                while !Task.isCancelled {
                    await model.refresh(periodic:true)
                    do {try await Task.sleep(for:.seconds(4))} catch {break}
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                Task {await model.refresh()}
            }
        }
        .defaultSize(width:1050,height:720)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .commands {
            CommandGroup(replacing:.newItem) {
                Button("从 Steam 安装游戏"){model.run(.library)}
                    .keyboardShortcut("n").disabled(!model.engineReady || !model.steam || model.busy)
            }
            CommandGroup(replacing:.appSettings) {
                Button("Steam 设置…"){model.controls=true}
                    .keyboardShortcut(",").disabled(!model.engineReady || !model.steam || model.busy || showingComponents)
            }
            CommandGroup(after:.toolbar) {
                Button("游戏库"){model.navigate(.library)}.keyboardShortcut("1")
                Button("我的收藏"){model.navigate(.favorites)}.keyboardShortcut("2")
                Button("工具"){model.navigate(.tools)}.keyboardShortcut("3")
                Divider()
                Button("搜索游戏") {
                    if model.section == .tools || model.section == .game {model.navigate(.library)}
                    model.searchRequest += 1
                }.keyboardShortcut("f")
                Button("刷新游戏库"){Task{await model.refresh(reloadArt:true)}}.keyboardShortcut("r")
            }
            CommandMenu("游戏") {
                Button("试运行 Windows 扫雷"){model.playDemo()}.disabled(!model.engineReady || model.busy)
                Divider()
                Button("启动所选游戏"){if let game=model.featured {model.play(game)}}
                    .keyboardShortcut(.return,modifiers:.command)
                    .disabled(!model.engineReady || !model.steam || model.busy || model.featured?.ready != true || model.section == .tools)
                Divider()
                Button("打开 Steam"){model.run(.open)}.disabled(!model.engineReady || !model.steam || model.busy)
                Button("查看下载"){model.run(.downloads)}.disabled(!model.engineReady || !model.steam || model.busy)
                Button("退出 Steam"){model.quitSteam()}.disabled(!model.engineReady || !model.steam || model.busy)
            }
        }
    }
}
#endif
