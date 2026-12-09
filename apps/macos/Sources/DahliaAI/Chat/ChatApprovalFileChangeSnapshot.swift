package struct ChatApprovalFileChangeSnapshot {
    package let changes: [ChatApprovalRequest.FileChange]
    package let isTruncated: Bool

    package init(changes: [ChatApprovalRequest.FileChange], isTruncated: Bool) {
        self.changes = changes
        self.isTruncated = isTruncated
    }
}
