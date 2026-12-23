// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import Darwin

/// Verify the selection and protect recognizable local saves before asking
/// the Windows client to show its own uninstall confirmation.
struct LocalUninstall: Sendable {
    let library:Library
    let game:Game
    let support:URL
    private let folder:URL
    private let manifest:URL
    private let identity:Identity
    private struct Identity:Equatable,Sendable {
        let device:dev_t
        let inode:ino_t
        init(_ path:URL) throws {
            var info=stat()
            guard lstat(path.path,&info)==0,info.st_uid==getuid(),
                  [S_IFDIR,S_IFREG].contains(info.st_mode & S_IFMT) else {throw Disk.unsafe}
            device=info.st_dev
            inode=info.st_ino
        }
    }
    init(library:Library,game:Game,support:URL) throws {
        self.library=library
        self.game=game
        self.support=support
        folder=library.common(game.folder)
        manifest=library.apps.appendingPathComponent("appmanifest_\(game.id).acf")
        guard Disk.directory(support),library.apps.path.hasPrefix(support.path+"/"),
              library.clearForSwitch(),try library.ownsDirectory(game),
              Disk.regularFile(manifest),Disk.directory(folder) else {throw Self.changed}
        identity=try Identity(folder)
    }
    private static let changed=SteamError.message("游戏仍在运行、正在更新或安装目录已变化。请确认 Steam 空闲后刷新游戏库。")
    private func validate() throws {
        guard Disk.directory(support),library.clearForSwitch(),try library.ownsDirectory(game),
              Disk.regularFile(manifest),try Identity(folder)==identity else {throw Self.changed}
    }

    // Keep recognized in-install saves outside the game folder, including
    // extensionless slot files inside a save directory. Never follow links.
    private func backupSaves() throws -> URL? {
        let dirs:Set<String>=["save","saves","savegame","savegames","savedata","save_data","saved games",
                              "user data","userdata","user_data","profiles","profile","players","playerdata"]
        let suffixes:Set<String>=["sav","save","savegame","saves","srm","sl2","ess","fos","rpgsave","rvdata2","rmmzsave"]
        let keys:[URLResourceKey]=[.isSymbolicLinkKey,.isRegularFileKey,.isDirectoryKey]
        var failed=false
        guard let tree=Disk.fm.enumerator(at:folder,includingPropertiesForKeys:keys,options:[],
                                          errorHandler:{_,_ in failed=true;return false}) else {throw Disk.unsafe}
        var backup:URL?
        let prefix=folder.path+"/"
        for case let file as URL in tree {
            guard file.path.hasPrefix(prefix) else {throw Disk.unsafe}
            let info=try file.resourceValues(forKeys:Set(keys))
            if info.isSymbolicLink==true {tree.skipDescendants();continue}
            guard info.isRegularFile==true else {continue}
            let relative=String(file.path.dropFirst(prefix.count))
            guard suffixes.contains(file.pathExtension.lowercased()) ||
                    relative.split(separator:"/").dropLast().contains(where:{dirs.contains($0.lowercased())}) else {continue}
            guard Disk.regularFile(file) else {throw Disk.unsafe}
            let destination:URL
            if let backup {destination=backup}
            else {
                let parent=support.appendingPathComponent("Backups")
                try Disk.make(parent,under:support)
                destination=parent.appendingPathComponent("Steam-\(game.id)-\(UUID().uuidString)")
                guard mkdir(destination.path,0o700)==0 else {throw Disk.unsafe}
                backup=destination
            }
            let copy=destination.appendingPathComponent(relative)
            let parent=copy.deletingLastPathComponent()
            if parent.path != destination.path {try Disk.make(parent,under:destination)}
            try Disk.fm.copyItem(at:file,to:copy)
            guard Disk.regularFile(copy),Disk.fm.contentsEqual(atPath:file.path,andPath:copy.path) else {
                throw SteamError.message("无法核对存档备份，已取消卸载。")
            }
        }
        guard !failed else {throw SteamError.message("无法完整读取游戏目录，已取消卸载。")}
        return backup
    }

    // Sending a URI is not a successful uninstall. Only Steam can remove
    // files, run publisher hooks and update its own manifest after confirmation.
    func request(via send:([String]) throws -> Void) throws -> URL? {
        try validate()
        let backup=try backupSaves()
        try validate()
        try send([Runtime.steamPath,"steam://uninstall/\(game.id)"])
        return backup
    }
}

extension Runtime {
    func uninstall(_ game:Game) async throws -> URL? {
        guard x64==nil,root==sharedRoot else {throw Disk.unsafe}
        let fd=try lock()
        defer {close(fd)}
        try verify()
        let removal=try LocalUninstall(library:library,game:game,support:sharedRoot.deletingLastPathComponent())
        let active=try activeSession()
        let ids=try steamWindows.inspect()
        let waiting=SteamError.message("Windows Steam 正在切换或启动。请稍后再试。")
        if active != nil {
            guard ids.canRestore(ids) else {throw waiting}
        } else {
            guard !ids.running else {throw waiting}
        }
        guard try GameWindows(library:library).inspect(library.scan()).isEmpty else {
            throw SteamError.message("请先退出正在运行的游戏。")
        }
        if active != nil {await presentLibrary(ids)}
        return try removal.request { args in
            try requireSwitchIdle()
            if let active {
                guard try activeSession()?.matches(active)==true else {throw waiting}
                try active.send(args,restoring:ids)
            } else {
                // Reuse the current prefix and its display configuration.
                guard try activeSession()==nil,try !steamWindows.inspect().running else {throw waiting}
                try send(args)
            }
        }
    }
}
