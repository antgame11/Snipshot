// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import Foundation

/// The services that sign in with OAuth 2.
public enum OAuthProvider: String, CaseIterable {
    case imgur, dropbox, googleDrive, oneDrive, box

    public var title: String {
        switch self {
        case .imgur: return "Imgur"
        case .dropbox: return "Dropbox"
        case .googleDrive: return "Google Drive"
        case .oneDrive: return "OneDrive"
        case .box: return "Box"
        }
    }

    /// Imgur and Dropbox show a code to paste; the others send it back to a local address.
    public var usesLocalRedirect: Bool { self == .googleDrive || self == .oneDrive || self == .box }

    public var account: WritableKeyPath<UploadersConfig, OAuthAccount> {
        switch self {
        case .imgur: return \.imgur
        case .dropbox: return \.dropbox
        case .googleDrive: return \.googleDrive
        case .oneDrive: return \.oneDrive
        case .box: return \.box
        }
    }

    private var tokenURL: String {
        switch self {
        case .imgur: return "https://api.imgur.com/oauth2/token"
        case .dropbox: return "https://api.dropboxapi.com/oauth2/token"
        case .googleDrive: return "https://oauth2.googleapis.com/token"
        case .oneDrive: return "https://login.microsoftonline.com/common/oauth2/v2.0/token"
        case .box: return "https://www.box.com/api/oauth2/token"
        }
    }

    public func authorizationURL(clientID: String, redirect: String?, state: String, challenge: String?) -> String {
        var query = [("client_id", clientID), ("response_type", self == .imgur ? "pin" : "code")]
        let base: String
        switch self {
        case .imgur:
            base = "https://api.imgur.com/oauth2/authorize"
        case .dropbox:
            base = "https://www.dropbox.com/oauth2/authorize"
            query.append(("token_access_type", "offline"))
        case .googleDrive:
            base = "https://accounts.google.com/o/oauth2/v2/auth"
            query += [("scope", "https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/userinfo.profile"),
                      ("access_type", "offline"), ("prompt", "consent")]
        case .oneDrive:
            base = "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"
            query.append(("scope", "offline_access files.readwrite"))
        case .box:
            base = "https://www.box.com/api/oauth2/authorize"
        }
        if let redirect {
            query += [("redirect_uri", redirect), ("state", state)]
        }
        if let challenge, usesLocalRedirect, self != .box {
            query += [("code_challenge", challenge), ("code_challenge_method", "S256")]
        }
        return URLText.query(base, query)
    }

    private func token(_ fields: [(String, String)], account: OAuthAccount, client: HTTPClient, now: Date) async throws -> OAuthAccount {
        var all = [("client_id", account.clientID)]
        if !account.clientSecret.isEmpty { all.append(("client_secret", account.clientSecret)) }
        all += fields
        let response = try await client.send("POST", tokenURL, body: .form(all)).requireSuccess()
        let json = try response.json()
        guard let access = json["access_token"].string, !access.isEmpty else {
            throw response.failure("\(title) did not return an access token.")
        }
        var result = account
        result.accessToken = access
        if let refresh = json["refresh_token"].string { result.refreshToken = refresh }
        result.expires = json["expires_in"].int.map { now.timeIntervalSince1970 + Double($0) } ?? 0
        return result
    }

    public func exchange(code: String, redirect: String?, verifier: String?, account: OAuthAccount, client: HTTPClient,
                         now: Date = Date()) async throws -> OAuthAccount {
        var fields: [(String, String)]
        if self == .imgur {
            fields = [("grant_type", "pin"), ("pin", code)]
        } else {
            fields = [("grant_type", "authorization_code"), ("code", code)]
        }
        if let redirect { fields.append(("redirect_uri", redirect)) }
        if let verifier, usesLocalRedirect, self != .box { fields.append(("code_verifier", verifier)) }
        return try await token(fields, account: account, client: client, now: now)
    }

    /// Returns the account with a usable access token, refreshing it when it is about to expire.
    public func refreshed(_ account: OAuthAccount, client: HTTPClient, now: Date = Date()) async throws -> OAuthAccount {
        guard account.isConnected else {
            throw UploadError("\(title) is not connected. Sign in under Destination settings.")
        }
        if account.expires == 0 || account.expires - 60 > now.timeIntervalSince1970 { return account }
        guard !account.refreshToken.isEmpty else {
            throw UploadError("The \(title) sign in has expired. Connect again under Destination settings.")
        }
        return try await token([("grant_type", "refresh_token"), ("refresh_token", account.refreshToken)],
                               account: account, client: client, now: now)
    }
}
