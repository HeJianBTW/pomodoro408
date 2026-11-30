import Foundation
#if canImport(ActivityKit)
import ActivityKit

public struct PomodoroActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var isPaused: Bool
        public var targetEndDate: Date?
        public var referenceStartDate: Date
        public var pausedDisplaySeconds: Int

        public init(
            isPaused: Bool,
            targetEndDate: Date?,
            referenceStartDate: Date,
            pausedDisplaySeconds: Int
        ) {
            self.isPaused = isPaused
            self.targetEndDate = targetEndDate
            self.referenceStartDate = referenceStartDate
            self.pausedDisplaySeconds = pausedDisplaySeconds
        }
    }

    public var sessionId: String
    public var subjectCode: String
    public var subjectNameZh: String
    public var topicTag: String?
    public var taskTitle: String?
    public var isCountdown: Bool

    public init(
        sessionId: String,
        subjectCode: String,
        subjectNameZh: String,
        topicTag: String? = nil,
        taskTitle: String? = nil,
        isCountdown: Bool
    ) {
        self.sessionId = sessionId
        self.subjectCode = subjectCode
        self.subjectNameZh = subjectNameZh
        self.topicTag = topicTag
        self.taskTitle = taskTitle
        self.isCountdown = isCountdown
    }
}
#endif
