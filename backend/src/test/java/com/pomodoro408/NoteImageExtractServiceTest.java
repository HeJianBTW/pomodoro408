package com.pomodoro408;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.when;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.service.DeepSeekClient;
import com.pomodoro408.service.NoteImageExtractService;
import com.pomodoro408.service.NoteImageExtractService.ExtractRequest;
import com.pomodoro408.service.NoteImageExtractService.ExtractResponse;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

@SpringBootTest
@ActiveProfiles("test")
class NoteImageExtractServiceTest {
    private static final String SAMPLE_IMG = "data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD/";

    @Autowired
    NoteImageExtractService extractService;

    @MockitoBean
    DeepSeekClient deepSeekClient;

    @Test
    void extractsAndCombinesWithUserNote() {
        when(deepSeekClient.extractNotesFromImages(anyString(), anyString(), anyList(), anyInt()))
                .thenReturn(new DeepSeekClient.ChatResult("物理层四大特性：机械、电气、功能、过程特性。", "deepseek-flash"));

        ExtractResponse resp = extractService.extract(
                new ExtractRequest("计网", "红笔圈的地方没太记住", List.of(SAMPLE_IMG)));

        assertEquals("deepseek-flash", resp.model());
        assertTrue(resp.combinedNote().startsWith("红笔圈的地方没太记住"));
        assertTrue(resp.combinedNote().contains("物理层四大特性"));
    }

    @Test
    void rejectsEmptyOrTooManyImages() {
        assertThrows(ApiException.class, () -> extractService.extract(new ExtractRequest("计网", "", List.of())));
        assertThrows(ApiException.class, () -> extractService.extract(
                new ExtractRequest("计网", "", List.of(SAMPLE_IMG, SAMPLE_IMG, SAMPLE_IMG, SAMPLE_IMG))));
    }
}
