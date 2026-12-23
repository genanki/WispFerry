// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import SwiftUI
import AppKit
import Darwin

private enum MacEnvironment {
    static let hardware: String = {
        let system = ProcessInfo.processInfo
        let os = system.operatingSystemVersion
        let version = "\(os.majorVersion).\(os.minorVersion)" + (os.patchVersion == 0 ? "" : ".\(os.patchVersion)")
        var name = [CChar](repeating:0,count:256)
        var size = name.count
        let found = sysctlbyname("machdep.cpu.brand_string",&name,&size,nil,0) == 0
        let chip = found ? String(decoding:name.prefix{$0 != 0}.map{UInt8(bitPattern:$0)},as:UTF8.self) : "Apple 芯片"
        return "\(chip)  ·  \(system.physicalMemory >> 30) GiB  ·  macOS \(version)"
    }()
    static var rosetta: Bool {
        Disk.exists(URL(fileURLWithPath:"/Library/Apple/usr/libexec/oah/libRosettaRuntime"))
    }
}

struct SetupView: View {
    @ObservedObject var model: LibraryModel
    @State private var pressure = GameMemory.pressure()
    private var memoryLabel:String {
        switch pressure {
        case 2: return "内存压力较高"
        case 4: return "内存压力过高，建议稍后安装"
        default: return "暂时无法读取内存压力"
        }
    }

    var body: some View {
        VStack(spacing:24) {
            VStack(spacing:10) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:86,height:86)
                    .accessibilityHidden(true)
                Text("欢迎使用 " + Edition.name).font(.system(size:27,weight:.bold))
                Text(model.engineReady ? "Windows 运行环境已就绪" : (model.engineError == nil ? "正在准备 Windows 运行环境" : "运行环境安装未完成"))
                    .foregroundStyle(.secondary)
            }
            if pressure != 1 {
                Label(memoryLabel,systemImage:"exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
            VStack(spacing:12) {
                if model.engineReady {
                    Button {model.run(.install)} label:{
                        Label("安装并打开 Windows Steam",systemImage:"arrow.down.circle")
                            .font(.system(size:14,weight:.semibold)).padding(.horizontal,12)
                    }.buttonStyle(.borderedProminent).controlSize(.extraLarge)
                    Text("从 Valve 官网下载并校验安装包。游戏需在 Steam 中登录后安装。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("试运行 Windows 扫雷"){model.playDemo()}
                        .controlSize(.large).help("测试 32 位 Windows 程序，无需 Steam 账号")
                } else if let failure = model.engineError {
                    Label(failure,systemImage:"exclamationmark.triangle")
                        .frame(maxWidth:510).foregroundStyle(.orange)
                    Button("重新检查并安装"){Task {await model.prepareRuntime()}}
                        .buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    ProgressView().controlSize(.large)
                    Text(model.setupStatus)
                    Text("首次下载约 126 MiB，安装时建议预留 3 GB。完成后可离线试运行扫雷。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Link("Mach9 0.4.0 · 运行时来源", destination:URL(string:"https://github.com/athei/mach9/releases/tag/v0.4.0")!)
                    .font(.caption)
            }
        }
        .padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
        .overlay(alignment:.bottom) {
            Text(verbatim:MacEnvironment.hardware).font(.caption)
                .foregroundStyle(.secondary).padding(.bottom,20)
        }
        .task {
            while !Task.isCancelled {
                pressure=GameMemory.pressure()
                do {try await Task.sleep(for:.seconds(4))} catch {break}
            }
        }
    }
}
