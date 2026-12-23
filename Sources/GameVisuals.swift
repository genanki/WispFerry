// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI

extension Game {
    var shortTitle: String { id == Self.wukongBenchmark ? "黑神话：悟空" : title }
    var sizeText: String {
        guard size > 0 else {return ready ? "已安装" : "安装中"}
        return ByteCountFormatter.string(fromByteCount:size,countStyle:.file)
    }
    var playTitle: String {
        if !ready {return "查看下载"}
        if activity == .running {return "返回游戏"}
        if activity == .starting {return "启动中…"}
        return id == Self.wukongBenchmark ? "启动测试工具" : "开始游戏"
    }
    var playSymbol: String {
        if !ready {return "arrow.down.circle"}
        switch activity {case .starting:return "hourglass";case .running:return "arrow.up.forward.app";case .idle:return "play.fill"}
    }
    var subtitle: String {
        if !ready {return transfer?.label ?? "等待安装或更新"}
        if activity == .running {return "正在运行"}
        if activity == .starting {return "正在启动"}
        if id == Self.wukongBenchmark {return "性能测试工具"}
        return sizeText
    }
    var playHelp:String {
        if !ready {return "在 Steam 里查看进度"}
        if activity == .running {return "切换到已打开的游戏"}
        if activity == .starting {return "启动请求已发送，请留意 Steam 提示"}
        return "通过 Windows Steam 启动"
    }
}

private struct ArtRequest: Hashable {
    let id: UInt32
    let kind: ArtworkKind
    let version: Int
}

// Bind the result to the request too: a rapid switch between games must
// never paint the previous game's logo or thumbnail on the new selection.
struct SteamImage<Content:View,Placeholder:View>: View {
    @EnvironmentObject private var model: LibraryModel
    let id: UInt32
    let kind: ArtworkKind
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var loaded: (ArtRequest,CGImage)?

    var body: some View {
        let request = ArtRequest(id:id,kind:kind,version:model.artVersion)
        ZStack {
            if let (key,image) = loaded, key.id == id && key.kind == kind {
                content(Image(decorative:image,scale:1).resizable().interpolation(.high))
            } else {
                placeholder()
            }
        }
        .accessibilityHidden(true)
        .task(id:request) {
            let image = await model.art.image(kind,for:id)
            guard !Task.isCancelled else {return}
            loaded = image.map{ (request,$0) }
        }
    }
}

struct GameIcon: View {
    let game: Game
    let size: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius:size * 0.21, style:.continuous)
        SteamImage(id:game.id,kind:.icon) { icon in
            icon.scaledToFill()
        } placeholder: {
            let hue = Double((UInt64(game.id)*137)%360)/360
            shape.fill(Color(hue:hue,saturation:0.51,brightness:0.68))
                .overlay {
                    Text(verbatim:String(game.shortTitle.prefix(1)).uppercased())
                        .font(.system(size:size*0.5,weight:.semibold)).foregroundStyle(.white)
                }
        }
        .frame(width:size,height:size).clipShape(shape)
        .shadow(color:.black.opacity(0.12),radius:1,y:0.5)
    }
}

struct SteamMark: View {
    var size: CGFloat = 25
    var body: some View {
        SteamImage(id:0,kind:.steam) { icon in
            icon.scaledToFit()
        } placeholder: {
            Image(systemName:"arrow.up.forward.app.fill").resizable().scaledToFit().foregroundStyle(.secondary)
        }.frame(width:size,height:size)
    }
}

struct GameMenu: View {
    @EnvironmentObject private var model: LibraryModel
    let game: Game
    var body: some View {
        Button {model.play(game)} label: {Label(game.playTitle,systemImage:game.playSymbol)}
        Divider()
        let starred = model.favorites.contains(game.id)
        Button {model.favorite(game)} label: {
            Label(starred ? "取消收藏":"加入收藏",systemImage:starred ? "star.slash":"star")
        }
        Button {model.run(.manage(game.id))} label: {Label("在 Steam 管理游戏",systemImage:"square.and.pencil")}
        Button {model.run(.store(game.id))} label: {Label("在 Steam 查看商店页",systemImage:"arrow.up.right")}
        Divider()
        Button(role:.destructive) {model.requestUninstall(game)} label: {
            Label(model.sentUninstallID==game.id ? "请在 Steam 中确认":"卸载游戏…",systemImage:"trash")
        }
        .disabled(model.busy || model.sentUninstallID==game.id || !game.ready || game.activity != .idle)
    }
}

