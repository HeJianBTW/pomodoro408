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

    public init(state: KnowledgeMasteryState, reviewCount: Int, linkedSessionIds: [String]) {
        self.state = state
        self.reviewCount = reviewCount
        self.linkedSessionIds = linkedSessionIds
    }
}

public enum KnowledgeMap408 {
    public static let catalogs: [KnowledgeSubjectCatalog] = [
        KnowledgeSubjectCatalog(
            subject: .CN,
            chapters: [
                KnowledgeChapter(id: "CN.01", indexLabel: "01", title: "体系结构", nodes: [
                    KnowledgeNode(id: "CN.01.MODELS", title: "OSI七层与TCP/IP", keywords: ["osi", "tcp/ip", "五层", "四层", "七层", "体系结构"]),
                    KnowledgeNode(id: "CN.01.PROTO", title: "服务·协议·PDU", keywords: ["pdu", "协议三要素", "语法", "语义", "时序", "服务是垂直"]),
                    KnowledgeNode(id: "CN.01.SWITCH", title: "电路·报文·分组交换", keywords: ["电路交换", "报文交换", "分组交换", "阿帕网", "arpanet"]),
                    KnowledgeNode(id: "CN.01.TAXO", title: "网络分类与性能指标", keywords: ["覆盖范围", "拓扑结构", "对等网", "客户服务器", "时延", "带宽"])
                ]),
                KnowledgeChapter(id: "CN.02", indexLabel: "02", title: "物理层", nodes: [
                    KnowledgeNode(id: "CN.02.THEOREM", title: "奈奎斯特与香农定理", keywords: ["奈奎斯特", "香农", "码元", "波特率", "极限容量"]),
                    KnowledgeNode(id: "CN.02.CODING", title: "五种基带编码与调制", keywords: ["曼彻斯特", "nrzi", "不归零", "归零", "基带编码", "物理层编码"]),
                    KnowledgeNode(id: "CN.02.MEDIA", title: "传输介质与物理设备", keywords: ["双绞线", "光纤", "中继器", "集线器", "冲突域"])
                ]),
                KnowledgeChapter(id: "CN.03", indexLabel: "03", title: "数据链路层", nodes: [
                    KnowledgeNode(id: "CN.03.FRAME", title: "组帧与差错控制", keywords: ["crc", "海明码", "透明传输", "比特填充", "组帧"]),
                    KnowledgeNode(id: "CN.03.ARQ", title: "滑动窗口与ARQ协议", keywords: ["停止等待", "gbn", "选择重传", "滑动窗口", "arq"]),
                    KnowledgeNode(id: "CN.03.MAC", title: "CSMA/CD 与以太网", keywords: ["csma/cd", "csma/ca", "以太网", "最小帧长", "mac帧"]),
                    KnowledgeNode(id: "CN.03.SWITCH", title: "交换机自学习与VLAN", keywords: ["交换机", "网桥", "自学习", "vlan", "广播域"])
                ]),
                KnowledgeChapter(id: "CN.04", indexLabel: "04", title: "网络层", nodes: [
                    KnowledgeNode(id: "CN.04.IP", title: "IPv4·CIDR与子网划分", keywords: ["ipv4", "cidr", "子网掩码", "路由聚合", "nat", "分片"]),
                    KnowledgeNode(id: "CN.04.CTRL", title: "ARP·DHCP与ICMP", keywords: ["arp", "dhcp", "icmp", "traceroute"]),
                    KnowledgeNode(id: "CN.04.ROUTE", title: "RIP·OSPF与BGP路由", keywords: ["rip", "ospf", "bgp", "距离向量", "链路状态"])
                ]),
                KnowledgeChapter(id: "CN.05", indexLabel: "05", title: "传输层", nodes: [
                    KnowledgeNode(id: "CN.05.CONN", title: "TCP三次握手与四次挥手", keywords: ["三次握手", "四次挥手", "syn", "time_wait", "udp"]),
                    KnowledgeNode(id: "CN.05.CONG", title: "流量控制与拥塞控制", keywords: ["拥塞控制", "cwnd", "ssthresh", "慢开始", "快重传", "快恢复"])
                ]),
                KnowledgeChapter(id: "CN.06", indexLabel: "06", title: "应用层", nodes: [
                    KnowledgeNode(id: "CN.06.DNS", title: "DNS与FTP协议", keywords: ["dns", "域名解析", "ftp", "迭代查询", "递归查询"]),
                    KnowledgeNode(id: "CN.06.HTTP", title: "HTTP与电子邮件协议", keywords: ["http", "smtp", "pop3", "imap", "持久连接"])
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
        sessions: [StudySessionDTO]
    ) -> [String: KnowledgeNodeProgress] {
        let catalog = catalog(for: subject)
        // Pre-normalize each matching session's bounded haystack ONCE instead of N_nodes * N_sessions times.
        let indexed: [(id: String, haystack: String, isReviewed: Bool, reviewCount: Int)] = sessions.compactMap { s in
            guard s.deletedAt == nil, s.subject == subject else { return nil }
            let noteHead = s.note.map { String($0.prefix(300)) } ?? ""
            let htmlHead = s.reviewHtml.map { String($0.prefix(400)) } ?? ""
            let haystack = "\(s.topicTag ?? "")\n\(noteHead)\n\(htmlHead)".lowercased()
            return (
                id: s.id,
                haystack: haystack,
                isReviewed: s.reviewStatus == .REVIEWED,
                reviewCount: max(1, s.reviewCount ?? 1)
            )
        }

        let nodes = catalog.allNodes
        var result: [String: KnowledgeNodeProgress] = Dictionary(minimumCapacity: nodes.count)

        for node in nodes {
            var matchedIds: [String] = []
            var totalReviews = 0
            var hasReviewed = false
            var hasLearned = false
            let lowerTitle = node.title.lowercased()
            let lowerKeywords = node.keywords.map { $0.lowercased() }

            for item in indexed {
                let isMatch = item.haystack.contains(lowerTitle)
                    || lowerKeywords.contains { item.haystack.contains($0) }
                if isMatch {
                    matchedIds.append(item.id)
                    hasLearned = true
                    if item.isReviewed {
                        hasReviewed = true
                        totalReviews += item.reviewCount
                    }
                }
            }

            let state: KnowledgeMasteryState = hasReviewed ? .reviewed : (hasLearned ? .learned : .unlearned)
            result[node.id] = KnowledgeNodeProgress(
                state: state,
                reviewCount: totalReviews,
                linkedSessionIds: matchedIds
            )
        }
        return result
    }
}
