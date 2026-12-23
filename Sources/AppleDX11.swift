// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import CryptoKit
import Darwin
import Foundation
import Security

/// The community build does not provide this optional runtime.
enum AppleRuntimeStatus: Equatable, Sendable {
    case unavailable, missing, mounted, imported, embedded, invalid
}

// Even a copied component, a stale prefix or a direct launch request must
// never enable the private evaluation runtime in this product.
extension Runtime {
    var hasApple11:Bool {false}
    func appleRuntimeStatus() -> AppleRuntimeStatus {.unavailable}
    func importAppleRuntime() throws {throw Disk.unsafe}
    func verifyApple11() throws {throw Disk.unsafe}
    func prepareApple11Alias() throws {throw Disk.unsafe}
    func configureApple11(_ p:Process, steam:Bool, args:[String]) throws {throw Disk.unsafe}
}

/// Serialized by the same lock as the shared Steam client. The receipt is
/// evidence of a submitted Apple launch, never a source of command arguments.
struct DX11History: Sendable {
    private let file:URL
    private var entries:[String:Apple11Trial]
    private static let limit=256
    init(_ host:Runtime) throws {
        file=host.sharedRoot.appendingPathComponent("dx11-trials-v1.json")
        entries=[:]
        if Disk.exists(file) {
            entries=try JSONDecoder().decode([String:Apple11Trial].self,from:Disk.read(file,max:512*1024))
            guard entries.count<=Self.limit,entries.allSatisfy({key,value in
                key==String(value.id) && value.id>0 && value.path.utf16.count<260
            }) else {throw Disk.unsafe}
        }
    }

    private mutating func commit(_ updated:[String:Apple11Trial]) throws {
        guard updated != entries else {return}
        do {try Disk.replace(JSONEncoder().encode(updated),file)}
        catch {throw SteamError.message("无法更新游戏启动记录，请检查 \(Edition.name) 数据目录和可用空间。")}
        entries=updated
    }

    // Resolve outstanding attempts once, before another engine can launch
    // the same image. An unmatched receipt must never pick up a later DXMT run.
    mutating func finish(in library:Library,clientClosed:Bool) throws {
        let pending=entries.values.filter(\.pending)
        guard !pending.isEmpty else {return}
        let history=BenchmarkProcessLog.read(library.steam).exits
        var updated=entries
        for receipt in pending {
            let next=library.game(receipt.id).flatMap {
                Apple11Trial.evaluated($0,path:receipt.path,previous:receipt,history:history)
            }
            // Asking to switch or cancelling that prompt does not end the
            // current session. Retire unmatched submissions only once idle.
            if !clientClosed && next?.pending==true {continue}
            updated[String(receipt.id)]=next?.consumingPending()
        }
        try commit(updated)
    }

    func previous(_ game:Game,path:String) -> Apple11Trial? {
        Apple11Trial.evaluated(game,path:path,previous:entries[String(game.id)],history:GameExits())?.consumingPending()
    }

    mutating func record(_ game:Game,path:String,since:Date) throws {
        let trial=Apple11Trial.started(game,path:path,previous:previous(game,path:path),now:since)
        var updated=entries
        updated[String(game.id)]=trial
        if updated.count>Self.limit,let oldest=updated.filter({$0.key != String(game.id)}).min(by:{$0.value.since<$1.value.since}) {
            updated[oldest.key]=nil
        }
        try commit(updated)
    }
}

extension Runtime {
    enum DX11Route: Equatable, Sendable {
        case regular, apple, recovered
    }

    var applePlayerPath:String? {
        let common = #"C:\Program Files (x86)\Steam\steamapps\common\"#
        guard let path=x64?.apple11Executable,path.hasPrefix(common) else {return nil}
        return path.dropFirst(common.count).lowercased()
    }

    // The regular host retains its existing selection for unknown APIs,
    // explicit options, wrappers, mixed renderers and separate sessions.
    // Never try another API in response to a memory or launch error.
    func chooseDX11(_ id:UInt32,options:[UInt32:GameOptions],standard:Bool,
                    history:DX11History?) -> (host:Runtime,route:DX11Route) {
        let normal=system(for:id,options:options)
        return (normal,.regular)
    }
}
