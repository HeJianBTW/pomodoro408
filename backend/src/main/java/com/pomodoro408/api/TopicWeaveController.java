package com.pomodoro408.api;

import com.pomodoro408.service.TopicWeaveService;
import com.pomodoro408.service.TopicWeaveService.WeaveRequest;
import com.pomodoro408.service.TopicWeaveService.WeaveResponse;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/topics")
public class TopicWeaveController {
    private final TopicWeaveService topicWeaveService;

    public TopicWeaveController(TopicWeaveService topicWeaveService) {
        this.topicWeaveService = topicWeaveService;
    }

    @PostMapping("/weave")
    public WeaveResponse weave(@RequestBody WeaveRequest request) {
        return topicWeaveService.weave(request);
    }
}
