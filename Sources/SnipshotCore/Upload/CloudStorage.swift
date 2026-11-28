// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Amazon S3, Azure Storage and Backblaze B2, with their request signing.

import CryptoKit
import Foundation

private func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    bytes.map { String(format: "%02x", $0) }.joined()
}

public enum AWSSignature {
    private static func hmac(_ key: Data, _ message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key)))
    }

    /// The `Authorization` header of AWS Signature Version 4. `headers` must include Host.
    public static func authorization(method: String, canonicalURI: String, query: String, headers: [String: String],
                                     payloadHash: String, accessKey: String, secretKey: String, region: String,
                                     service: String = "s3", timeStamp: String) -> String {
        let day = String(timeStamp.prefix(8))
        let sorted = headers.map { ($0.key.lowercased(), $0.value.trimmingCharacters(in: .whitespaces)) }.sorted { $0.0 < $1.0 }
        let canonicalHeaders = sorted.map { "\($0.0):\($0.1)\n" }.joined()
        let signedHeaders = sorted.map(\.0).joined(separator: ";")
        let canonical = [method, canonicalURI, query, canonicalHeaders, signedHeaders, payloadHash].joined(separator: "\n")
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        let toSign = ["AWS4-HMAC-SHA256", timeStamp, scope, hex(SHA256.hash(data: Data(canonical.utf8)))].joined(separator: "\n")
        var key = hmac(Data("AWS4\(secretKey)".utf8), day)
        for part in [region, service, "aws4_request"] { key = hmac(key, part) }
        return "AWS4-HMAC-SHA256 Credential=\(accessKey)/\(scope),SignedHeaders=\(signedHeaders),Signature=\(hex(hmac(key, toSign)))"
    }

    /// The region named in an Amazon endpoint, or us-east-1.
    public static func region(endpoint: String) -> String {
        var host = endpoint.components(separatedBy: "://").last ?? endpoint
        while host.hasSuffix("/") { host.removeLast() }
        guard let range = host.range(of: ".amazonaws.com") else { return "us-east-1" }
        var service = String(host[..<range.lowerBound])
        if service.hasPrefix("s3-") { service = "s3." + service.dropFirst(3) }
        guard let dot = service.lastIndex(of: ".") else { return "us-east-1" }
        return String(service[service.index(after: dot)...])
    }
}

