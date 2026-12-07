import Foundation

public enum KnowledgeMasteryState: String, Codable, Sendable, Hashable {
    case unlearned
    case learned
    case reviewed
}

public struct KnowledgeNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let keywords: [String]

    public init(id: String, title: String, subtitle: String? = nil, keywords: [String]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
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
                    KnowledgeNode(id: "CN.01.01", title: "计算机网络的概念", subtitle: "自治计算机集合", keywords: ["计算机网络的概念", "网络的概念"]),
                    KnowledgeNode(id: "CN.01.02", title: "计算机网络的组成", subtitle: "硬件、软件、协议", keywords: ["计算机网络的组成", "网络组成"]),
                    KnowledgeNode(id: "CN.01.03", title: "计算机网络的功能", subtitle: "数据通信、资源共享、分布式处理、提高可靠性、负载均衡", keywords: ["计算机网络的功能", "网络的功能"]),
                    KnowledgeNode(id: "CN.01.04", title: "电路交换", subtitle: "建立连接、传输数据、释放连接", keywords: ["电路交换"]),
                    KnowledgeNode(id: "CN.01.05", title: "报文交换", subtitle: "存储转发、无需建立连接", keywords: ["报文交换"]),
                    KnowledgeNode(id: "CN.01.06", title: "分组交换", subtitle: "存储转发、限制报文长度", keywords: ["分组交换"]),
                    KnowledgeNode(id: "CN.01.07", title: "计算机网络分类", subtitle: "广域网、城域网、局域网、个人区域网", keywords: ["计算机网络分类", "网络分类"]),
                    KnowledgeNode(id: "CN.01.08", title: "速率", subtitle: "数据传输速率 (b/s)", keywords: ["数据传输速率", "比特率"]),
                    KnowledgeNode(id: "CN.01.09", title: "带宽", subtitle: "最高数据传输率 (Hz / b/s)", keywords: ["带宽"]),
                    KnowledgeNode(id: "CN.01.10", title: "吞吐量", subtitle: "实际数据量", keywords: ["吞吐量"]),
                    KnowledgeNode(id: "CN.01.11", title: "时延", subtitle: "发送时延、传播时延、处理时延、排队时延", keywords: ["时延", "发送时延", "传播时延", "排队时延"]),
                    KnowledgeNode(id: "CN.01.12", title: "往返时延 (RTT)", subtitle: "从数据发出到收到确认", keywords: ["往返时延", "往返时间", "rtt"]),
                    KnowledgeNode(id: "CN.01.13", title: "信道利用率", subtitle: "有数据通过时间占比", keywords: ["信道利用率"]),
                    KnowledgeNode(id: "CN.01.14", title: "分层结构", subtitle: "PDU、SDU、PCI", keywords: ["分层结构", "pdu", "sdu", "pci"]),
                    KnowledgeNode(id: "CN.01.15", title: "协议、接口、服务的概念与关系", keywords: ["协议、接口、服务", "协议三要素"]),
                    KnowledgeNode(id: "CN.01.16", title: "ISO/OSI 参考模型与 TCP/IP 模型", keywords: ["osi", "tcp/ip", "参考模型"])
                ]),
                KnowledgeChapter(id: "CN.02", indexLabel: "02", title: "物理层", nodes: [
                    KnowledgeNode(id: "CN.02.01", title: "基本概念", subtitle: "码元、信道、速率", keywords: ["码元", "波特率", "物理层基本概念"]),
                    KnowledgeNode(id: "CN.02.02", title: "信道极限容量", subtitle: "奈奎斯特定理与香农定理", keywords: ["信道极限容量", "奈奎斯特", "香农", "极限容量"]),
                    KnowledgeNode(id: "CN.02.03", title: "编码与调制", subtitle: "数字信号与模拟信号转换", keywords: ["编码与调制", "曼彻斯特", "nrzi", "基带编码", "物理层编码", "不归零", "归零"]),
                    KnowledgeNode(id: "CN.02.04", title: "双绞线、同轴电缆、光纤与无线传输介质", keywords: ["双绞线", "同轴电缆", "光纤", "无线传输介质"]),
                    KnowledgeNode(id: "CN.02.05", title: "物理层接口的特性", subtitle: "机械、电气、功能、过程", keywords: ["物理层接口", "机械特性", "电气特性"]),
                    KnowledgeNode(id: "CN.02.06", title: "中继器", subtitle: "信号再生与放大", keywords: ["中继器"]),
                    KnowledgeNode(id: "CN.02.07", title: "集线器 (Hub)", subtitle: "多端口中继器", keywords: ["集线器", "hub"])
                ]),
                KnowledgeChapter(id: "CN.03", indexLabel: "03", title: "数据链路层", nodes: [
                    KnowledgeNode(id: "CN.03.01", title: "链路管理", keywords: ["链路管理"]),
                    KnowledgeNode(id: "CN.03.02", title: "封装成帧与透明传输", keywords: ["封装成帧", "透明传输", "帧定界"]),
                    KnowledgeNode(id: "CN.03.03", title: "流量控制", subtitle: "链路层流量控制", keywords: ["链路层流量控制"]),
                    KnowledgeNode(id: "CN.03.04", title: "差错检测", keywords: ["差错检测"]),
                    KnowledgeNode(id: "CN.03.05", title: "字符计数法", keywords: ["字符计数法"]),
                    KnowledgeNode(id: "CN.03.06", title: "字节填充法", keywords: ["字节填充法", "字符填充法"]),
                    KnowledgeNode(id: "CN.03.07", title: "零比特填充法", keywords: ["零比特填充法", "比特填充"]),
                    KnowledgeNode(id: "CN.03.08", title: "违规编码法", keywords: ["违规编码法"]),
                    KnowledgeNode(id: "CN.03.09", title: "检错编码", subtitle: "奇偶校验码、循环冗余校验 (CRC)", keywords: ["检错编码", "奇偶校验", "crc"]),
                    KnowledgeNode(id: "CN.03.10", title: "纠错编码", subtitle: "海明码", keywords: ["纠错编码", "海明码"]),
                    KnowledgeNode(id: "CN.03.11", title: "停止-等待协议", keywords: ["停止-等待协议", "停止等待"]),
                    KnowledgeNode(id: "CN.03.12", title: "后退 N 帧协议 (GBN)", keywords: ["后退 n 帧", "后退n帧", "gbn"]),
                    KnowledgeNode(id: "CN.03.13", title: "选择重传协议 (SR)", keywords: ["选择重传"]),
                    KnowledgeNode(id: "CN.03.14", title: "信道划分介质访问控制", subtitle: "FDM、TDM、WDM、CDM", keywords: ["信道划分", "fdm", "tdm", "wdm", "cdm"]),
                    KnowledgeNode(id: "CN.03.15", title: "随机访问介质访问控制", subtitle: "ALOHA、CSMA、CSMA/CD、CSMA/CA", keywords: ["随机访问", "aloha", "csma/cd", "csma/ca"]),
                    KnowledgeNode(id: "CN.03.16", title: "轮询访问", subtitle: "令牌传递协议", keywords: ["轮询访问", "令牌传递"]),
                    KnowledgeNode(id: "CN.03.17", title: "局域网基本概念与体系结构", keywords: ["局域网基本概念"]),
                    KnowledgeNode(id: "CN.03.18", title: "以太网与 IEEE 802.3", keywords: ["以太网", "802.3", "mac帧", "最小帧长"]),
                    KnowledgeNode(id: "CN.03.19", title: "IEEE 802.11 无线局域网", keywords: ["无线局域网", "802.11"]),
                    KnowledgeNode(id: "CN.03.20", title: "虚拟局域网 (VLAN) 基本概念与基本原理", keywords: ["虚拟局域网", "vlan"]),
                    KnowledgeNode(id: "CN.03.21", title: "广域网基本概念", keywords: ["广域网基本概念", "广域网的基本概念"]),
                    KnowledgeNode(id: "CN.03.22", title: "点对点协议 (PPP)", keywords: ["点对点协议", "ppp"]),
                    KnowledgeNode(id: "CN.03.23", title: "网桥基本概念", keywords: ["网桥"]),
                    KnowledgeNode(id: "CN.03.24", title: "以太网交换机", subtitle: "自学习与直通转发", keywords: ["以太网交换机", "交换机", "自学习"])
                ]),
                KnowledgeChapter(id: "CN.04", indexLabel: "04", title: "网络层", nodes: [
                    KnowledgeNode(id: "CN.04.01", title: "异构网络互联", keywords: ["异构网络互联"]),
                    KnowledgeNode(id: "CN.04.02", title: "路由与转发", keywords: ["路由与转发"]),
                    KnowledgeNode(id: "CN.04.03", title: "拥塞控制", subtitle: "网络层拥塞控制", keywords: ["拥塞控制"]),
                    KnowledgeNode(id: "CN.04.04", title: "软件定义网络 (SDN) 的基本概念", keywords: ["软件定义网络", "sdn"]),
                    KnowledgeNode(id: "CN.04.05", title: "IPv4 分组首部格式", keywords: ["ipv4", "分片"]),
                    KnowledgeNode(id: "CN.04.06", title: "IPv4 地址与网络地址转换 (NAT)", keywords: ["网络地址转换", "nat"]),
                    KnowledgeNode(id: "CN.04.07", title: "划分子网与路由聚合、无分类编址 (CIDR)", keywords: ["子网划分", "划分子网", "路由聚合", "子网掩码", "cidr"]),
                    KnowledgeNode(id: "CN.04.08", title: "地址解析协议 (ARP)", keywords: ["地址解析协议", "arp"]),
                    KnowledgeNode(id: "CN.04.09", title: "动态主机配置协议 (DHCP)", keywords: ["动态主机配置协议", "dhcp"]),
                    KnowledgeNode(id: "CN.04.10", title: "网际控制报文协议 (ICMP)", keywords: ["网际控制报文协议", "icmp", "traceroute"]),
                    KnowledgeNode(id: "CN.04.11", title: "IPv6 的特点", keywords: ["ipv6 的特点", "ipv6 的主要特点"]),
                    KnowledgeNode(id: "CN.04.12", title: "IPv6 数据报基本首部", keywords: ["ipv6 数据报", "ipv6 基本首部"]),
                    KnowledgeNode(id: "CN.04.13", title: "IPv6 地址", keywords: ["ipv6 地址"]),
                    KnowledgeNode(id: "CN.04.14", title: "路由算法", subtitle: "距离-向量算法、链路状态算法", keywords: ["路由算法", "距离向量", "链路状态"]),
                    KnowledgeNode(id: "CN.04.15", title: "自治系统 (AS)", keywords: ["自治系统"]),
                    KnowledgeNode(id: "CN.04.16", title: "内部网关协议", subtitle: "RIP、OSPF", keywords: ["内部网关协议", "rip", "ospf"]),
                    KnowledgeNode(id: "CN.04.17", title: "外部网关协议", subtitle: "边界网关协议 (BGP)", keywords: ["外部网关协议", "边界网关协议", "bgp"]),
                    KnowledgeNode(id: "CN.04.18", title: "多播的概念", keywords: ["多播的概念", "多播地址"]),
                    KnowledgeNode(id: "CN.04.19", title: "网际组管理协议 (IGMP) 与多播路由协议", keywords: ["igmp", "多播路由"]),
                    KnowledgeNode(id: "CN.04.20", title: "移动 IP 的概念与通信过程", keywords: ["移动 ip"]),
                    KnowledgeNode(id: "CN.04.21", title: "路由器的组成与功能", keywords: ["路由器的组成"]),
                    KnowledgeNode(id: "CN.04.22", title: "路由表与转发表", keywords: ["路由表", "转发表"])
                ]),
                KnowledgeChapter(id: "CN.05", indexLabel: "05", title: "传输层", nodes: [
                    KnowledgeNode(id: "CN.05.01", title: "传输层的功能", subtitle: "进程间逻辑通信", keywords: ["传输层的功能", "进程间通信", "进程间逻辑通信"]),
                    KnowledgeNode(id: "CN.05.02", title: "传输层的寻址与端口", keywords: ["寻址与端口", "端口与寻址"]),
                    KnowledgeNode(id: "CN.05.03", title: "无连接服务与面向连接服务", keywords: ["无连接服务", "面向连接服务", "无连接与面向连接"]),
                    KnowledgeNode(id: "CN.05.04", title: "UDP 数据报结构", keywords: ["udp 数据报"]),
                    KnowledgeNode(id: "CN.05.05", title: "UDP 校验", keywords: ["udp 校验"]),
                    KnowledgeNode(id: "CN.05.06", title: "TCP 的特点", keywords: ["tcp 的特点"]),
                    KnowledgeNode(id: "CN.05.07", title: "TCP 报文段首部格式", keywords: ["tcp 报文段"]),
                    KnowledgeNode(id: "CN.05.08", title: "TCP 连接管理", subtitle: "三次握手与四次挥手", keywords: ["tcp 连接管理", "连接管理", "三次握手", "四次挥手", "tcp连接", "syn", "time_wait"]),
                    KnowledgeNode(id: "CN.05.09", title: "TCP 可靠传输", subtitle: "序号、确认与重传", keywords: ["tcp 可靠传输"]),
                    KnowledgeNode(id: "CN.05.10", title: "TCP 流量控制", subtitle: "滑动窗口", keywords: ["tcp 流量控制", "滑动窗口", "rwnd"]),
                    KnowledgeNode(id: "CN.05.11", title: "TCP 拥塞控制", subtitle: "慢开始、拥塞避免、快重传、快恢复", keywords: ["拥塞控制", "tcp 拥塞控制", "cwnd", "ssthresh", "慢开始", "拥塞避免", "快重传", "快恢复"])
                ]),
                KnowledgeChapter(id: "CN.06", indexLabel: "06", title: "应用层", nodes: [
                    KnowledgeNode(id: "CN.06.01", title: "客户/服务器模型 (C/S)", keywords: ["客户/服务器模型"]),
                    KnowledgeNode(id: "CN.06.02", title: "P2P 模型", keywords: ["p2p 模型"]),
                    KnowledgeNode(id: "CN.06.03", title: "层次域名空间", keywords: ["层次域名空间"]),
                    KnowledgeNode(id: "CN.06.04", title: "域名服务器", keywords: ["域名服务器"]),
                    KnowledgeNode(id: "CN.06.05", title: "域名解析过程", subtitle: "递归查询与迭代查询", keywords: ["域名解析", "dns", "递归查询", "迭代查询"]),
                    KnowledgeNode(id: "CN.06.06", title: "FTP 工作原理", subtitle: "控制连接与数据连接", keywords: ["控制连接与数据连接", "ftp"]),
                    KnowledgeNode(id: "CN.06.07", title: "电子邮件系统组成结构", keywords: ["电子邮件系统", "邮件系统组成"]),
                    KnowledgeNode(id: "CN.06.08", title: "邮件协议", subtitle: "SMTP、POP3、IMAP", keywords: ["邮件协议", "smtp", "pop3", "imap"]),
                    KnowledgeNode(id: "CN.06.09", title: "WWW 的概念与组成结构", keywords: ["www 的概念", "www 的组成"]),
                    KnowledgeNode(id: "CN.06.10", title: "超文本传输协议 (HTTP)", keywords: ["超文本传输协议", "http", "持久连接"])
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

    private static let aliases: [String: [String]] = [:]

    private static func matchedNodeIds(metadata: [String], body: [String], catalog: KnowledgeSubjectCatalog) -> Set<String> {
        let nodes = catalog.allNodes
        let metadataText = metadata.joined(separator: " ").lowercased()
        var explicitCongestion = Set(congestionChapters(in: metadataText).values)
        if explicitCongestion.isEmpty {
            if !matchRanges("网络层", in: metadataText).isEmpty { explicitCongestion.insert("CN.04.03") }
            if !matchRanges("传输层", in: metadataText).isEmpty || !matchRanges("tcp", in: metadataText).isEmpty {
                explicitCongestion.insert("CN.05.11")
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
                if catalog.subject == .CN && (match.id == "CN.04.03" || match.id == "CN.05.11") {
                    if (text as NSString).substring(with: match.range) == "拥塞控制" {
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
        let qualifiers = [("tcp", "CN.05.11"), ("传输层", "CN.05.11"), ("网络层", "CN.04.03")]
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
