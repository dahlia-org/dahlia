package struct ChatMCPToolCall: Equatable, Sendable {
    package let server: String?
    package let tool: String?
    package let arguments: String?
    package let isTruncated: Bool

    package init(server: String? = nil, tool: String? = nil, arguments: String? = nil, isTruncated: Bool) {
        self.server = server
        self.tool = tool
        self.arguments = arguments
        self.isTruncated = isTruncated
    }
}
