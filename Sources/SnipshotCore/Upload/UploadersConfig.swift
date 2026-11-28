// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The account settings of ShareX.UploadersLib/UploadersConfig.cs for the ported services.

import Foundation

public enum FTPProtocol: String, Titled {
    case ftp, ftps, sftp
    public var title: String { self == .ftp ? "FTP" : self == .ftps ? "FTPS (FTP over SSL)" : "SFTP (SSH FTP)" }
}

public enum BrowserProtocol: String, Titled {
    case http, https, ftp, ftps, file, sftp
    public var title: String { rawValue + "://" }
}

public struct FTPAccount: Codable, Equatable {
    public var name = "New account"
    public var protocolType = FTPProtocol.ftp
    public var host = ""
    public var port = 21
    public var username = ""
    public var password = ""
    public var isActive = false
    public var implicitEncryption = false
    public var keyPath = ""
    public var subFolderPath = ""
    public var browserProtocol = BrowserProtocol.http
    public var httpHomePath = ""
    public var httpHomePathAutoAddSubFolderPath = true
    public var httpHomePathNoExtension = false
    public init() {}
}

public struct SharedFolderAccount: Codable, Equatable {
    public var name = "New account"
    public var rootPath = ""
    public var subFolderPath = ""
    public var httpHomePath = ""
    public var httpHomePathAutoAddSubFolderPath = true
    public var httpHomePathNoExtension = false
    public var browserProtocol = BrowserProtocol.file
    public init() {}
}

/// Sign in details for a service using OAuth 2. ShareX's public source ships without its own
/// application keys, so the client ID and secret are the user's.
public struct OAuthAccount: Codable, Equatable {
    public var clientID = ""
    public var clientSecret = ""
    public var accessToken = ""
    public var refreshToken = ""
    /// Seconds since 1970; 0 when the token does not expire.
    public var expires = 0.0
    public init() {}
    public var isConnected: Bool { !accessToken.isEmpty }
}

public enum ImgurThumbnail: String, Titled {
    case smallSquare = "s", bigSquare = "b", smallThumbnail = "t", mediumThumbnail = "m", largeThumbnail = "l", hugeThumbnail = "h"
    public var title: String {
        switch self {
        case .smallSquare: return "Small square"
        case .bigSquare: return "Big square"
        case .smallThumbnail: return "Small thumbnail"
        case .mediumThumbnail: return "Medium thumbnail"
        case .largeThumbnail: return "Large thumbnail"
        case .hugeThumbnail: return "Huge thumbnail"
        }
    }
}

public enum PastebinPrivacy: String, Titled {
    case publicPaste = "0", unlisted = "1", privatePaste = "2"
    public var title: String { self == .publicPaste ? "Public" : self == .unlisted ? "Unlisted" : "Private" }
}

public enum PastebinExpiration: String, Titled {
    case never = "N", tenMinutes = "10M", oneHour = "1H", oneDay = "1D", oneWeek = "1W", twoWeeks = "2W", oneMonth = "1M"
    public var title: String {
        switch self {
        case .never: return "Never"
        case .tenMinutes: return "10 minutes"
        case .oneHour: return "1 hour"
        case .oneDay: return "1 day"
        case .oneWeek: return "1 week"
        case .twoWeeks: return "2 weeks"
        case .oneMonth: return "1 month"
        }
    }
}

public enum BoxAccess: String, Titled {
    case open, company, collaborators
    public var title: String {
        self == .open ? "Public - People with the link" : self == .company ? "Company - People in your company"
            : "Collaborators - Invited people only"
    }
}

