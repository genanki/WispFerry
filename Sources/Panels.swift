// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI

private enum Confirmation: Identifiable {
    case repair, restart
    var id: Self {self}
}

struct ControlPanel: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State var scale: ScreenMode
    @AppStorage(GameMemory.setting) private var emergencyMemory = false
    @State private var confirmation: Confirmation?
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text("Steam 设置").font(.title2.bold())
                Spacer()
                Button("完成") {dismiss()}.keyboardShortcut(.cancelAction)
            }
            GroupBox {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Label("游戏内显示帧率",systemImage:"speedometer")
                        Spacer()
                        Toggle("游戏内显示帧率",isOn:$model.showFPS)
                            .labelsHidden().toggleStyle(.switch).disabled(model.busy)
                    }
                    Text("在使用 Metal 的游戏右上角显示 FPS，下次启动游戏时生效。可在 Steam 的「游戏中」设置里关闭原有的性能监视器。")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(10)
            }
            GroupBox {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Label("紧急内存保护",systemImage:"memorychip")
                        Spacer()
                        Toggle("紧急内存保护",isOn:$emergencyMemory)
                            .labelsHidden().toggleStyle(.switch).disabled(model.busy)
                    }
                    Text("内存紧张时提醒保存。开启后，若游戏持续占用大量内存并危及系统，游戏会自动退出，未保存的进度可能丢失。更改在下次打开 Windows Steam 时生效。")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(10)
            }
            GroupBox {
                VStack(alignment:.leading,spacing:13) {
                    HStack {
                        Label("界面缩放",systemImage:"display")
                        Spacer()
                        Picker("界面缩放",selection:$scale) {
                            ForEach(ScreenMode.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().frame(width:184)
                    }
                    Text("自动模式在高分屏上使用 200% 缩放。")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    HStack {
                        Text("将使用 \(scale.dpi(highDensity:model.highDensity)) DPI").font(.caption)
                        Spacer()
                        Button("应用并重启 Steam…") {confirmation = .restart}.buttonStyle(.borderedProminent)
                    }
                }.padding(10)
            }
            VStack(alignment:.leading,spacing:8) {
                Label("Windows Steam",systemImage:"externaldrive").fontWeight(.medium)
                Text("使用默认的 C 盘游戏库。修复会重新运行 Valve 安装器，请先在 Steam 菜单中退出客户端。")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button("修复 Steam…"){confirmation = .repair}
            }
            Divider()
            HStack {
                Text(Edition.name + "  " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "预览")).font(.system(.caption, design:.monospaced))
                Spacer()
                Text(model.scaleLabel).font(.caption)
            }.foregroundStyle(.secondary)
        }.padding(24).frame(width:474)
        .alert(item:$confirmation) {target in
            switch target {
            case .restart:
                return Alert(title:Text("重启 Windows Steam？"),message:Text("请先保存并退出游戏。Steam 将暂时停止下载，重新打开后可续传。"),
                    primaryButton:.default(Text("应用并重启")) {dismiss();model.run(.applyDisplay,scale:scale)},
                    secondaryButton:.cancel(Text("取消")))
            case .repair:
                return Alert(title:Text("重新运行 Steam 安装器？"),message:Text("使用 \(Edition.name) 里的原目录，不执行卸载。Valve 可能需要重新登录。"),
                    primaryButton:.default(Text("开始修复")) {dismiss();model.run(.repair)},
                    secondaryButton:.cancel(Text("取消")))
            }
        }
    }
}

