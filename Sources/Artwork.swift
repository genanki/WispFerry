// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import ImageIO
import CoreGraphics
import Darwin

// Steam's icon filenames are opaque. Match the current AppID's "clienticon"
// entry in the local cache, never the order of .ico files or the game title.
// This reader only understands the observed v42 shards. Older/unknown formats
// still get the game's own librarycache icon, without fetching anything.
enum SteamIconIndex {
    static func entries(in data: Data, wanted: Set<UInt32>) -> [UInt32:String] {
        guard !wanted.isEmpty, data.count >= 44 else { return [:] }
        func word(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset:offset,as:UInt32.self)) }
        }
        guard word(0) == 0x0756442a, word(4) == 1 else { return [:] }
        let count = Int(word(16)), table = Int(word(20)), keys = Int(word(24))
        let keyBytes = Int(word(28)), records = Int(word(32))
        let keyStart = 44 + table, start = keyStart + keyBytes
        guard count > 0, count <= 8192, table == count * 80,
              keys > 0, keys <= 65536, keyBytes >= keys,
              start + records == data.count else { return [:] }
        var ranges: [UInt32:Range<Int>] = [:]
        for n in 0..<count {
            let pos = 44 + 80*n, id = word(pos)
            guard wanted.contains(id) else { continue }
            let base = start + Int(word(pos+4)), size = Int(word(pos+8))
            guard size >= 80, base+size <= data.count, word(base+30) == id else { continue }
            ranges[id] = (base+34)..<(base+size)
        }
        guard !ranges.isEmpty else { return [:] }
        let names = data[(data.startIndex+keyStart)..<(data.startIndex+start)]
            .split(separator:0,maxSplits:keys,omittingEmptySubsequences:false)
        guard let key = names.firstIndex(where:{$0.elementsEqual("clienticon".utf8)}), key < keys else {return [:]}
        var marker = Data([1])
        withUnsafeBytes(of:UInt32(key).littleEndian) {marker.append(contentsOf:$0)}
        var result = [UInt32:String]()
        for (id,range) in ranges {
            let bounds = (data.startIndex+range.lowerBound)..<(data.startIndex+range.upperBound)
            guard let match = data.range(of:marker,in:bounds), match.upperBound+40 < bounds.upperBound,
                  data[match.upperBound+40] == 0 else { continue }
            let name = data[match.upperBound..<(match.upperBound+40)]
            if isIconName(name) {result[id] = String(decoding:name,as:UTF8.self)}
        }
        return result
    }

    static func isIconName<C: Collection>(_ name:C) -> Bool where C.Element == UInt8 {
        name.count == 40 && name.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func read(steam:URL, wanted:Set<UInt32>) -> [UInt32:String] {
        let folder = steam.appendingPathComponent("appcache/appinfo")
        guard !wanted.isEmpty, Disk.directory(folder) else {return [:]}
        var result = [UInt32:String]()
        var remaining = 64 * 1024 * 1024
        for shard in 0..<256 {
            if Task.isCancelled || result.count == wanted.count || remaining <= 0 {break}
            let file = folder.appendingPathComponent(String(format:"appinfo_%02x.vdf",shard))
            guard let data = try? Disk.read(file,max:min(remaining,8*1024*1024)) else {continue}
            remaining -= data.count
            result.merge(entries(in:data,wanted:wanted)) {first,_ in first}
        }
        return result
    }
}

enum ArtworkKind: String, Sendable {
    case icon, steam, hero, logo, header
    var maxSize: Int {
        switch self {
        case .steam: return 96
        case .icon: return 256
        case .hero: return 2048
        case .logo: return 720
        case .header: return 800
        }
    }
}

