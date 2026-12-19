import DahliaFoundation
import Foundation
import GRDB

extension ChatItemRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "chat_items"
    package static func privateMemoryPredicate(dataColumn: String = "data") -> String {
        """
        (json_extract(\(dataColumn), '$.type') IN ('tool_call', 'tool_result')
            AND (json_extract(\(dataColumn), '$.name') IS 'memory'
                OR json_extract(\(dataColumn), '$.private') IS 1))
        """
    }

    package static func conversationPredicate() -> String {
        """
        (\(messagePredicate()) OR (json_extract(data, '$.type') IN ('tool_call', 'tool_result')
            AND json_extract(data, '$.name') IS NOT NULL))
        """
    }

    package static func messagePredicate(dataColumn: String = "data") -> String {
        """
        (json_extract(\(dataColumn), '$.type') = 'thread_notification' OR (json_extract(\(dataColumn), '$.type') = 'message'
        AND json_extract(\(dataColumn), '$.role') IN ('user', 'assistant')
        AND (COALESCE(json_extract(\(dataColumn), '$.content'), '') <> ''
            OR COALESCE(json_extract(\(dataColumn), '$.reasoning'), '') <> ''
            OR json_array_length(\(dataColumn), '$.images') > 0)))
        """
    }
}
