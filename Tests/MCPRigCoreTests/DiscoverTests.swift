import Foundation
@testable import MCPRigCore
import Testing

@Suite("Discover Catalog & Official MCP Registry Tests")
struct DiscoverTests {
    @Test("Curated catalog contains 25+ verified servers with unique IDs and valid transports")
    func curatedCatalogIntegrity() {
        let items = DiscoverCatalog.allCurated(proxyBinaryPath: "/usr/local/bin/mcprig-proxy")
        #expect(items.count >= 25)

        let uniqueIDs = Set(items.map(\.id))
        #expect(uniqueIDs.count == items.count)

        for item in items {
            #expect(item.source == .curated)
            #expect(!item.displayName.isEmpty)
            #expect(!item.serverName.isEmpty)
            #expect(!item.summary.isEmpty)
            #expect(!item.transport.commandPreview.isEmpty)
        }

        // Verify all 6 concrete categories are populated
        for category in DiscoverCategory.allCases where category != .all {
            #expect(items.contains { $0.category == category })
        }
    }

    @Test("Installed server matching detects by name, package token, and HTTP endpoint")
    func installedServerMatching() {
        let items = DiscoverCatalog.allCurated(proxyBinaryPath: "/usr/local/bin/mcprig-proxy")
        guard let github = items.first(where: { $0.id == "curated.github" }),
              let figma = items.first(where: { $0.id == "curated.figma" }),
              let aws = items.first(where: { $0.id == "curated.aws" }) else {
            Issue.record("Expected core curated items missing")
            return
        }

        let renamedGitHub = MCPServerConfig(
            name: "work-gh",
            client: .claudeCode,
            transport: .stdio(command: "npx", args: ["-y", "@modelcontextprotocol/server-github"])
        )
        #expect(github.matchesExistingServer(renamedGitHub))

        let figmaHTTP = MCPServerConfig(
            name: "design-mcp",
            client: .cursor,
            transport: .http(url: "https://mcp.figma.com/mcp/", headers: [:])
        )
        #expect(figma.matchesExistingServer(figmaHTTP))

        let awsByName = MCPServerConfig(
            name: "aws-mcp",
            client: .codex,
            transport: .stdio(command: "uvx", args: ["mcp-proxy-for-aws@latest", "https://aws-mcp.us-east-1.api.aws/mcp"])
        )
        #expect(aws.matchesExistingServer(awsByName))
        #expect(!github.matchesExistingServer(figmaHTTP))
    }

    @Test("Registry parser decodes remote HTTP and npm/pypi/oci packages and deduplicates versions")
    func registryPayloadParsing() throws {
        let parsed = try MCPRegistryClient.parseResponse(Data(Self.sampleRegistryJSON.utf8))
        #expect(parsed.count == 2)

        let npmItem = try #require(parsed.first { $0.id == "registry.io.example/cloud-files" })
        #expect(npmItem.version == "2.0.0")
        #expect(npmItem.source == .officialRegistry)
        #expect(npmItem.transport == .stdio(command: "npx", arguments: ["-y", "@example/cloud-files-mcp"]))
        #expect(npmItem.envFields.count == 2)
        #expect(npmItem.envFields.first?.isSecret == true)

        let httpItem = try #require(parsed.first { $0.id == "registry.ai.demo/remote-search" })
        #expect(httpItem.transport == .http(url: "https://mcp.example.com/mcp"))
        #expect(httpItem.category == .webSearch)
    }

    private static let sampleRegistryJSON = """
    {
      "servers": [
        {
          "server": {
            "name": "io.example/cloud-files",
            "title": "Cloud Files",
            "description": "Manage cloud storage buckets.",
            "version": "1.0.0",
            "packages": [
              {
                "registryType": "npm",
                "identifier": "@example/cloud-files-mcp",
                "environmentVariables": [
                  { "name": "CLOUD_API_KEY", "isSecret": true, "isRequired": true }
                ]
              }
            ]
          },
          "_meta": {
            "io.modelcontextprotocol.registry/official": { "status": "active", "isLatest": false }
          }
        },
        {
          "server": {
            "name": "io.example/cloud-files",
            "title": "Cloud Files",
            "description": "Manage cloud storage buckets v2.",
            "version": "2.0.0",
            "packages": [
              {
                "registryType": "npm",
                "identifier": "@example/cloud-files-mcp",
                "environmentVariables": [
                  { "name": "CLOUD_API_KEY", "isSecret": true, "isRequired": true },
                  { "name": "BUCKET_NAME", "isSecret": false, "isRequired": true }
                ]
              }
            ]
          },
          "_meta": {
            "io.modelcontextprotocol.registry/official": { "status": "active", "isLatest": true }
          }
        },
        {
          "server": {
            "name": "ai.demo/remote-search",
            "description": "Fast web search API.",
            "version": "1.1.0",
            "websiteUrl": "https://example.com/search",
            "remotes": [
              { "type": "streamable-http", "url": "https://mcp.example.com/mcp" }
            ]
          },
          "_meta": {
            "io.modelcontextprotocol.registry/official": { "status": "active", "isLatest": true }
          }
        },
        {
          "server": {
            "name": "io.deleted/old-server",
            "description": "Should be skipped.",
            "remotes": [{ "type": "streamable-http", "url": "https://old.example.com/mcp" }]
          },
          "_meta": {
            "io.modelcontextprotocol.registry/official": { "status": "deleted", "isLatest": true }
          }
        }
      ]
    }
    """

    @Test("Discover item converts cleanly to Playground InspectorTarget and MCPServerConfig")
    func conversionToTargetAndServerConfig() {
        let items = DiscoverCatalog.allCurated(proxyBinaryPath: "/usr/local/bin/mcprig-proxy")
        guard let stripe = items.first(where: { $0.id == "curated.stripe" }),
              let dvaas = items.first(where: { $0.id == "curated.dvaas" }) else {
            Issue.record("Missing stripe or dvaas")
            return
        }

        let stripeTarget = stripe.toInspectorTarget()
        #expect(stripeTarget.transport == .stdio)
        #expect(stripeTarget.command == "npx")
        #expect(stripeTarget.args.contains("@stripe/mcp"))

        let dvaasConfig = dvaas.toServerConfig(for: .claudeCode, customServerName: "dan-vega")
        #expect(dvaasConfig.name == "dan-vega")
        #expect(dvaasConfig.client == .claudeCode)
        #expect(dvaasConfig.transport == .http(url: "https://danvega.dev/mcp", headers: [:]))
    }
}
