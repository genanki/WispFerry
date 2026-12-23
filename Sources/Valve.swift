// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
import Foundation
import CryptoKit
import Security

enum SteamError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let msg) = self { return msg }; return nil }
}

extension Data {
    var hexDigest: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

/// Deliberately narrow. Only the PE format and Valve certificates used by the
/// official bootstrap and current self-updater are accepted. No shell tools.
enum Valve {
    static let download = URL(string:"https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!
    static let setupDigest = "7d3654531c32d941b8cae81c4137fc542172bfa9635f169cb392f245a0a12bcb"
    private static let bootstrap = "12222b0908eb69581985f7e04aa6240e928fb08aa5a3ec36acae3440633c9eb1"
    private static let certificates = [
        "e98cca8343960798a47bdb3cdd319db4b9c6dbd8bc7574c13f6c09a925aec0e9",
        "5deda6f94aca5d9c8222251451631d54fb5f4892f6850e750b427f3aad0bbef8"
    ]
    private struct Invalid: Error {}
    static func setup(_ file: Data) throws {
        guard file.count < 16*1024*1024, file.hexDigest == setupDigest else {
            throw SteamError.message("Steam 安装包与已验证版本不同，已停止安装。请更新 \(Edition.name) 后再试。")
        }
    }
    static func client(_ file: Data) throws {
        guard file.count >= 1024, file.count <= 64*1024*1024 else { throw invalidClient }
        if file.hexDigest == bootstrap { return }
        do { try verify(file) } catch { throw invalidClient }
    }
    private static var invalidClient: SteamError {
        .message("无法验证 Valve 的 Steam 客户端。更新中请稍候，若仍失败，请更新 \(Edition.name) 或修复 Steam。")
    }

    // Definite-length DER only. Each child cursor is limited to its parent.
    private struct Cursor {
        let d: Data
        var offset: Int
        let end: Int
        init(_ d: Data) { self.d=d; offset=d.startIndex; end=d.endIndex }
        mutating func node(_ tag: UInt8) throws -> (full:Data, content:Data) {
            let begin=offset
            guard end-offset>=2, d[offset]==tag else { throw Invalid() }
            var n=Int(d[offset+1]); offset+=2
            if n>=128 {
                let width=n-128
                guard (1...4).contains(width), width<=end-offset, d[offset] != 0 else { throw Invalid() }
                n=0
                for _ in 0..<width { n=n*256+Int(d[offset]); offset+=1 }
                guard n>=128 else { throw Invalid() }
            }
            let start=offset
            guard n<=end-offset else { throw Invalid() }
            offset+=n
            return (d[begin..<offset],d[start..<offset])
        }
        mutating func inner(_ tag:UInt8 = 0x30) throws -> Cursor { try Cursor(node(tag).content) }
        mutating func expect(_ tag:UInt8, _ bytes:[UInt8]) throws {
            guard try node(tag).content.elementsEqual(bytes) else { throw Invalid() }
        }
    }

    private static func verify(_ file: Data) throws {
        let d = file.startIndex == 0 ? file : Data(file)
        func le(_ i:Int, _ count:Int=4) throws -> Int {
            guard i>=0, i<=d.count-count else { throw Invalid() }
            var n=0
            for j in 0..<count { n |= Int(d[i+j]) << (8*j) }
            return n
        }
        guard try le(0,2)==0x5a4d else { throw Invalid() }
        let pe=try le(60), op=pe+24, magic=try le(op,2), machine=try le(pe+4,2)
        guard try le(pe)==0x4550, (magic==0x20b && machine==0x8664) || (magic==0x10b && machine==0x14c) else { throw Invalid() }
        let certDir=op+(magic==0x20b ? 112:96)+32
        let sig=try le(certDir), size=try le(certDir+4)
        guard sig>certDir+8, sig+size==d.count, size>=64, size<=1024*1024,
              try le(sig)==size, try le(sig+4)==0x00020200 else { throw Invalid() }
        // Require the Steam client itself; a different Valve tool is not a launch target.
        let original = "OriginalFilename\0steam.exe\0".data(using:.utf16LittleEndian)!
        guard d[..<sig].range(of:original) != nil else { throw Invalid() }
        var hash=SHA256()
        hash.update(data:d[..<(op+64)])
        hash.update(data:d[(op+68)..<certDir])
        hash.update(data:d[(certDir+8)..<sig])
        let imageDigest=Data(hash.finalize())
        var raw=Cursor(d[(sig+8)...])
        var wrapper=try raw.inner()
        try wrapper.expect(6,[42,134,72,134,247,13,1,7,2])
        var envelope=try wrapper.inner(0xa0)
        var signed=try envelope.inner()
        _=try signed.node(2); _=try signed.node(0x31)
        var content=try signed.inner()
        let spc:[UInt8]=[43,6,1,4,1,130,55,2,1,4]
        try content.expect(6,spc)
        var embedded=try content.inner(0xa0)
        var indirect=try embedded.inner()
        let signedDigest=Data(SHA256.hash(data:indirect.d))
        _=try indirect.node(0x30)
        var digest=try indirect.inner()
        var algorithm=try digest.inner()
        let sha:[UInt8]=[96,134,72,1,101,3,4,2,1]
        try algorithm.expect(6,sha)
        guard try digest.node(4).content == imageDigest else { throw Invalid() }
        var certs=try signed.inner(0xa0)
        var key:SecKey?
        while certs.offset<certs.end {
            let der=try certs.node(0x30).full
            if certificates.contains(der.hexDigest), let cert=SecCertificateCreateWithData(nil,der as CFData) {
                key=SecCertificateCopyKey(cert)
            }
        }
        guard let key else {throw Invalid()}
        var infos=try signed.inner(0x31)
        var signer=try infos.inner()
        _=try signer.node(2); _=try signer.node(0x30)
        var alg=try signer.inner()
        try alg.expect(6,sha)
        let attrs=try signer.node(0xa0)
        var signedAttributes=Data(attrs.full)
        signedAttributes[0]=0x31
        var fields=Cursor(attrs.content), isContent=false, validDigest=false
        while fields.offset<fields.end {
            var attr=try fields.inner()
            let id=try attr.node(6).content
            var value=try attr.inner(0x31)
            if id.elementsEqual([42,134,72,134,247,13,1,9,3]) {
                try value.expect(6,spc); isContent=true
            }
            if id.elementsEqual([42,134,72,134,247,13,1,9,4]) {
                guard !validDigest, try value.node(4).content==signedDigest else {throw Invalid()}
                validDigest=true
            }
        }
        var rsa=try signer.inner()
        try rsa.expect(6,[42,134,72,134,247,13,1,1,1])
        let signature=try signer.node(4).content
        guard validDigest, isContent, SecKeyVerifySignature(key,.rsaSignatureMessagePKCS1v15SHA256,
                    signedAttributes as CFData,signature as CFData,nil) else {throw Invalid()}
    }
}
