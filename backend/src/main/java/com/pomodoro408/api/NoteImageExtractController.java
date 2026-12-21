package com.pomodoro408.api;

import com.pomodoro408.service.NoteImageExtractService;
import com.pomodoro408.service.NoteImageExtractService.ExtractRequest;
import com.pomodoro408.service.NoteImageExtractService.ExtractResponse;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/notes")
public class NoteImageExtractController {
    private final NoteImageExtractService extractService;

    public NoteImageExtractController(NoteImageExtractService extractService) {
        this.extractService = extractService;
    }

    @PostMapping("/extract-image")
    public ExtractResponse extractImage(@RequestBody ExtractRequest request) {
        return extractService.extract(request);
    }
}