struct BenchmarkHistoryView: View {
    let runtime: Runtime
    @State private var rows: [BenchmarkScore.Row]?
    @Environment(\.dismiss) private var dismiss
    init(runtime: Runtime) {self.runtime=runtime}
    #if TESTING
    init(runtime: Runtime, fixtures:[BenchmarkScore.Row]) {
        self.runtime=runtime
        _rows=State(initialValue:fixtures)
    }
    #endif

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("最近的测试",systemImage:"clock.arrow.circlepath").font(.headline)
                Spacer()
                Button("完成") {dismiss()}.keyboardShortcut(.cancelAction)
            }
            if let rows {
                if rows.isEmpty {
                    Text("暂时没有可读取的完整成绩。").foregroundStyle(.secondary)
                } else {
                    Grid(alignment:.trailing,horizontalSpacing:12,verticalSpacing:10) {
                        GridRow {
                            Text("时间").gridColumnAlignment(.leading)
                            Text("启动请求")
                            Text("报告尺寸")
                            Text("画质 / 清晰度")
                            Text("帧生成")
                            Text("平均")
                            Text("95% 高于")
                            Text("最低")
                            Text("最高")
                            Text("退出")
                        }.font(.caption).foregroundStyle(.secondary)
                        Divider().gridCellUnsizedAxes(.horizontal)
                        ForEach(rows,id:\.score.stamp.url) { row in
                            let s=row.score
                            GridRow {
                                Text(s.stamp.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()))
                                    .help(s.stamp.date.formatted(date:.long,time:.standard))
                                Text(verbatim:row.request?.rawValue ?? "—")
                                Text(verbatim:s.resolution ?? "—")
                                Text(verbatim:(s.qualityLabel ?? "—") + " / " + (s.clarity.map(String.init) ?? "—"))
                                Text(s.generated.map{$0 ? "开":"关"} ?? "—")
                                Text(s.average,format:.number.precision(.fractionLength(1))).bold().foregroundStyle(Color.accentColor)
                                Text(verbatim:s.floor95.map{ $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                                Text(s.minimum,format:.number.precision(.fractionLength(1)))
                                Text(s.maximum,format:.number.precision(.fractionLength(1)))
                                Text(row.exitCode.map { $0 == 0 ? "正常" : "异常" } ?? "—")
                                    .foregroundStyle(row.exitCode.map { $0 != 0 } == true ? Color.orange : Color.secondary)
                                    .help(row.exitCode == nil ? "尚无可匹配的退出记录" : "Steam 记录的测试工具退出状态 " + row.exitLabel)
                                    .accessibilityValue(row.exitLabel)
                            }
                        }
                    }.monospacedDigit().fixedSize(horizontal:true,vertical:false)
                }
            } else {
                ProgressView().controlSize(.small)
            }
            Text("最近 5 次完整成绩，单位为 FPS。画质、清晰度和尺寸来自工具报告，可能与菜单或 Retina 实际输出不同。开启帧生成时，帧率包括生成帧。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Text("启动请求和退出状态来自 Steam。已保存的成绩会保留。将鼠标停在「异常」上可查看退出码。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        .padding(18)
        .frame(minWidth:660,idealWidth:720,alignment:.leading)
        .task {
            guard rows == nil else {return}
            let work=Task.detached(priority:.utility) { [runtime] in BenchmarkScore.recent(runtime) }
            let values=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
            if !Task.isCancelled {rows=values}
        }
    }
}



extension View {
    func settingBox() -> some View {
        let box = RoundedRectangle(cornerRadius:12,style:.continuous)
        return background(Color(nsColor:.controlBackgroundColor).opacity(0.7),in:box)
            .overlay {box.strokeBorder(Color.primary.opacity(0.09),lineWidth:1)}
    }
}

struct TestResults: View {
    @EnvironmentObject private var model: LibraryModel
    @State private var showHistory=false
    var body:some View {
        if model.benchmark != nil || model.benchmarkIssue != nil {
            VStack(alignment:.leading,spacing:10) {
                Text("黑神话：悟空 性能测试工具").font(.headline)
                if let issue = model.benchmarkIssue {
                    HStack(alignment:.top,spacing:10) {
                        Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                        VStack(alignment:.leading,spacing:4) {
                            Text("上次测试没有成绩").font(.headline)
                            Text(issue.detail).fixedSize(horizontal:false,vertical:true)
                        }
                        Spacer(minLength:6)
                        VStack(alignment:.trailing,spacing:4) {
                            Text(issue.date.formatted(.dateTime.hour().minute()))
                            Text(verbatim:[issue.requested?.rawValue,issue.label].compactMap{$0}.joined(separator:" · "))
                                .monospacedDigit().fixedSize()
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(13).background(.orange.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                }
                if let score=model.benchmark {result(score)}
            }
        }
    }
    private func result(_ score:BenchmarkScore) -> some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:6) {
                Button {showHistory=true} label: {
                    HStack(spacing:5) {
                        Text(model.benchmarkRequest.map{"上次测试 · \($0.rawValue)"} ?? "上次测试").font(.headline)
                        Image(systemName:"chevron.right").font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.link)
                .help("查看最近 5 次测试，图形接口按启动时的记录显示")
                .accessibilityLabel("查看最近的测试成绩")
                .popover(isPresented:$showHistory) {BenchmarkHistoryView(runtime:model.runtime)}
                Text([score.stamp.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()),score.resolution,
                      score.generated.map{$0 ? "帧生成开":"帧生成关"}].compactMap{$0}.joined(separator:" · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength:0)
            ForEach(Array(zip(["平均 FPS","最低 FPS","最高 FPS"],[score.average,score.minimum,score.maximum])),id:\.0) { title,value in
                VStack(alignment:.trailing,spacing:3) {
                    Text(value,format:.number.precision(.fractionLength(0...1)))
                        .font(.system(size:19,weight:.semibold)).monospacedDigit()
                    Text(title).font(.caption).foregroundStyle(.secondary)
                }.frame(minWidth:57,alignment:.trailing).fixedSize()
            }
        }
        .padding(.horizontal,16).padding(.vertical,12).settingBox()
    }

}
