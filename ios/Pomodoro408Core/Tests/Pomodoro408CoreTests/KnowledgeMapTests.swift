import Foundation
import Testing
@testable import Pomodoro408Core

struct KnowledgeMapTests {
    private let timestamp = "2026-12-06T00:00:00.000Z"

    private func card(_ title: String, source: String? = nil, subject: Subject408 = .CN,
                      html: String? = nil, status: ReviewStatus = .REVIEWED) -> ReviewCardDTO {
        ReviewCardDTO(id: UUID().uuidString, sourceSessionId: source, subject: subject, title: title,
                      reviewHtml: html, reviewStatus: status, reviewCount: 2,
                      createdAt: timestamp, updatedAt: timestamp)
    }

    @Test func specificTopicsDoNotLightTheirSubstringOrOtherChapter() {
        for (title, expected) in [("TCP 拥塞控制", "CN.05.11"), ("网络层 拥塞控制", "CN.04.03"),
                                  ("以太网交换机", "CN.03.24"), ("ARP", "CN.04.08"),
                                  ("DHCP", "CN.04.09"), ("CIDR", "CN.04.07"),
                                  ("NAT", "CN.04.06"), ("RIP", "CN.04.16"), ("VLAN", "CN.03.20"),
                                  ("双绞线", "CN.02.04"), ("光纤", "CN.02.04"),
                                  ("ARP协议", "CN.04.08"),
                                  ("三次握手", "CN.05.08")] {
            let item = card(title)
            let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [item])
            #expect(result.filter { $0.value.state == .reviewed }.map(\.key) == [expected])
            #expect(result[expected]?.linkedCardIds == [item.id])
        }
    }

    @Test func associatedCardOwnsReviewEvenAfterRenameOrSubjectChange() {
        let session = StudySessionDTO(id: "source", subject: .CN, topicTag: "连接管理",
                                      mode: .STOPWATCH, status: .COMPLETED, plannedMinutes: 0,
                                      actualSeconds: 600, startedAt: timestamp, endedAt: timestamp,
                                      source: .IOS, createdAt: timestamp, updatedAt: timestamp,
                                      reviewStatus: .REVIEWED, reviewCount: 2)
        for item in [card("连接管理", source: "source", status: .PENDING),
                     card("BGP", source: "source", status: .PENDING),
                     card("连接管理", source: "source", subject: .OS, status: .PENDING)] {
            let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [session], reviewCards: [item])
            #expect(result["CN.05.08"]?.state == .learned)
            #expect(result["CN.05.08"]?.reviewCount == 0)
            #expect(result["CN.05.08"]?.linkedSessionIds == [session.id])
        }
        let reviewed = card("连接管理", source: "source")
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [session], reviewCards: [reviewed])
        #expect(result["CN.05.08"]?.reviewCount == 2)
    }

    @Test func legacyShortSessionTagsKeepTheirSpecificLearningProgress() {
        for (tag, expected) in [("ARP", "CN.04.08"), ("DHCP", "CN.04.09"),
                                 ("CIDR", "CN.04.07"), ("三次握手", "CN.05.08"),
                                 ("NAT", "CN.04.06"), ("RIP", "CN.04.16"), ("VLAN", "CN.03.20"), ("双绞线", "CN.02.04"), ("光纤", "CN.02.04"), ("时延", "CN.01.11"), ("波特率", "CN.02.01"),
                                 ("不归零", "CN.02.03"), ("比特填充", "CN.03.07"),
                                 ("PDU", "CN.01.14"), ("协议三要素", "CN.01.15"),
                                 ("物理层编码", "CN.02.03"), ("极限容量", "CN.02.02")] {
            let session = StudySessionDTO(id: "legacy", subject: .CN, topicTag: tag,
                                          mode: .STOPWATCH, status: .COMPLETED, plannedMinutes: 0,
                                          actualSeconds: 600, startedAt: timestamp, endedAt: timestamp,
                                          source: .IOS, createdAt: timestamp, updatedAt: timestamp)
            let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [session])
            #expect(result.filter { $0.value.state == .learned }.map(\.key) == [expected])
        }
    }

    @Test func visibleBodyMatchesBeyondLongHeadWithoutMatchingStyles() {
        let html = "<html><head><style>/* ARP " + String(repeating: "x", count: 900)
            + " */</style></head><body><p>中继器</p></body></html>"
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [card("笔记", html: html)])
        #expect(result["CN.02.06"]?.state == .reviewed)
        #expect(result["CN.04.08"]?.state == .unlearned)
    }

    @Test func acronymBoundaryDoesNotTreatArpanetAsArp() {
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [card("ARPANET")])
        #expect(result["CN.04.08"]?.state == .unlearned)
        #expect(result["CN.04.08"]?.linkedCardIds.isEmpty == true)
    }

    @Test func titleQualifierWinsOverUnrelatedComparisonInBody() {
        let item = card("网络层 拥塞控制", html: "<p>与 TCP 对比</p>")
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [item])
        #expect(result["CN.04.03"]?.linkedCardIds == [item.id])
        #expect(result["CN.05.11"]?.linkedCardIds.isEmpty == true)
        var tagged = card("拥塞控制", html: "<p>与 TCP 对比</p>")
        tagged.topicTag = "网络层"
        let taggedResult = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [tagged])
        #expect(taggedResult["CN.04.03"]?.linkedCardIds == [tagged.id])
        #expect(taggedResult["CN.05.11"]?.linkedCardIds.isEmpty == true)
    }

    @Test func independentShortOccurrenceSurvivesLongerOccurrenceElsewhere() {
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [],
                                                     reviewCards: [card("以太网与以太网交换机")])
        #expect(Set(result.filter { $0.value.state == .reviewed }.map(\.key)) == ["CN.03.18", "CN.03.24"])
    }

    @Test func inlineTagsPreserveVisibleWordsAndBlockTagsSeparateThem() {
        let inline = KnowledgeMap408.resolveProgress(for: .CN, sessions: [],
            reviewCards: [card("笔记", html: "<p>以太网<strong>交换机</strong></p>")])
        #expect(inline["CN.03.24"]?.state == .reviewed)
        #expect(inline["CN.03.18"]?.state == .unlearned)
        let blocks = KnowledgeMap408.resolveProgress(for: .CN, sessions: [],
            reviewCards: [card("笔记", html: "<p>以太网</p><p>交换机</p>")])
        #expect(blocks["CN.03.18"]?.state == .reviewed)
        #expect(blocks["CN.03.24"]?.state == .reviewed)
    }
    @Test func tableCellsKeepSeparateVisibleTopics() {
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [],
            reviewCards: [card("笔记", html: "<table><tr><td>以太网</td><th>交换机</th></tr></table>")])
        #expect(Set(result.filter { $0.value.state == .reviewed }.map(\.key)) == ["CN.03.18", "CN.03.24"])
    }

    @Test func englishSentenceBoundaryDoesNotSupplyCongestionChapter() {
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [],
            reviewCards: [card("笔记", html: "拥塞控制. TCP 报文段")])
        #expect(Set(result.filter { $0.value.state == .reviewed }.map(\.key)) == ["CN.05.07"])
    }

    @Test func explicitBodyQualifierKeepsItsOwnTopicAlongsideTitle() {
        let item = card("网络层 拥塞控制", html: "<p>TCP 拥塞控制</p>")
        let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [item])
        #expect(result["CN.04.03"]?.linkedCardIds == [item.id])
        #expect(result["CN.05.11"]?.linkedCardIds == [item.id])
    }

    @Test func repeatedCongestionMentionsKeepSingleLinkedCardAndCount() {
        for repetitions in [80, 160, 320] {
            let item = card("笔记", html: String(repeating: "TCP 拥塞控制。", count: repetitions))
            let result = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [item])
            #expect(result["CN.05.11"]?.linkedCardIds == [item.id])
            #expect(result["CN.05.11"]?.reviewCount == 2)
            #expect(result["CN.04.03"]?.state == .unlearned)
        }
    }

    @Test func uniqueMetadataChapterProvidesFallbackAcrossFields() {
        var item = card("课堂笔记", html: "<p>拥塞控制</p>")
        item.topicTag = "网络层"
        let network = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [item])
        #expect(network["CN.04.03"]?.linkedCardIds == [item.id])
        #expect(network["CN.05.11"]?.state == .unlearned)
        item.topicTag = "传输层"
        let transport = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [item])
        #expect(transport["CN.05.11"]?.linkedCardIds == [item.id])
        #expect(transport["CN.04.03"]?.state == .unlearned)
        item.topicTag = "网络层与传输层"
        let ambiguous = KnowledgeMap408.resolveProgress(for: .CN, sessions: [], reviewCards: [item])
        #expect(ambiguous["CN.04.03"]?.state == .unlearned)
        #expect(ambiguous["CN.05.11"]?.state == .unlearned)
    }

}