struct SelectGame<Content:View>: View {
    @EnvironmentObject private var model: LibraryModel
    let game: Game
    var sidebar = false
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    var body: some View {
        Button {
            if NSApp.currentEvent?.type == .leftMouseUp && NSApp.currentEvent?.clickCount == 2 {
                model.play(game)
            } else if sidebar {
                model.focus(game)
            } else {
                model.choose(game.id)
            }
        } label: {
            content().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .brightness(hovering ? 0.035:0)
        .onHover { hovering=$0 }
        .contextMenu { GameMenu(game:game) }
        .help(game.title + "，双击" + game.playTitle)
        .accessibilityLabel(game.title)
        .accessibilityHint("选择游戏")
        .accessibilityAction(named:Text(game.playTitle)){model.play(game)}
    }
}

// Use explicit foreground/background pairs here. macOS accent and inactive
// window styles can turn a prominent white button nearly clear over cover art.
private struct BannerButton: ButtonStyle {
    var primary = false
    @State private var hover=false
    func makeBody(configuration:Configuration) -> some View {
        let pressed=configuration.isPressed
        return configuration.label
            .font(.system(size:primary ? 14:16,weight:primary ? .semibold:.medium))
            .foregroundStyle(primary ? Color.black:Color.white)
            .frame(minWidth:primary ? 78:39,minHeight:39)
            .padding(.horizontal,primary ? 20:0)
            .background {
                if primary {
                    Capsule().fill(Color.white.opacity(pressed ? 0.77:(hover ? 0.89:1)))
                } else {
                    Circle().fill(.black.opacity(0.40))
                        .overlay(Circle().fill(.white.opacity(pressed ? 0.28:(hover ? 0.24:0.13))))
                        .overlay(Circle().strokeBorder(.white.opacity(0.23),lineWidth:1))
                }
            }
            .contentShape(.capsule)
            .shadow(color:.black.opacity(0.15),radius:3,y:1)
            .scaleEffect(pressed ? 0.97:1)
            .onHover{hover=$0}
    }
}

struct GameBanner: View {
    @EnvironmentObject private var model: LibraryModel
    let game:Game
    let height: CGFloat
    let inset: CGFloat
    var body: some View {
        GeometryReader { proxy in
            let w=proxy.size.width
            ZStack(alignment:.bottomLeading) {
                SteamImage(id:game.id,kind:.hero) { art in
                    art.scaledToFill()
                } placeholder: {
                    Color(red:0.145,green:0.17,blue:0.205).overlay(alignment:.trailing) {
                        GameIcon(game:game,size:min(w*0.24,height*0.6)).padding(.trailing,w*0.10)
                    }
                }
                .frame(width:w,height:height).clipped()
                LinearGradient(colors:[.black.opacity(0.52),.black.opacity(0.18),.clear],
                               startPoint:.leading,endPoint:UnitPoint(x:0.71,y:0.5))
                LinearGradient(stops:[.init(color:.clear,location:0.32),.init(color:.black.opacity(0.12),location:0.6),
                                      .init(color:.black.opacity(0.66),location:1)], startPoint:.top,endPoint:.bottom)
                VStack(alignment:.leading,spacing:0) {
                    let logoWidth = min(w*0.39, height*1.17, 362)
                    SteamImage(id:game.id,kind:.logo) { mark in
                        mark.scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                            .shadow(color:.black.opacity(0.32),radius:4,y:2)
                    } placeholder: {
                        Text(verbatim:game.title).foregroundStyle(.white)
                            .font(.system(size:30,weight:.bold)).lineLimit(2).minimumScaleFactor(0.7)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                    }
                    .frame(width:logoWidth,height:height*0.56 - (game.ready ? 0:24))
                    .padding(.bottom,9)
                    HStack(spacing:11) {
                        Button {model.play(game)} label: {
                            HStack(spacing:8) {
                                Image(systemName:game.playSymbol).font(.system(size:13,weight:.bold))
                                Text(game.playTitle)
                            }
                        }
                        .buttonStyle(BannerButton(primary:true))
                        .help(game.playHelp)
                        .accessibilityLabel(game.playTitle)
                        let starred=model.favorites.contains(game.id)
                        Button {model.favorite(game)} label: {
                            Image(systemName:starred ? "star.fill":"star")
                                .foregroundStyle(starred ? Color.yellow : Color.white)
                        }.help(starred ? "取消收藏":"加入收藏").accessibilityLabel(starred ? "取消收藏":"加入收藏")
                    }
                    .buttonStyle(BannerButton())
                    if !game.ready {
                        Text(game.detail).font(.callout.weight(.medium)).foregroundStyle(.white)
                            .monospacedDigit().padding(.top,9)
                    }
                }
                .padding(.leading,inset).padding(.bottom,min(32,height*0.112))
            }
            .frame(width:w,height:height).clipped()
        }.frame(height:height)
        .overlay(alignment:.bottom) {
            if let transfer=game.transfer {
                ProgressView(value:transfer.fraction).progressViewStyle(.linear)
                    .accessibilityLabel(transfer.label)
            }
        }
        .contextMenu {GameMenu(game:game)}
    }
}
