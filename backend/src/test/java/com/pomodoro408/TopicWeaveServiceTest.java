package com.pomodoro408;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.pomodoro408.service.DeepSeekClient;
import com.pomodoro408.service.TopicWeaveService;
import com.pomodoro408.service.TopicWeaveService.CardInput;
import com.pomodoro408.service.TopicWeaveService.WeaveRequest;
import com.pomodoro408.service.TopicWeaveService.WeaveResponse;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

@SpringBootTest
@ActiveProfiles("test")
class TopicWeaveServiceTest {
    @Autowired
    TopicWeaveService topicWeaveService;

    @Autowired
    JdbcTemplate jdbcTemplate;

    @MockitoBean
    DeepSeekClient deepSeekClient;

    @Test
    void weavesCardsAndPreservesMissingCardWithoutDropping() {
        jdbcTemplate.update("DELETE FROM topic_weave_cache");
        String mockJson = """
                ```json
                {
                  "overview": "从物理编码到链路校验再到大网寻址，串起计网底层脉络。",
                  "crossInsights": [
                    {"label": "可靠传输归属", "detail": "OSI 在链路层，TCP/IP 在传输层。"}
                  ],
                  "stages": [
                    {
                      "index": "01",
                      "title": "物理与链路",
                      "nodes": [
                        {
                          "cardId": "c1",
                          "displayTitle": "五种编码",
                          "takeaway": "差分曼彻斯特遇0跳变。",
                          "bridgeToNext": "比特上网线后需校验差错"
                        },
                        {
                          "cardId": "c2",
                          "displayTitle": "CRC 校验",
                          "takeaway": "模2除法按位异或求余。",
                          "bridgeToNext": "应被清掉的尾部连接"
                        }
                      ]
                    }
                  ],
                  "gap": {
                    "title": "RIP / OSPF / BGP",
                    "reason": "笔记里提到路由协议尚未掌握。",
                    "suggestedTask": "RIP与OSPF"
                  }
                }
                ```
                """;
        when(deepSeekClient.completeJson(anyList(), anyInt()))
                .thenReturn(new DeepSeekClient.ChatResult(mockJson, "deepseek-chat"));

        WeaveRequest req = new WeaveRequest("计网", List.of(
                new CardInput("c1", "五种编码", "编码规则", "差分曼彻斯特遇0跳变"),
                new CardInput("c2", "CRC 校验", "模2除法", "学会了模2除法"),
                new CardInput("c3", "CIDR 聚合", "最长公共前缀", "寻找最长公共二进制前缀")
        ));
        WeaveResponse resp = topicWeaveService.weave(req);

        assertEquals("计网", resp.topicName());
        assertEquals(1, resp.crossInsights().size());
        assertEquals(1, resp.stages().size());
        // c3 was omitted by mock LLM but must be preserved automatically!
        assertEquals(3, resp.stages().get(0).nodes().size());
        assertEquals("c3", resp.stages().get(0).nodes().get(2).cardId());
        assertEquals("比特上网线后需校验差错", resp.stages().get(0).nodes().get(0).bridgeToNext());
        assertEquals("", resp.stages().get(0).nodes().get(1).bridgeToNext());
        assertNotNull(resp.gap());
        assertEquals("RIP / OSPF / BGP", resp.gap().title());

        // Second identical call must hit SQLite cache without invoking DeepSeek again
        WeaveResponse cached = topicWeaveService.weave(req);
        assertEquals(resp, cached);
        verify(deepSeekClient, times(1)).completeJson(anyList(), anyInt());
    }
}
