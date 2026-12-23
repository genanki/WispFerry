// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI

struct GameShelf: View {
    @EnvironmentObject private var model: LibraryModel
    let width: CGFloat
    let inset: CGFloat
    private var heading: String {
        if !model.searchTerm.isEmpty {return "搜索结果"}
        return model.section == .favorites ? "我的收藏":"游戏库"
    }
    var body: some View {
        let games = model.filtered, selected = model.featured?.id
        VStack(alignment:.leading,spacing:19) {
            HStack(alignment:.center,spacing:10) {
                Text(heading).font(.system(size:22,weight:.bold))
                Text("\(games.count)").font(.system(size:16,weight:.medium)).foregroundStyle(.secondary)
                    .monospacedDigit().baselineOffset(-1)
                Spacer()
                Button {model.run(.library)} label: {Label("安装游戏",systemImage:"plus")}
                    .help("打开 Windows Steam 游戏库，选择要安装的游戏  ⌘N")
                Picker("显示方式",selection:$model.layout) {
                    Label("封面",systemImage:"square.grid.2x2").tag(LibraryLayout.covers)
                    Label("列表",systemImage:"list.bullet").tag(LibraryLayout.list)
                }
                .pickerStyle(.segmented).labelsHidden().labelStyle(.iconOnly).fixedSize()
                .help("以封面或列表显示")
            }
            if model.layout == .covers {
                let cols = max(2,min(games.count,Int((width-inset*2+22)/264)))
                let grid = Array(repeating:GridItem(.flexible(maximum:420),spacing:22,alignment:.topLeading),count:cols)
                LazyVGrid(columns:grid,alignment:.leading,spacing:24) {
                    ForEach(games) {game in
                        Cover(game:game,selected:game.id==selected)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            } else {
                LazyVStack(spacing:4) {
                    ForEach(games) {game in
                        ListEntry(game:game,selected:game.id==selected)
                    }
                }
            }
        }
        .padding(.horizontal,inset).padding(.top,24).padding(.bottom,30)
    }
}

private struct Cover: View {
    @EnvironmentObject private var model: LibraryModel
    let game:Game
    let selected: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius:10,style:.continuous)
        VStack(alignment:.leading,spacing:12) {
            SelectGame(game:game) {
                Color.clear
                    .aspectRatio(460.0/215,contentMode:.fit)
                    .overlay {
                        GeometryReader { bounds in
                            SteamImage(id:game.id,kind:.header) { art in
                                art.scaledToFill()
                            } placeholder: {
                                Color(nsColor:.controlBackgroundColor).overlay {
                                    GameIcon(game:game,size:min(76,bounds.size.height*0.55))
                                }
                            }
                            .frame(width:bounds.size.width,height:bounds.size.height)
                        }
                        .clipShape(shape)
                    }
                    .overlay {shape.strokeBorder(.primary.opacity(0.09),lineWidth:1)}
                    .shadow(color:.black.opacity(0.13),radius:4,y:2)
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius:13,style:.continuous)
                                .stroke(Color.accentColor,lineWidth:2.5).padding(-3)
                        }
                    }
            }
            .accessibilityAddTraits(selected ? .isSelected:[])
            HStack(spacing:9) {
                SelectGame(game:game) {
                    HStack(spacing:10) {
                        GameIcon(game:game,size:33)
                        VStack(alignment:.leading,spacing:3) {
                            Text(verbatim:game.shortTitle).font(.system(size:14,weight:.semibold)).lineLimit(1)
                            Text(game.subtitle).font(.system(size:12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength:0)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                Menu {
                    GameMenu(game:game)
                } label: {Image(systemName:"ellipsis").frame(width:24,height:27).contentShape(.rect)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(game.title+"的更多操作").help("更多操作")
            }
            .padding(.horizontal,1)
        }
    }
}

private struct ListEntry: View {
    @EnvironmentObject private var model:LibraryModel
    let game:Game
    let selected:Bool
    @State private var hovering=false
    var body: some View {
        HStack(spacing:12) {
            SelectGame(game:game) {
                HStack(spacing:12) {
                    GameIcon(game:game,size:35)
                    Text(verbatim:game.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                    if model.favorites.contains(game.id) {
                        Image(systemName:"star.fill").foregroundStyle(.yellow).accessibilityLabel("已收藏")
                    }
                    Spacer(minLength:6)
                    Text(game.ready && game.activity == .idle ? game.sizeText : game.subtitle)
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                .frame(minHeight:54).contentShape(.rect)
            }
            .accessibilityAddTraits(selected ? .isSelected:[])
            Button {model.play(game)} label: {
                Image(systemName:game.playSymbol).font(.system(size:11)).frame(width:17,height:19)
            }
            .help(game.playTitle).accessibilityLabel(game.playTitle)
            Menu {GameMenu(game:game)} label: {Image(systemName:"ellipsis").frame(width:20,height:21)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(game.title+"的更多操作").help("更多操作")
        }
        .padding(.horizontal,12).background {
            RoundedRectangle(cornerRadius:10,style:.continuous)
                .fill(selected ? Color.accentColor.opacity(0.13):Color.primary.opacity(hovering ? 0.055:0.02))
        }.onHover {hovering=$0}
    }
}