public struct UploadersConfig: Codable, Equatable {
    // Image uploaders
    public var imgur = OAuthAccount()
    public var imgurUseAccount = false
    public var imgurAlbum = ""
    public var imgurDirectLink = true
    public var imgurUseGIFV = true
    public var imgurThumbnail = ImgurThumbnail.mediumThumbnail
    public var cheveretoUploadURL = ""
    public var cheveretoAPIKey = ""
    public var cheveretoDirectURL = true
    public var vgymeUserKey = ""
    // Text uploaders
    public var pastebinKey = ""
    public var pastebinUserKey = ""
    public var pastebinTitle = ""
    public var pastebinPrivacy = PastebinPrivacy.unlisted
    public var pastebinExpiration = PastebinExpiration.never
    public var pastebinSyntax = "text"
    public var pastebinRawURL = false
    public var pasteEeKey = ""
    public var pasteEeEncrypt = false
    public var gistToken = ""
    public var gistPublic = false
    public var gistRawURL = false
    public var gistCustomURL = ""
    public var hastebinDomain = "https://hastebin.com"
    public var hastebinSyntax = "hs"
    public var hastebinUseFileExtension = true
    public var oneTimeSecretUsername = ""
    public var oneTimeSecretKey = ""
    // File uploaders
    public var dropbox = OAuthAccount()
    public var dropboxUploadPath = "Snipshot/%y/%mo"
    public var dropboxShareLink = true
    public var dropboxDirectLink = false
    public var ftpAccounts: [FTPAccount] = []
    public var ftpImage = 0
    public var ftpText = 0
    public var ftpFile = 0
    public var oneDrive = OAuthAccount()
    public var oneDriveShareLink = true
    public var oneDriveDirectLink = false
    public var oneDriveFolderID = ""
    public var googleDrive = OAuthAccount()
    public var googleDrivePublic = true
    public var googleDriveDirectLink = false
    public var googleDriveFolderID = ""
    public var puushKey = ""
    public var box = OAuthAccount()
    public var boxShare = true
    public var boxAccess = BoxAccess.open
    public var boxFolderID = "0"
    public var s3AccessKey = ""
    public var s3SecretKey = ""
    public var s3Endpoint = "s3.amazonaws.com"
    public var s3Region = ""
    public var s3Bucket = ""
    public var s3ObjectPrefix = "Snipshot/%y/%mo"
    public var s3UsePathStyle = false
    public var s3UseCustomDomain = false
    public var s3CustomDomain = ""
    public var s3StorageClass = "STANDARD"
    public var s3PublicACL = true
    public var s3SignedPayload = false
    public var azureAccount = ""
    public var azureKey = ""
    public var azureContainer = ""
    public var azureEnvironment = "blob.core.windows.net"
    public var azureCustomDomain = ""
    public var azureUploadPath = ""
    public var azureCacheControl = ""
    public var b2KeyID = ""
    public var b2Key = ""
    public var b2Bucket = ""
    public var b2UploadPath = "Snipshot/%y/%mo"
    public var b2UseCustomURL = false
    public var b2CustomURL = "https://example.com"
    public var ownCloudHost = ""
    public var ownCloudUsername = ""
    public var ownCloudPassword = ""
    public var ownCloudPath = "/"
    public var ownCloudCreateShare = true
    public var ownCloudDirectLink = false
    public var ownCloud81Compatibility = true
    public var ownCloudPreviewLinks = false
    public var ownCloudAppendFileName = false
    public var ownCloudExpiryDays = 0
    public var immichURL = ""
    public var immichKey = ""
    public var immichShareLink = true
    public var immichShowMetadata = false
    public var pushbulletKey = ""
    public var pushbulletDevice = ""
    public var lambdaKey = ""
    public var lambdaURL = "https://lbda.net/"
    public var imgFishKey = ""
    public var pomfUploadURL = ""
    public var pomfResultURL = ""
    public var seafileURL = ""
    public var seafileToken = ""
    public var seafileRepository = ""
    public var seafilePath = "/"
    public var seafileCreateShare = true
    public var seafileRawURL = false
    public var seafileExpiryDays = 0
    public var seafileSharePassword = ""
    public var seafileEncryptedLibrary = false
    public var streamableEmail = ""
    public var streamablePassword = ""
    public var streamableDirectURL = false
    public var sulKey = ""
    public var lobFileKey = ""
    public var plikURL = ""
    public var plikKey = ""
    public var plikRemovable = false
    public var plikOneShot = false
    /// Hours a Plik upload is kept; 0 keeps it.
    public var plikHours = 24.0
    public var sharedFolders: [SharedFolderAccount] = []
    public var sharedFolderImage = 0
    public var sharedFolderText = 0
    public var sharedFolderFile = 0
    public var emailServer = "smtp.gmail.com"
    public var emailPort = 587
    public var emailFrom = ""
    public var emailPassword = ""
    public var emailTo = ""
    public var emailSubject = "Sending email from Snipshot"
    public var emailBody = "Screenshot is attached."
    // URL shorteners and sharing
    public var bitlyToken = ""
    public var bitlyDomain = ""
    public var yourlsURL = "http://yoursite.com/yourls-api.php"
    public var yourlsSignature = ""
    public var yourlsUsername = ""
    public var yourlsPassword = ""
    public var polrHost = ""
    public var polrKey = ""
    public var polrSecret = false
    public var polrUseAPIv1 = false
    public var kuttHost = "https://kutt.it"
    public var kuttKey = ""
    public var kuttPassword = ""
    public var kuttDomain = ""
    public var kuttReuse = true
    public var zeroWidthURL = "https://api.zws.im"
    public var zeroWidthToken = ""
    // Custom uploaders
    public var customUploaders: [CustomUploader] = []
    public var customImageUploader = -1
    public var customTextUploader = -1
    public var customFileUploader = -1
    public var customURLShortener = -1
    public var customURLSharer = -1

    public init() {}
}

extension UploadersConfig {
    /// Puts today's defaults in place of the ones that carried the app's earlier name. Anything the
    /// user typed is kept.
    public mutating func replaceShareXDefaults() {
        let new = UploadersConfig()
        if dropboxUploadPath == "ShareX/%y/%mo" { dropboxUploadPath = new.dropboxUploadPath }
        if s3ObjectPrefix == "ShareX/%y/%mo" { s3ObjectPrefix = new.s3ObjectPrefix }
        if b2UploadPath == "ShareX/%y/%mo" { b2UploadPath = new.b2UploadPath }
        if emailSubject == "Sending email from ShareX" { emailSubject = new.emailSubject }
    }
}
