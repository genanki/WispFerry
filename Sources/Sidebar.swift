// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI

struct LibrarySidebar: View {
    @EnvironmentObject private var model:LibraryModel
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:38,height:38)
                Text(Edition.name).font(.system(size:19,weight:.bold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }.padding(.horizontal,15).padding(.top,41).padding(.bottom,17)
            HStack(spacing:7) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("搜索游戏",text:$model.filter).textFieldStyle(.plain).focused($searching)
                    .onSubmit {
                        if let game=model.filtered.first {model.choose(game.id); searching=false}
                    }
                    .onExitCommand {model.filter=""; searching=false}
                    .onChange(of:model.filter) {_,text in
                        if !text.isEmpty && model.section != .favorites {model.section = .library}
                    }
                if !model.filter.isEmpty {
                    Button {model.filter=""; searching=true} label: {Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal,9).frame(height:31)
            .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
            .overlay {RoundedRectangle(cornerRadius:9).strokeBorder(searching ? Color.accentColor:Color.primary.opacity(0.06),lineWidth:searching ? 2:0.5)}
            .padding(.horizontal,15).padding(.bottom,14)
            .onChange(of:model.searchRequest){_,_ in searching=true}
            ScrollView {
                VStack(alignment:.leading,spacing:3) {
                    SideAction(title:"游戏库",symbol:"square.grid.2x2.fill",selected:model.section == .library) {
                        model.navigate(.library)
                    }
                    SideAction(title:"我的收藏",symbol:"star",selected:model.section == .favorites) {
                        model.navigate(.favorites)
                    }
                    if !model.games.isEmpty {
                        HStack {
                            Text("我的游戏")
                            Spacer()
                            Text("\(model.games.count)").monospacedDigit()
                        }
                        .font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal,12).padding(.top,19).padding(.bottom,6)
                        LazyVStack(spacing:3) {
                            ForEach(model.games) {game in
                                SideGame(game:game,selected:model.section == .game && model.selection == game.id)
                            }
                        }
                    }
                }.padding(.horizontal,10)
            }.scrollIndicators(.never)
            VStack(spacing:3) {
                SideAction(title:"工具",symbol:"square.grid.3x3",selected:model.section == .tools) {model.navigate(.tools)}
                SideAction(title:"Steam 设置",symbol:"gearshape") {model.controls=true}
                    .help("Steam 设置  ⌘,")
                Divider().padding(.horizontal,8).padding(.vertical,8)
                HStack(spacing:4) {
                    Button {model.run(.open)} label:{
                        HStack(spacing:8) {
                            SteamMark(size:28)
                            Text("打开 Steam").font(.system(size:14,weight:.medium)).lineLimit(1).fixedSize()
                            Spacer(minLength:0)
                        }.padding(.leading,10).frame(height:42).sideHighlight(false)
                    }.help("打开 Windows 版 Steam")
                    Button("退出"){model.quitSteam()}
                        .buttonStyle(.bordered).controlSize(.regular)
                        .accessibilityLabel("退出 Steam").help("退出 \(Edition.name) 中的 Windows Steam")
                        .fixedSize().padding(.trailing,6)
                }.buttonStyle(.plain)
            }.padding(.horizontal,10).padding(.top,8).padding(.bottom,15)
        }
        .background(Color(nsColor:.windowBackgroundColor).overlay(Color.primary.opacity(0.025)))
    }
}

private struct SideAction:View {
    let title: String
    let symbol: String
    var selected=false
    let action: ()->Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:symbol)
                    .font(.system(size:16,weight:.medium))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .frame(width:26)
                Text(title).font(.system(size:14,weight:selected ? .semibold:.regular))
                Spacer(minLength:0)
            }
            .frame(height:36).padding(.horizontal,10).sideHighlight(selected)
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
}

private struct SideGame:View {
    let game:Game
    let selected:Bool
    var body: some View {
        SelectGame(game:game,sidebar:true) {
            HStack(spacing:10) {
                GameIcon(game:game,size:27)
                VStack(alignment:.leading,spacing:2) {
                    Text(verbatim:game.shortTitle).lineLimit(2).multilineTextAlignment(.leading)
                        .font(.system(size:13.5,weight:selected ? .semibold:.regular))
                    if game.id == Game.wukongBenchmark || !game.ready || game.activity != .idle {
                        Text(game.subtitle).foregroundStyle(.secondary).font(.caption)
                    }
                }
                Spacer(minLength:0)
            }.frame(minHeight:34).padding(.vertical,5).padding(.horizontal,10).sideHighlight(selected)
        }.accessibilityAddTraits(selected ? .isSelected:[])
    }
}

private struct SideHighlight:ViewModifier {
    let selected:Bool
    @State private var hovering=false
    func body(content:Content) -> some View {
        content.contentShape(Rectangle())
            .background(selected ? Color.accentColor.opacity(0.14):Color.primary.opacity(hovering ? 0.06:0),
                        in:RoundedRectangle(cornerRadius:9,style:.continuous))
            .onHover{ hovering=$0 }
    }
}
private extension View {
    func sideHighlight(_ selected:Bool) -> some View {modifier(SideHighlight(selected:selected))}
}
