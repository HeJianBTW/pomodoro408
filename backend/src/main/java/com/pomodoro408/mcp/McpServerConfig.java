package com.pomodoro408.mcp;

import com.fasterxml.jackson.databind.ObjectMapper;
import io.modelcontextprotocol.server.McpServerFeatures;
import io.modelcontextprotocol.spec.McpSchema;
import java.util.List;
import java.util.Map;
import org.springframework.ai.tool.ToolCallbackProvider;
import org.springframework.ai.tool.method.MethodToolCallbackProvider;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

@Configuration
public class McpServerConfig {

    public static final String SUBJECTS_RESOURCE_URI = "pomodoro408://subjects";

    @Bean
    public ToolCallbackProvider pomodoroToolCallbackProvider(PomodoroMcpTools tools) {
        return MethodToolCallbackProvider.builder().toolObjects(tools).build();
    }

    @Bean
    public List<McpServerFeatures.SyncResourceSpecification> pomodoroResources(ObjectMapper objectMapper) {
        McpSchema.Resource resource = McpSchema.Resource.builder()
                .uri(SUBJECTS_RESOURCE_URI)
                .name("408 Subjects Dictionary")
                .description("408 computer science exam subjects, Chinese names, and common chapter tags.")
                .mimeType("application/json")
                .build();

        McpServerFeatures.SyncResourceSpecification spec = new McpServerFeatures.SyncResourceSpecification(
                resource,
                (exchange, request) -> {
                    try {
                        String json = objectMapper.writeValueAsString(subjectsPayload());
                        return new McpSchema.ReadResourceResult(List.of(
                                new McpSchema.TextResourceContents(
                                        SUBJECTS_RESOURCE_URI, "application/json", json)));
                    } catch (Exception ex) {
                        throw new IllegalStateException("Failed to serialize subjects resource", ex);
                    }
                });
        return List.of(spec);
    }

    private Map<String, Object> subjectsPayload() {
        return Map.of(
                "subjects",
                List.of(
                        Map.of(
                                "code", "DS",
                                "nameZh", "数据结构",
                                "nameEn", "Data Structures",
                                "chapters", List.of("线性表", "栈和队列", "串与KMP", "树与二叉树", "图", "查找", "排序")),
                        Map.of(
                                "code", "CO",
                                "nameZh", "计算机组成原理",
                                "nameEn", "Computer Organization",
                                "chapters", List.of("数据的表示与运算", "存储系统与Cache", "指令系统", "CPU与流水线", "总线", "I/O系统")),
                        Map.of(
                                "code", "OS",
                                "nameZh", "操作系统",
                                "nameEn", "Operating Systems",
                                "chapters", List.of("进程与线程", "调度与死锁", "内存管理与虚拟存储", "文件管理", "输入输出管理")),
                        Map.of(
                                "code", "CN",
                                "nameZh", "计算机网络",
                                "nameEn", "Computer Networks",
                                "chapters", List.of("物理层", "数据链路层", "网络层与路由", "传输层TCP/UDP", "应用层")),
                        Map.of(
                                "code", "GENERAL",
                                "nameZh", "综合 / 真题 / 复盘",
                                "nameEn", "General / Past Papers / Review",
                                "chapters", List.of("历年真题", "模拟套卷", "错题复盘", "考纲梳理"))));
    }
}