extension UploadService {
    private static func folder(_ pattern: String) -> String {
        var parser = NameParser(.filePath)
        return parser.parse(pattern.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    func amazonS3(_ payload: Payload, now: Date = Date()) async throws -> UploadResult {
        if config.s3AccessKey.isEmpty || config.s3SecretKey.isEmpty || config.s3Bucket.isEmpty || config.s3Endpoint.isEmpty {
            throw UploadError("Amazon S3 needs an access key, secret key, endpoint and bucket. Set them under Destination settings.")
        }
        let key = URLText.combine(Self.folder(config.s3ObjectPrefix), payload.fileName)
        let scheme = config.s3Endpoint.lowercased().hasPrefix("http://") ? "http://" : "https://"
        var endpoint = config.s3Endpoint.components(separatedBy: "://").last ?? config.s3Endpoint
        while endpoint.hasSuffix("/") { endpoint.removeLast() }
        let pathStyle = config.s3UsePathStyle || config.s3Bucket.contains(".")
        let host = pathStyle ? endpoint : "\(config.s3Bucket).\(endpoint)"
        let canonicalURI = "/" + URLText.encodePath(pathStyle ? URLText.combine(config.s3Bucket, key) : key)
        let payloadHash = config.s3SignedPayload ? hex(SHA256.hash(data: payload.data)) : "UNSIGNED-PAYLOAD"

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let timeStamp = formatter.string(from: now)

        var headers = ["Host": host, "Content-Type": payload.mimeType, "x-amz-date": timeStamp,
                       "x-amz-content-sha256": payloadHash, "x-amz-storage-class": config.s3StorageClass]
        if config.s3PublicACL { headers["x-amz-acl"] = "public-read" }
        headers["Authorization"] = AWSSignature.authorization(
            method: "PUT", canonicalURI: canonicalURI, query: "", headers: headers, payloadHash: payloadHash,
            accessKey: config.s3AccessKey, secretKey: config.s3SecretKey,
            region: config.s3Region.isEmpty ? AWSSignature.region(endpoint: config.s3Endpoint) : config.s3Region, timeStamp: timeStamp)
        // The URL session sets Host itself.
        headers.removeValue(forKey: "Host")
        try await client.send("PUT", scheme + host + canonicalURI, headers: headers,
                              body: .raw(payload.data, contentType: payload.mimeType)).requireSuccess()

        var base: String
        if config.s3UseCustomDomain && !config.s3CustomDomain.isEmpty {
            base = try SyntaxParser().parse(config.s3CustomDomain)
        } else {
            base = URLText.combine(config.s3Endpoint, config.s3Bucket)
        }
        return UploadResult(url: URLText.combine(URLText.fixPrefix(base), URLText.encodePath(key)))
    }

    func azure(_ payload: Payload, now: Date = Date()) async throws -> UploadResult {
        let account = config.azureAccount, container = config.azureContainer
        guard !account.isEmpty, !container.isEmpty, let secret = Data(base64Encoded: config.azureKey), !secret.isEmpty else {
            throw UploadError("Azure Storage needs an account name, a base64 access key and a container.")
        }
        var path = payload.fileName
        if !config.azureUploadPath.isEmpty { path = URLText.combine(Self.folder(config.azureUploadPath), path) }
        let encoded = URLText.encodePath(path)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let date = formatter.string(from: now)
        let version = "2016-05-31"

        var headers = ["x-ms-date": date, "x-ms-version": version, "x-ms-blob-type": "BlockBlob"]
        var canonicalHeaders = "x-ms-blob-type:BlockBlob\nx-ms-date:\(date)\nx-ms-version:\(version)\n"
        if !config.azureCacheControl.isEmpty {
            headers["x-ms-blob-cache-control"] = config.azureCacheControl
            canonicalHeaders = "x-ms-blob-cache-control:\(config.azureCacheControl)\n" + canonicalHeaders
        }
        // An empty body has an empty length line in Azure's signature.
        let length = payload.data.isEmpty ? "" : String(payload.data.count)
        let toSign = "PUT\n\n\n\(length)\n\n\(payload.mimeType)\n\n\n\n\n\n\n" + canonicalHeaders + "/\(account)/\(container)/\(encoded)"
        let signature = Data(HMAC<SHA256>.authenticationCode(for: Data(toSign.utf8), using: SymmetricKey(data: secret))).base64EncodedString()
        headers["Authorization"] = "SharedKey \(account):\(signature)"

        let storage = "https://\(account).\(config.azureEnvironment)"
        try await client.send("PUT", "\(storage)/\(container)/\(encoded)", headers: headers,
                              body: .raw(payload.data, contentType: payload.mimeType)).requireSuccess()
        if !config.azureCustomDomain.isEmpty {
            return UploadResult(url: URLText.fixPrefix(URLText.combine(config.azureCustomDomain, encoded)))
        }
        return UploadResult(url: container == "$root" ? "\(storage)/\(encoded)" : "\(storage)/\(container)/\(encoded)")
    }

    func backblaze(_ payload: Payload) async throws -> UploadResult {
        if config.b2KeyID.isEmpty || config.b2Key.isEmpty || config.b2Bucket.isEmpty {
            throw UploadError("Backblaze B2 needs a key ID, application key and bucket. Set them under Destination settings.")
        }
        let destination = URLText.combine(Self.folder(config.b2UploadPath), payload.fileName)
        let authorized = try await client.send("GET", "https://api.backblazeb2.com/b2api/v1/b2_authorize_account",
                                               headers: ["Authorization": HTTPClient.basicAuth(config.b2KeyID, config.b2Key)])
            .requireSuccess().json()
        guard let api = authorized["apiUrl"].string, let download = authorized["downloadUrl"].string,
              let token = authorized["authorizationToken"].string else {
            throw UploadError("Backblaze B2 did not authorize the key.")
        }
        var bucketID = authorized["allowed"]["bucketId"].string
        if bucketID == nil {
            let list = try await client.send("POST", api + "/b2api/v1/b2_list_buckets", headers: ["Authorization": token],
                                             body: .json(["accountId": authorized["accountId"].string ?? "",
                                                          "bucketName": config.b2Bucket])).requireSuccess().json()
            bucketID = list["buckets"].array.first { $0["bucketName"].string == config.b2Bucket }?["bucketId"].string
        }
        guard let bucketID else { throw UploadError("Backblaze B2 could not find the bucket \(config.b2Bucket).") }
        let sha1 = hex(Insecure.SHA1.hash(data: payload.data))

        var last: Error = UploadError("The Backblaze B2 upload failed.")
        // Upload addresses stop working now and then, so a new one is asked for after a failure.
        for attempt in 0..<5 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(200 << attempt)) }
            let target = try await client.send("POST", api + "/b2api/v1/b2_get_upload_url", headers: ["Authorization": token],
                                               body: .json(["bucketId": bucketID])).requireSuccess().json()
            guard let url = target["uploadUrl"].string, let uploadToken = target["authorizationToken"].string else {
                throw UploadError("Backblaze B2 gave no upload address.")
            }
            let response = try await client.send("POST", url, headers: [
                "Authorization": uploadToken, "X-Bz-File-Name": URLText.encodePath(destination), "X-Bz-Content-Sha1": sha1,
                "X-Bz-Info-src_last_modified_millis": String(Int(Date().timeIntervalSince1970 * 1000))
            ], body: .raw(payload.data, contentType: payload.mimeType))
            if response.isSuccess {
                let name = URLText.encodePath(try response.json()["fileName"].string ?? destination)
                let address = config.b2UseCustomURL
                    ? URLText.fixPrefix(URLText.combine(config.b2CustomURL, name))
                    : URLText.combine(download, "file", URLText.encode(config.b2Bucket), name)
                return UploadResult(url: address)
            }
            last = response.failure("The Backblaze B2 upload failed.")
            if ![401, 408, 429].contains(response.status) && response.status < 500 { break }
        }
        throw last
    }
}