// All file IO and decoding run outside the UI actor. Keep decoded thumbnails
// in memory only. An app update or a new manifest can populate missing artwork.
actor SteamArtwork {
    let steam: URL
    private let cache = NSCache<NSString,CGImage>()
    private var clients = [UInt32:String]()
    private var ids = Set<UInt32>()
    private var missing = Set<String>()
    private var watched = [URL:UInt64]()

    init(steam:URL) {
        self.steam = steam
        cache.totalCostLimit = 48*1024*1024
    }

    func prepare(_ installed:Set<UInt32>, reload:Bool = false) {
        guard ids != installed || reload else {return}
        ids = installed
        clients = SteamIconIndex.read(steam:steam,wanted:installed)
        missing.removeAll()
        watched.removeAll()
        cache.removeAllObjects()
    }

    // Steam can finish the manifest before it writes its icons. Watch the
    // relevant directories only while the best available image is missing.
    private func stamp(_ url:URL) -> UInt64 {
        var s=stat()
        guard lstat(url.path,&s)==0, s.st_mode & S_IFMT == S_IFDIR else {return 0}
        return UInt64(truncatingIfNeeded:s.st_mtimespec.tv_sec) &* 1_000_000_000
            &+ UInt64(truncatingIfNeeded:s.st_mtimespec.tv_nsec)
    }
    private func watch(_ url:URL) {
        if watched[url] == nil {watched[url]=stamp(url)}
    }
    func artworkArrived() -> Bool {
        watched.contains {stamp($0.key) != $0.value}
    }

    func image(_ kind:ArtworkKind, for id:UInt32) -> CGImage? {
        let key = String(id)+"/"+kind.rawValue
        if let image = cache.object(forKey:key as NSString) {return image}
        guard !missing.contains(key), !Task.isCancelled else {return nil}
        let sources=candidates(kind,for:id)
        for file in sources {
            if Task.isCancelled {return nil}
            guard let image = Self.decode(file,maxSize:kind.maxSize) else {continue}
            if kind == .icon && file.pathExtension != "ico" {
                watch(steam.appendingPathComponent("steam/games"))
                watch(steam.appendingPathComponent("appcache/librarycache/\(id)"))
            }
            cache.setObject(image,forKey:key as NSString,cost:image.bytesPerRow*image.height)
            return image
        }
        if kind == .steam {
            watch(steam.appendingPathComponent("public"))
        } else {
            watch(steam.appendingPathComponent("appcache/librarycache/\(id)"))
            if kind == .icon { watch(steam.appendingPathComponent("steam/games")) }
        }
        missing.insert(key)
        return nil
    }

    private func candidates(_ kind:ArtworkKind,for id:UInt32) -> [URL] {
        if kind == .steam {return ["public/steam_tray.ico","public/steam_tray_posix.png"].map{steam.appendingPathComponent($0)}}
        let base = steam.appendingPathComponent("appcache/librarycache"), folder = base.appendingPathComponent(String(id))
        let names = Disk.directory(folder) ? ((try? Disk.fm.contentsOfDirectory(atPath:folder.path)) ?? []).sorted() : []
        var result = [URL]()
        if kind == .icon {
            if let client = clients[id] {
                result.append(steam.appendingPathComponent("steam/games/\(client).ico"))
            }
            for name in names.prefix(96) {
                let file = folder.appendingPathComponent(name)
                if ["jpg","jpeg","png"].contains(file.pathExtension.lowercased()),
                   SteamIconIndex.isIconName(file.deletingPathExtension().lastPathComponent.utf8) {
                    result.append(file)
                }
            }
        }
        let stems:[String]
        switch kind {
        case .steam: return result
        case .icon: stems = ["icon","library_600x900","library_header"]
        case .hero: stems = ["library_hero"]
        case .logo: stems = ["logo"]
        case .header: stems = ["library_header","header"]
        }
        for stem in stems {
            for variant in ["_schinese","","_english","_tchinese"] {
                let prefix = stem+variant
                for ext in ["jpg","png","webp","jpeg"] {
                    let name = prefix+"."+ext
                    if names.contains(name) {result.append(folder.appendingPathComponent(name))}
                    if variant.isEmpty && !names.contains(name) {
                        let legacy = base.appendingPathComponent("\(id)_\(name)")
                        if Disk.exists(legacy) {result.append(legacy)}
                    }
                }
            }
        }
        return result
    }

    static func decode(_ file:URL, maxSize:Int) -> CGImage? {
        guard let bytes = try? Disk.read(file,max:12*1024*1024),
              let source = CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              let type = CGImageSourceGetType(source) as? String,
              ["com.microsoft.ico","public.png","public.jpeg","org.webmproject.webp"].contains(type) else {return nil}
        let count = CGImageSourceGetCount(source)
        guard (1...32).contains(count) else {return nil}
        var index = 0, largest = 0
        for i in 0..<count {
            guard let info = CGImageSourceCopyPropertiesAtIndex(source,i,nil) as? [CFString:Any],
                  let w = info[kCGImagePropertyPixelWidth] as? Int,
                  let h = info[kCGImagePropertyPixelHeight] as? Int,
                  (1...8192).contains(w), (1...8192).contains(h), w*h <= 32_000_000 else {continue}
            if w*h > largest {largest=w*h; index=i}
        }
        guard largest > 0 else {return nil}
        let options:[CFString:Any] = [kCGImageSourceThumbnailMaxPixelSize:maxSize,
            kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceShouldCacheImmediately:true]
        return CGImageSourceCreateThumbnailAtIndex(source,index,options as CFDictionary)
    }
}
