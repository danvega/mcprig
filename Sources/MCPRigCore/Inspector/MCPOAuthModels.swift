import Foundation

public enum ServerLabAuthMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case bearerToken
    case apiKeyHeader
    case basicAuth
    case oauth2PKCE
    case oauth2ClientCredentials

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: "None"
        case .bearerToken: "Bearer Token"
        case .apiKeyHeader: "API Key Header"
        case .basicAuth: "Basic Auth"
        case .oauth2PKCE: "OAuth 2.1 (PKCE)"
        case .oauth2ClientCredentials: "OAuth Client Creds"
        }
    }
}

public struct PKCEPair: Equatable, Sendable {
    public let verifier: String
    public let challenge: String
    public let method: String
}

public struct OAuthProtectedResourceMeta: Equatable, Sendable {
    public let resource: String?
    public let authorizationServers: [String]
    public let scopesSupported: [String]
    public let rawJSON: String
}

public struct OAuthAuthServerMeta: Equatable, Sendable {
    public let issuer: String?
    public let authorizationEndpoint: String?
    public let tokenEndpoint: String?
    public let registrationEndpoint: String?
    public let codeChallengeMethodsSupported: [String]
    public let rawJSON: String
}

public struct OAuthTokenSet: Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let tokenType: String
    public let expiresAt: Date?
    public let scope: String?
}

public struct DecodedJWTClaims: Equatable, Sendable {
    public let issuer: String?
    public let subject: String?
    public let audience: [String]
    public let scope: String?
    public let expiresAt: Date?
    public let audienceMatchesTarget: Bool?
    public let lintWarnings: [String]
    public let prettyPayloadJSON: String
}

public struct OAuthStepLog: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable {
        case passed
        case warning
        case failed
    }

    public let id: UUID
    public let stepName: String
    public let status: Status
    public let summary: String
    public let detailsJSON: String
    public let warnings: [String]

    public init(
        id: UUID = UUID(),
        stepName: String,
        status: Status,
        summary: String,
        detailsJSON: String = "",
        warnings: [String] = []
    ) {
        self.id = id
        self.stepName = stepName
        self.status = status
        self.summary = summary
        self.detailsJSON = detailsJSON
        self.warnings = warnings
    }
}
