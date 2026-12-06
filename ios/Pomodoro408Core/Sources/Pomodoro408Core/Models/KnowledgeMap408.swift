import Foundation

public enum KnowledgeMasteryState: String, Codable, Sendable, Hashable {
    case unlearned
    case learned
    case reviewed
}

public struct KnowledgeNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let keywords: [String]

    public init(id: String, title: String, keywords: [String]) {
        self.id = id
        self.title = title
        self.keywords = keywords
    }
}

public struct KnowledgeChapter: Identifiable, Hashable, Sendable {
    public let id: String
    public let indexLabel: String
    public let title: String
    public let nodes: [KnowledgeNode]

    public init(id: String, indexLabel: String, title: String, nodes: [KnowledgeNode]) {
        self.id = id
        self.indexLabel = indexLabel
        self.title = title
        self.nodes = nodes
    }
}

public struct KnowledgeSubjectCatalog: Identifiable, Hashable, Sendable {
    public let subject: Subject408
    public let chapters: [KnowledgeChapter]

    public var id: String { subject.rawValue }
    public var allNodes: [KnowledgeNode] { chapters.flatMap(\.nodes) }

    public init(subject: Subject408, chapters: [KnowledgeChapter]) {
        self.subject = subject
        self.chapters = chapters
    }
}

public struct KnowledgeNodeProgress: Equatable, Sendable {
    public let state: KnowledgeMasteryState
    public let reviewCount: Int
    public let linkedSessionIds: [String]
    public let linkedCardIds: [String]

    public init(state: KnowledgeMasteryState, reviewCount: Int, linkedSessionIds: [String], linkedCardIds: [String] = []) {
        self.state = state
        self.reviewCount = reviewCount
        self.linkedSessionIds = linkedSessionIds
        self.linkedCardIds = linkedCardIds
    }
}

