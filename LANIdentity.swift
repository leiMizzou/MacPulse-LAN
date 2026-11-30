import Foundation
import Security
import CryptoKit

struct LANIdentity {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/M5PulseFloat/LAN")
    let identity: SecIdentity
    let id: String

    static func fingerprint(_ cert: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(cert) as Data).map {String(format:"%02x",$0)}.joined()
    }
    private struct Material: Codable {let key, certificate:Data}
    static func load(in folder:URL = Self.folder) throws -> Self {
        let fm=FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let file=folder.appendingPathComponent("identity.plist")
        if !fm.fileExists(atPath:file.path) {
            let stage=folder.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            defer {try? fm.removeItem(at:stage)}
            let privateKey=P256.Signing.PrivateKey(), pem=stage.appendingPathComponent("key.pem")
            try Data(privateKey.pemRepresentation.utf8).write(to:pem)
            let certURL=stage.appendingPathComponent("cert.der")
            guard outputOf("/usr/bin/openssl",["req","-new","-x509","-sha256","-key",pem.path,"-subj","/CN=MacPulse LAN","-days","3650","-outform","DER","-out",certURL.path]) != nil else {throw PulseError.refused("无法生成本机的局域网证书")}
            let material=Material(key:privateKey.x963Representation,certificate:try Data(contentsOf:certURL))
            let ready=stage.appendingPathComponent("identity")
            try PropertyListEncoder().encode(material).write(to:ready)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:ready.path)
            if link(ready.path,file.path) != 0 && errno != EEXIST {throw POSIXError(.EIO)}
        }
        let m=try PropertyListDecoder().decode(Material.self,from:Data(contentsOf:file))
        let attrs=[kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom,kSecAttrKeyClass:kSecAttrKeyClassPrivate] as CFDictionary
        guard let key=SecKeyCreateWithData(m.key as CFData,attrs,nil),let cert=SecCertificateCreateWithData(nil,m.certificate as CFData),
              let identity=SecIdentityCreate(nil,cert,key) else {throw PulseError.refused("无法读取本机的局域网证书")}
        return Self(identity:identity,id:fingerprint(cert))
    }
}
