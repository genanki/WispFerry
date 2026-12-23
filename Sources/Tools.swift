// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI

struct ToolsView: View {
    @EnvironmentObject private var model: LibraryModel
    let inset: CGFloat

    var body: some View {
        VStack(alignment:.leading, spacing:24) {
            Text("工具").font(.system(size:26,weight:.bold))
            VStack(alignment:.leading,spacing:10) {
                Text("Windows Steam").font(.headline)
                VStack(alignment:.leading,spacing:16) {
                    row("安装游戏", "在 Steam 库中选择游戏，安装到默认 C 盘。", "square.and.arrow.down") {
                        Button("打开游戏库") {model.run(.library)}
                    }
                    Divider()
                    row("下载与更新", "在 Steam 里查看队列、暂停或继续下载。","arrow.down.circle") {
                        Button("查看下载") {model.run(.downloads)}
                    }
                    Divider()
                    row("客户端设置", "调整显示比例，或修复 Windows Steam。","gearshape") {
                        Button("打开设置…") {model.controls = true}
                    }
                }.padding(17).settingBox()
            }
            TestResults()
            VStack(alignment:.leading,spacing:10) {
                Text("Steam 官方网站").font(.headline)
                VStack(alignment:.leading,spacing:16) {
                    web("Steam 商店","浏览游戏、评测和系统需求。","bag","https://store.steampowered.com/?l=schinese")
                    Divider()
                    web("Steam 客服","查找账号、下载和游戏问题的解决方法。","questionmark.circle","https://help.steampowered.com/zh-cn/")
                }.padding(17).settingBox()
                Text("网页使用 Mac 默认浏览器打开。").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal,inset).padding(.top,42).padding(.bottom,28)
        .frame(maxWidth:820,alignment:.leading).frame(maxWidth:.infinity,alignment:.center)
    }

    private func row<Control:View>(_ title:String,_ text:String,_ symbol:String,
                                   @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing:11) {
            Image(systemName:symbol).font(.title2).frame(width:32).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:4) {
                Text(title).fontWeight(.medium)
                Text(text).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            control().fixedSize()
        }
    }
    private func web(_ title:String,_ text:String,_ symbol:String,_ link:String) -> some View {
        row(title,text,symbol) {
            Button {
                guard let target=URL(string:link),NSWorkspace.shared.open(target) else {
                    model.problem="未能打开默认浏览器。"
                    return
                }
            } label: {
                Label("打开",systemImage:"arrow.up.right").frame(minWidth:62)
            }.help("在 Mac 默认浏览器打开 "+link).accessibilityLabel("打开"+title)
        }
    }
}