public enum KnowledgeMap408 {
    public static let catalogs: [KnowledgeSubjectCatalog] = [
        KnowledgeSubjectCatalog(
            subject: .CN,
            chapters: [
                KnowledgeChapter(id: "CN.01", indexLabel: "01", title: "计算机网络体系结构", nodes: [
                    KnowledgeNode(id: "CN.01.01", title: "网络的概念与功能", keywords: ["网络的概念与功能"]),
                    KnowledgeNode(id: "CN.01.02", title: "网络组成与分类", keywords: ["网络组成与分类"]),
                    KnowledgeNode(id: "CN.01.03", title: "交换方式", keywords: ["交换方式"]),
                    KnowledgeNode(id: "CN.01.04", title: "性能指标", keywords: ["性能指标"]),
                    KnowledgeNode(id: "CN.01.05", title: "分层、协议与接口", keywords: ["分层、协议与接口"]),
                    KnowledgeNode(id: "CN.01.06", title: "OSI 参考模型", keywords: ["OSI 参考模型"]),
                    KnowledgeNode(id: "CN.01.07", title: "TCP/IP 参考模型", keywords: ["TCP/IP 参考模型"])
                ]),
                KnowledgeChapter(id: "CN.02", indexLabel: "02", title: "物理层", nodes: [
                    KnowledgeNode(id: "CN.02.01", title: "信道、码元与速率", keywords: ["信道、码元与速率"]),
                    KnowledgeNode(id: "CN.02.02", title: "奈奎斯特定理与香农定理", keywords: ["奈奎斯特定理与香农定理"]),
                    KnowledgeNode(id: "CN.02.03", title: "编码与调制", keywords: ["编码与调制"]),
                    KnowledgeNode(id: "CN.02.04", title: "双绞线与同轴电缆", keywords: ["双绞线与同轴电缆"]),
                    KnowledgeNode(id: "CN.02.05", title: "光纤与无线介质", keywords: ["光纤与无线介质"]),
                    KnowledgeNode(id: "CN.02.06", title: "中继器", keywords: ["中继器"]),
                    KnowledgeNode(id: "CN.02.07", title: "集线器", keywords: ["集线器"])
                ]),
                KnowledgeChapter(id: "CN.03", indexLabel: "03", title: "数据链路层", nodes: [
                    KnowledgeNode(id: "CN.03.01", title: "链路管理", keywords: ["链路管理"]),
                    KnowledgeNode(id: "CN.03.02", title: "帧定界", keywords: ["帧定界"]),
                    KnowledgeNode(id: "CN.03.03", title: "透明传输", keywords: ["透明传输"]),
                    KnowledgeNode(id: "CN.03.04", title: "字符计数法", keywords: ["字符计数法"]),
                    KnowledgeNode(id: "CN.03.05", title: "字符填充法", keywords: ["字符填充法"]),
                    KnowledgeNode(id: "CN.03.06", title: "零比特填充法", keywords: ["零比特填充法"]),
                    KnowledgeNode(id: "CN.03.07", title: "违规编码法", keywords: ["违规编码法"]),
                    KnowledgeNode(id: "CN.03.08", title: "检错编码", keywords: ["检错编码"]),
                    KnowledgeNode(id: "CN.03.09", title: "纠错编码", keywords: ["纠错编码"]),
                    KnowledgeNode(id: "CN.03.10", title: "停止等待协议", keywords: ["停止等待协议"]),
                    KnowledgeNode(id: "CN.03.11", title: "后退 N 帧协议", keywords: ["后退 N 帧协议"]),
                    KnowledgeNode(id: "CN.03.12", title: "选择重传协议", keywords: ["选择重传协议"]),
                    KnowledgeNode(id: "CN.03.13", title: "信道划分", keywords: ["信道划分"]),
                    KnowledgeNode(id: "CN.03.14", title: "随机访问", keywords: ["随机访问"]),
                    KnowledgeNode(id: "CN.03.15", title: "轮询访问", keywords: ["轮询访问"]),
                    KnowledgeNode(id: "CN.03.16", title: "以太网", keywords: ["以太网"]),
                    KnowledgeNode(id: "CN.03.17", title: "无线局域网", keywords: ["无线局域网"]),
                    KnowledgeNode(id: "CN.03.18", title: "虚拟局域网", keywords: ["虚拟局域网"]),
                    KnowledgeNode(id: "CN.03.19", title: "广域网的基本概念", keywords: ["广域网的基本概念"]),
                    KnowledgeNode(id: "CN.03.20", title: "PPP 协议", keywords: ["PPP 协议"]),
                    KnowledgeNode(id: "CN.03.21", title: "网桥", keywords: ["网桥"]),
                    KnowledgeNode(id: "CN.03.22", title: "以太网交换机", keywords: ["以太网交换机"])
                ]),
                KnowledgeChapter(id: "CN.04", indexLabel: "04", title: "网络层", nodes: [
                    KnowledgeNode(id: "CN.04.01", title: "异构网络互联", keywords: ["异构网络互联"]),
                    KnowledgeNode(id: "CN.04.02", title: "路由与转发", keywords: ["路由与转发"]),
                    KnowledgeNode(id: "CN.04.03", title: "拥塞控制", keywords: ["拥塞控制"]),
                    KnowledgeNode(id: "CN.04.04", title: "电路交换与分组交换", keywords: ["电路交换与分组交换"]),
                    KnowledgeNode(id: "CN.04.05", title: "IPv4 分组格式", keywords: ["IPv4 分组格式"]),
                    KnowledgeNode(id: "CN.04.06", title: "网络地址转换（NAT）", keywords: ["网络地址转换（NAT）"]),
                    KnowledgeNode(id: "CN.04.07", title: "子网划分与 CIDR", keywords: ["子网划分与 CIDR"]),
                    KnowledgeNode(id: "CN.04.08", title: "地址解析协议（ARP）", keywords: ["地址解析协议（ARP）"]),
                    KnowledgeNode(id: "CN.04.09", title: "动态主机配置协议（DHCP）", keywords: ["动态主机配置协议（DHCP）"]),
                    KnowledgeNode(id: "CN.04.10", title: "网际控制报文协议（ICMP）", keywords: ["网际控制报文协议（ICMP）"]),
                    KnowledgeNode(id: "CN.04.11", title: "IPv6 的主要特点", keywords: ["IPv6 的主要特点"]),
                    KnowledgeNode(id: "CN.04.12", title: "IPv6 地址", keywords: ["IPv6 地址"]),
                    KnowledgeNode(id: "CN.04.13", title: "IPv6 过渡", keywords: ["IPv6 过渡"]),
                    KnowledgeNode(id: "CN.04.14", title: "静态与动态路由", keywords: ["静态与动态路由"]),
                    KnowledgeNode(id: "CN.04.15", title: "自治系统", keywords: ["自治系统"]),
                    KnowledgeNode(id: "CN.04.16", title: "RIP 与 OSPF", keywords: ["RIP 与 OSPF"]),
                    KnowledgeNode(id: "CN.04.17", title: "BGP", keywords: ["BGP"]),
                    KnowledgeNode(id: "CN.04.18", title: "多播地址", keywords: ["多播地址"]),
                    KnowledgeNode(id: "CN.04.19", title: "IGMP 与多播路由", keywords: ["IGMP 与多播路由"]),
                    KnowledgeNode(id: "CN.04.20", title: "移动 IP 的基本原理", keywords: ["移动 IP 的基本原理"]),
                    KnowledgeNode(id: "CN.04.21", title: "路由器的组成", keywords: ["路由器的组成"]),
                    KnowledgeNode(id: "CN.04.22", title: "路由表与转发表", keywords: ["路由表与转发表"])
                ]),
                KnowledgeChapter(id: "CN.05", indexLabel: "05", title: "传输层", nodes: [
                    KnowledgeNode(id: "CN.05.01", title: "进程间通信", keywords: ["进程间通信"]),
                    KnowledgeNode(id: "CN.05.02", title: "端口与寻址", keywords: ["端口与寻址"]),
                    KnowledgeNode(id: "CN.05.03", title: "无连接与面向连接", keywords: ["无连接与面向连接"]),
                    KnowledgeNode(id: "CN.05.04", title: "UDP 数据报", keywords: ["UDP 数据报"]),
                    KnowledgeNode(id: "CN.05.05", title: "UDP 校验", keywords: ["UDP 校验"]),
                    KnowledgeNode(id: "CN.05.06", title: "TCP 报文段", keywords: ["TCP 报文段"]),
                    KnowledgeNode(id: "CN.05.07", title: "连接管理", keywords: ["连接管理"]),
                    KnowledgeNode(id: "CN.05.08", title: "可靠传输", keywords: ["可靠传输"]),
                    KnowledgeNode(id: "CN.05.09", title: "流量控制", keywords: ["流量控制"]),
                    KnowledgeNode(id: "CN.05.10", title: "拥塞控制", keywords: ["拥塞控制"])
                ]),
                KnowledgeChapter(id: "CN.06", indexLabel: "06", title: "应用层", nodes: [
                    KnowledgeNode(id: "CN.06.01", title: "客户/服务器模型", keywords: ["客户/服务器模型"]),
                    KnowledgeNode(id: "CN.06.02", title: "P2P 模型", keywords: ["P2P 模型"]),
                    KnowledgeNode(id: "CN.06.03", title: "层次域名空间", keywords: ["层次域名空间"]),
                    KnowledgeNode(id: "CN.06.04", title: "域名服务器", keywords: ["域名服务器"]),
                    KnowledgeNode(id: "CN.06.05", title: "域名解析", keywords: ["域名解析"]),
                    KnowledgeNode(id: "CN.06.06", title: "控制连接与数据连接", keywords: ["控制连接与数据连接"]),
                    KnowledgeNode(id: "CN.06.07", title: "邮件系统组成", keywords: ["邮件系统组成"]),
                    KnowledgeNode(id: "CN.06.08", title: "SMTP、POP3 与 IMAP", keywords: ["SMTP、POP3 与 IMAP"]),
                    KnowledgeNode(id: "CN.06.09", title: "WWW 的组成", keywords: ["WWW 的组成"]),
                    KnowledgeNode(id: "CN.06.10", title: "HTTP 协议", keywords: ["HTTP 协议"])
                ])
            ]
        ),
        KnowledgeSubjectCatalog(
            subject: .OS,
            chapters: [
                KnowledgeChapter(id: "OS.01", indexLabel: "01", title: "进程与线程", nodes: [
                    KnowledgeNode(id: "OS.01.PROC", title: "并行·并发与线程模型", keywords: ["并行", "并发", "线程", "pcb", "执行现场", "用户级线程"]),
                    KnowledgeNode(id: "OS.01.SCHED", title: "CPU调度与时间片轮转", keywords: ["调度算法", "fcfs", "sjf", "时间片轮转", "多级反馈队列"]),
                    KnowledgeNode(id: "OS.01.SYNC", title: "信号量与PV同步经典题", keywords: ["信号量", "pv操作", "生产者", "消费者", "读者写者", "奇偶分流", "管程"]),
                    KnowledgeNode(id: "OS.01.DEADLOCK", title: "死锁四条件与银行家", keywords: ["死锁", "循环等待", "银行家算法", "安全序列", "竞态"])
                ]),
                KnowledgeChapter(id: "OS.02", indexLabel: "02", title: "内存管理", nodes: [
                    KnowledgeNode(id: "OS.02.PAGE", title: "分页·多级页表与TLB", keywords: ["分页", "页表", "tlb", "快表", "分段", "段页式"]),
                    KnowledgeNode(id: "OS.02.REPL", title: "页面置换(LRU/Clock)", keywords: ["缺页", "lru", "clock", "opt", "页面置换", "belady"]),
                    KnowledgeNode(id: "OS.02.THRASH", title: "抖动与工作集模型", keywords: ["抖动", "颠簸", "工作集", "驻留集"])
                ]),
                KnowledgeChapter(id: "OS.03", indexLabel: "03", title: "文件管理", nodes: [
                    KnowledgeNode(id: "OS.03.FS", title: "文件逻辑结构与索引节点", keywords: ["inode", "索引节点", "混合索引", "硬链接", "软链接"]),
                    KnowledgeNode(id: "OS.03.ALLOC", title: "外存分配与空闲空间", keywords: ["连续分配", "链接分配", "fat", "位示图", "成组链接"])
                ]),
                KnowledgeChapter(id: "OS.04", indexLabel: "04", title: "输入输出管理", nodes: [
                    KnowledgeNode(id: "OS.04.IO", title: "I/O控制方式与DMA/通道", keywords: ["dma", "通道", "中断驱动", "spooling", "假脱机"]),
                    KnowledgeNode(id: "OS.04.DISK", title: "磁盘调度与SSD基础", keywords: ["磁盘调度", "sstf", "scan", "c-scan", "寻道时间"])
                ])
            ]
        ),
        KnowledgeSubjectCatalog(
            subject: .DS,
            chapters: [
                KnowledgeChapter(id: "DS.01", indexLabel: "01", title: "线性表·栈与队列", nodes: [
                    KnowledgeNode(id: "DS.01.LIST", title: "顺序表与单/双链表", keywords: ["顺序表", "单链表", "双链表", "头插法", "尾插法"]),
                    KnowledgeNode(id: "DS.01.STACK", title: "栈·队列与表达式求值", keywords: ["卡特兰", "循环队列", "后缀表达式", "括号匹配"]),
                    KnowledgeNode(id: "DS.01.KMP", title: "串与KMP模式匹配", keywords: ["kmp", "next数组", "nextval", "模式匹配"])
                ]),
                KnowledgeChapter(id: "DS.02", indexLabel: "02", title: "树与二叉树", nodes: [
                    KnowledgeNode(id: "DS.02.BTREE", title: "二叉树遍历与线索化", keywords: ["二叉树", "先序", "中序", "后序", "线索二叉树"]),
                    KnowledgeNode(id: "DS.02.HUFF", title: "哈夫曼树与并查集", keywords: ["哈夫曼", "wpl", "并查集", "森林转换"])
                ]),
                KnowledgeChapter(id: "DS.03", indexLabel: "03", title: "图", nodes: [
                    KnowledgeNode(id: "DS.03.TRAV", title: "邻接表/矩阵与BFS/DFS", keywords: ["邻接矩阵", "邻接表", "bfs", "dfs", "连通分量"]),
                    KnowledgeNode(id: "DS.03.MST", title: "最小生成树与最短路径", keywords: ["prim", "kruskal", "dijkstra", "floyd", "最小生成树"]),
                    KnowledgeNode(id: "DS.03.DAG", title: "拓扑排序与关键路径", keywords: ["拓扑排序", "aoe", "关键路径", "aov"])
                ]),
                KnowledgeChapter(id: "DS.04", indexLabel: "04", title: "查找与排序", nodes: [
                    KnowledgeNode(id: "DS.04.SEARCH", title: "BST·AVL·红黑树与B树", keywords: ["bst", "avl", "红黑树", "b树", "b+树", "折半查找"]),
                    KnowledgeNode(id: "DS.04.HASH", title: "散列表与冲突解决", keywords: ["散列表", "哈希", "线性探测", "拉链法", "装填因子"]),
                    KnowledgeNode(id: "DS.04.SORT", title: "快排·堆排·归并与基数", keywords: ["快速排序", "堆排序", "归并排序", "希尔排序", "基数排序", "外部排序"])
                ])
            ]
        ),
        KnowledgeSubjectCatalog(
            subject: .CO,
            chapters: [
                KnowledgeChapter(id: "CO.01", indexLabel: "01", title: "数据表示与运算", nodes: [
                    KnowledgeNode(id: "CO.01.NUM", title: "补码·移码与溢出判断", keywords: ["补码", "移码", "双符号位", "溢出", "alu"]),
                    KnowledgeNode(id: "CO.01.FLOAT", title: "IEEE 754 浮点数运算", keywords: ["ieee 754", "浮点数", "阶码", "尾数", "规格化"]),
                    KnowledgeNode(id: "CO.01.MUL", title: "定点乘除法与电路", keywords: ["booth", "原码一位乘", "恢复余数", "加减交替"])
                ]),
                KnowledgeChapter(id: "CO.02", indexLabel: "02", title: "存储系统", nodes: [
                    KnowledgeNode(id: "CO.02.DRAM", title: "主存扩展与多体交叉", keywords: ["dram", "sram", "位扩展", "字扩展", "低位交叉", "刷新"]),
                    KnowledgeNode(id: "CO.02.CACHE", title: "Cache映射·替换与写策略", keywords: ["cache", "直接映射", "组相联", "全相联", "写回法", "命中率"]),
                    KnowledgeNode(id: "CO.02.VM", title: "虚拟存储器与TLB协同", keywords: ["虚拟存储", "tlb", "页表", "缺页异常"])
                ]),
                KnowledgeChapter(id: "CO.03", indexLabel: "03", title: "指令与CPU", nodes: [
                    KnowledgeNode(id: "CO.03.ISA", title: "指令格式与寻址方式", keywords: ["寻址方式", "扩展操作码", "risc", "cisc", "相对寻址"]),
                    KnowledgeNode(id: "CO.03.PIPE", title: "数据通路与指令流水线", keywords: ["流水线", "数据冒险", "控制冒险", "转发", "微程序", "硬布线"])
                ]),
                KnowledgeChapter(id: "CO.04", indexLabel: "04", title: "总线与I/O系统", nodes: [
                    KnowledgeNode(id: "CO.04.BUS", title: "总线仲裁与定时", keywords: ["总线", "链式查询", "同步定时", "异步定时", "总线带宽"]),
                    KnowledgeNode(id: "CO.04.IRQ", title: "中断隐指令与多重中断", keywords: ["中断", "中断向量", "屏蔽字", "dma方式"])
                ])
            ]
        )
    ]

    public static func catalog(for subject: Subject408) -> KnowledgeSubjectCatalog {
        catalogs.first(where: { $0.subject == subject }) ?? catalogs[0]
    }

    public static func resolveProgress(
        for subject: Subject408,
        sessions: [StudySessionDTO],
        reviewCards: [ReviewCardDTO] = []
    ) -> [String: KnowledgeNodeProgress] {
        let catalog = catalog(for: subject)
        let ownedSources = Set(reviewCards.compactMap(\.sourceSessionId))
        let indexed = sessions.compactMap { session -> (id: String, matches: Set<String>, isReviewed: Bool, reviewCount: Int)? in
            guard !Task.isCancelled, session.deletedAt == nil, session.subject == subject else { return nil }
            let metadata = [session.topicTag ?? ""]
            let body = [session.note ?? "", visibleText(session.reviewHtml)]
            return (session.id, matchedNodeIds(metadata: metadata, body: body, catalog: catalog),
                    session.reviewStatus == .REVIEWED && !ownedSources.contains(session.id),
                    max(0, session.reviewCount ?? 0))
        }
        let indexedCards = reviewCards.compactMap { card -> (id: String, matches: Set<String>, isReviewed: Bool, reviewCount: Int)? in
            guard !Task.isCancelled, card.deletedAt == nil, card.subject == subject else { return nil }
            let metadata = [card.topicTag ?? "", card.title]
            let body = [card.rawNote ?? "", visibleText(card.reviewHtml)]
            return (card.id, matchedNodeIds(metadata: metadata, body: body, catalog: catalog), card.reviewStatus == .REVIEWED, max(0, card.reviewCount))
        }

        let nodes = catalog.allNodes
        var result: [String: KnowledgeNodeProgress] = Dictionary(minimumCapacity: nodes.count)

        for node in nodes {
            guard !Task.isCancelled else { return [:] }
            var matchedIds: [String] = []
            let matchedCards = indexedCards.filter { $0.matches.contains(node.id) }
            var totalReviews = 0
            var hasReviewed = false
            var hasLearned = false

            for item in indexed {
                if item.matches.contains(node.id) {
                    matchedIds.append(item.id)
                    hasLearned = true
                    if item.isReviewed {
                        hasReviewed = true
                        totalReviews += item.reviewCount
                    }
                }
            }
            for card in matchedCards {
                hasLearned = true
                if card.isReviewed {
                    hasReviewed = true
                    totalReviews += card.reviewCount
                }
            }

            let state: KnowledgeMasteryState = hasReviewed ? .reviewed : (hasLearned ? .learned : .unlearned)
            result[node.id] = KnowledgeNodeProgress(
                state: state,
                reviewCount: totalReviews,
                linkedSessionIds: matchedIds,
                linkedCardIds: matchedCards.map(\.id)
            )
        }
        return result
    }
    private static func visibleText(_ html: String?) -> String {
        guard let html else { return "" }
        return html.replacingOccurrences(of: "(?is)<(head|style|script)\\b[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "(?i)</?(p|div|br|li|h[1-6]|tr|td|th|section|article|pre|ul|ol)\\b[^>]*>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static let aliases: [String: [String]] = [
            "CN.01.03": ["电路交换", "报文交换", "分组交换", "arpanet", "阿帕网"],
            "CN.01.05": ["pdu", "协议三要素"],
            "CN.01.06": ["osi"], "CN.01.07": ["tcp/ip"],
            "CN.02.04": ["双绞线", "同轴电缆"], "CN.02.05": ["光纤"],
            "CN.01.04": ["时延", "带宽"], "CN.02.01": ["波特率", "码元"],
            "CN.03.06": ["比特填充"],
            "CN.02.02": ["奈奎斯特", "香农", "极限容量"], "CN.02.03": ["曼彻斯特", "nrzi", "基带编码", "物理层编码", "不归零", "归零"],
            "CN.03.08": ["crc"], "CN.03.09": ["海明码"], "CN.03.10": ["停止等待"],
            "CN.03.11": ["gbn", "后退n帧"], "CN.03.12": ["选择重传"],
            "CN.03.14": ["csma/cd", "csma/ca"], "CN.03.16": ["mac帧", "最小帧长"],
            "CN.03.18": ["vlan"], "CN.03.20": ["ppp"],
            "CN.03.22": ["交换机", "自学习"],
            "CN.04.05": ["ipv4", "分片"], "CN.04.06": ["nat"],
            "CN.04.07": ["cidr", "子网划分", "子网掩码", "路由聚合"],
            "CN.04.08": ["arp"], "CN.04.09": ["dhcp"], "CN.04.10": ["icmp", "traceroute"],
            "CN.04.16": ["rip", "ospf", "距离向量", "链路状态"],
            "CN.05.07": ["三次握手", "四次挥手", "tcp连接", "syn", "time_wait"],
            "CN.05.10": ["cwnd", "ssthresh", "慢开始", "快重传", "快恢复"],
            "CN.06.05": ["dns", "递归查询", "迭代查询"],
            "CN.06.06": ["ftp"], "CN.06.08": ["smtp", "pop3", "imap"],
            "CN.06.10": ["http", "持久连接"]
        ]

    private static func matchedNodeIds(metadata: [String], body: [String], catalog: KnowledgeSubjectCatalog) -> Set<String> {
        let nodes = catalog.allNodes
        let metadataText = metadata.joined(separator: " ").lowercased()
        var explicitCongestion = Set(congestionChapters(in: metadataText).values)
        if explicitCongestion.isEmpty {
            if !matchRanges("网络层", in: metadataText).isEmpty { explicitCongestion.insert("CN.04.03") }
            if !matchRanges("传输层", in: metadataText).isEmpty || !matchRanges("tcp", in: metadataText).isEmpty {
                explicitCongestion.insert("CN.05.10")
            }
        }
        var result: Set<String> = []
        for text in (metadata + body).filter({ !$0.isEmpty }) {
            guard !Task.isCancelled else { return [] }
            let text = text.lowercased()
            let localCongestion = congestionChapters(in: text)
            let candidates = nodes.flatMap { node in
                Set([node.title] + node.keywords + (aliases[node.id] ?? [])).flatMap { term in
                    matchRanges(term.lowercased(), in: text).map { (id: node.id, range: $0) }
                }
            }
            let ordered = candidates.sorted {
                $0.range.location == $1.range.location
                    ? $0.range.length > $1.range.length : $0.range.location < $1.range.location
            }
            var coveringRange: NSRange?
            let specific = ordered.filter { match in
                if let coveringRange, NSMaxRange(match.range) <= NSMaxRange(coveringRange),
                   match.range != coveringRange {
                    return false
                }
                if coveringRange == nil || NSMaxRange(match.range) > NSMaxRange(coveringRange!) {
                    coveringRange = match.range
                }
                return true
            }
            for match in specific {
                if catalog.subject == .CN && (match.id == "CN.04.03" || match.id == "CN.05.10") {
                    if nodes.first(where: { $0.id == match.id })?.title == "拥塞控制",
                       (text as NSString).substring(with: match.range) == "拥塞控制" {
                        if let chapter = localCongestion[match.range] {
                            result.insert(chapter)
                        } else if explicitCongestion.count == 1 {
                            result.formUnion(explicitCongestion)
                        }
                        continue
                    }
                }
                result.insert(match.id)
            }
        }
        return result
    }

    private static func matchRanges(_ term: String, in text: String) -> [NSRange] {
        guard !text.isEmpty, text.contains(term) else { return [] }
        guard let expression = expressions[term] else {
            preconditionFailure("Missing knowledge map expression: \(term)")
        }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range)
    }

    private static let expressions: [String: NSRegularExpression] = {
        let terms = Set((catalogs.flatMap(\.allNodes).flatMap { [$0.title] + $0.keywords }
            + aliases.values.flatMap { $0 } + ["tcp", "传输层", "网络层"]).map { $0.lowercased() })
        return Dictionary(uniqueKeysWithValues: terms.map { term in
            let term = term.lowercased()
            let escaped = NSRegularExpression.escapedPattern(for: term)
            let startsASCII = term.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
            let endsASCII = term.last.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
            let pattern = (startsASCII ? "(?<![a-z0-9_])" : "") + escaped + (endsASCII ? "(?![a-z0-9_])" : "")
            return (term, try! NSRegularExpression(pattern: pattern))
        })
    }()

    private static func congestionChapters(in text: String) -> [NSRange: String] {
        let text = text.lowercased() as NSString
        let mentions = matchRanges("拥塞控制", in: text as String)
        let qualifiers = [("tcp", "CN.05.10"), ("传输层", "CN.05.10"), ("网络层", "CN.04.03")]
            .flatMap { term, id in matchRanges(term, in: text as String).map { (range: $0, id: id) } }
            .sorted { $0.range.location < $1.range.location }
        var result: [NSRange: String] = [:]
        var firstQualifier = 0
        for mention in mentions {
            while firstQualifier < qualifiers.count && NSMaxRange(qualifiers[firstQualifier].range) < mention.location - 24 {
                firstQualifier += 1
            }
            var nearby: [(distance: Int, id: String)] = []
            var cursor = firstQualifier
            while cursor < qualifiers.count && qualifiers[cursor].range.location <= NSMaxRange(mention) + 24 {
                let qualifier = qualifiers[cursor]
                cursor += 1
                let gapStart = min(NSMaxRange(qualifier.range), NSMaxRange(mention))
                let gapEnd = max(qualifier.range.location, mention.location)
                let distance = max(0, gapEnd - gapStart)
                guard distance <= 24 else { continue }
                let gap = text.substring(with: NSRange(location: gapStart, length: distance))
                guard gap.rangeOfCharacter(from: CharacterSet(charactersIn: "。！？；.!?;\n")) == nil else { continue }
                nearby.append((distance, qualifier.id))
            }
            if let nearest = nearby.map(\.distance).min() {
                let ids = Set(nearby.filter { $0.distance == nearest }.map(\.id))
                if ids.count == 1 { result[mention] = ids.first! }
            }
        }
        return result
    }
}
