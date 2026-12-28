package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.repository.StudySessionRepository;
import com.pomodoro408.repository.SyncSequenceRepository;
import com.pomodoro408.security.UserContext;
import com.pomodoro408.service.DeepSeekClient.ChatResult;
import com.pomodoro408.service.SyncService.SyncRequest;
import com.pomodoro408.service.SyncService.SyncSessionItem;
import jakarta.annotation.PreDestroy;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;

@Service
public class NoteImageExtractService {
    private static final Logger log = LoggerFactory.getLogger(NoteImageExtractService.class);
    private static final int MAX_IMAGES = 3;
    private static final int MAX_DATA_URL_LENGTH = 8 * 1024 * 1024;
    private static final int EXTRACT_MAX_TOKENS = 1800;
    private static final Pattern IMAGE_DATA_URL =
            Pattern.compile("^data:image/(?:jpeg|jpg|png|webp|heic);base64,[A-Za-z0-9+/=\\r\\n]+$", Pattern.CASE_INSENSITIVE);

    private static final String SYSTEM_PROMPT = """
            你是 Sumi 的学习笔记识图助手。用户刚刚结束一段专注学习，拍下了教材、PPT、iPad 笔记或手写草稿纸的照片。
            请准确识别图片中的核心知识点、概念定义、公式推导、树/流程图示关系与表格要点，整理成一份干净、准确、可直接用于复习和生成卡片的中文学习笔记。

            要求：
            1. 忠实保留图中的知识点、原例和推导过程，过滤无关的拍照背景或屏幕状态栏/导航栏杂字。
            2. 如果手写笔记中有划掉/涂改的痕迹，以最终保留的写法为准；如果发现明显的笔误或算术/概念小错，在末尾用一两句温和标注出来。
            3. 如有多张照片，按逻辑顺畅合并为一份连贯笔记，不要加寒暄开场白或结束语。
            4. 输出精炼清晰（纯文本/简洁 Markdown 列表即可，总字数一般控制在 800 字以内）。
            """;

    private final DeepSeekClient deepSeekClient;
    private final AiUsageService aiUsageService;
    private final SyncService syncService;
    private final StudySessionRepository studySessionRepository;
    private final SyncSequenceRepository syncSequenceRepository;
    private final AutoReviewCardService autoReviewCardService;
    private final SyncEvents events;
    private final TransactionTemplate transactions;

    private final ExecutorService executor = Executors.newFixedThreadPool(2, r -> {
        Thread t = new Thread(r, "photo-note-extract");
        t.setDaemon(true);
        return t;
    });

    @Autowired
    public NoteImageExtractService(
            DeepSeekClient deepSeekClient,
            AiUsageService aiUsageService,
            SyncService syncService,
            StudySessionRepository studySessionRepository,
            SyncSequenceRepository syncSequenceRepository,
            AutoReviewCardService autoReviewCardService,
            TransactionTemplate transactions, SyncEvents events) {
        this.events = events;
        this.deepSeekClient = deepSeekClient;
        this.aiUsageService = aiUsageService;
        this.syncService = syncService;
        this.studySessionRepository = studySessionRepository;
        this.syncSequenceRepository = syncSequenceRepository;
        this.autoReviewCardService = autoReviewCardService;
        this.transactions = transactions;
    }

    public NoteImageExtractService(DeepSeekClient deepSeekClient) {
        this(deepSeekClient, null, null, null, null, null, null, new SyncEvents());
    }

    @PreDestroy
    public void shutdown() {
        executor.shutdownNow();
    }

    public record ExtractRequest(String topicName, String userNote, List<String> images) {}

    public record ExtractResponse(String extractedText, String combinedNote, String model) {}

    public record SubmitWithPhotosRequest(
            SyncSessionItem session,
            String topicName,
            String userNote,
            List<String> images,
            Boolean autoGenerateCards) {}

    public record SubmitWithPhotosResponse(boolean accepted, String sessionId) {}

    public SubmitWithPhotosResponse submitWithPhotos(SubmitWithPhotosRequest request) {
        if (request == null || request.session() == null || request.session().id() == null || request.session().id().isBlank()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "专注记录数据无效");
        }
        List<String> validImages = validateImages(request.images());
        boolean autoGenerate = request.autoGenerateCards() == null || request.autoGenerateCards();

        // 1. Persist the session immediately with autoGenerateCards=false so we don't trigger premature card generation
        syncService.sync(new SyncRequest(0L, List.of(), List.of(request.session()), null, List.of(), false));

        String sessionId = request.session().id().trim();
        String topicName = request.topicName() != null && !request.topicName().isBlank()
                ? request.topicName().trim()
                : (request.session().topicTag() == null ? "" : request.session().topicTag().trim());
        String userNote = request.userNote() != null
                ? request.userNote().trim()
                : (request.session().note() == null ? "" : request.session().note().trim());
        String userId = UserContext.currentUserId();

        // 2. Run Vision extraction -> DB update -> AutoReviewCardService completely server-side
        executor.submit(() -> UserContext.runAs(userId, () -> processSessionPhotosOnServer(
                sessionId, topicName, userNote, validImages, autoGenerate)));

        return new SubmitWithPhotosResponse(true, sessionId);
    }

    private void processSessionPhotosOnServer(
            String sessionId,
            String topicName,
            String userNote,
            List<String> validImages,
            boolean autoGenerate) {
        try {
            ExtractResponse extracted = extract(new ExtractRequest(topicName, userNote, validImages));
            StudySessionDto updated = transactions.execute(status -> {
                Optional<StudySessionDto> latestOpt = studySessionRepository.findActiveById(sessionId);
                if (latestOpt.isEmpty()) {
                    return null;
                }
                StudySessionDto next = latestOpt.get()
                        .withNote(extracted.combinedNote(), UtcTime.nowString(), syncSequenceRepository.nextSeq());
                studySessionRepository.update(next);
                return next;
            });
            if (updated != null) events.changed();
            if (updated != null && autoGenerate && autoReviewCardService != null) {
                autoReviewCardService.enqueueIfEligible(updated);
            }
        } catch (Exception ex) {
            log.warn("Server-side photo note extraction failed for session {}: {}", sessionId, ex.getMessage());
            // Fallback: if user typed text, still restore clean userNote and trigger card generation
            StudySessionDto fallback = transactions.execute(status -> {
                Optional<StudySessionDto> latestOpt = studySessionRepository.findActiveById(sessionId);
                if (latestOpt.isEmpty()) {
                    return null;
                }
                String cleanFallback = userNote.isEmpty() ? null : userNote;
                StudySessionDto next = latestOpt.get()
                        .withNote(cleanFallback, UtcTime.nowString(), syncSequenceRepository.nextSeq());
                studySessionRepository.update(next);
                return next;
            });
            if (fallback != null) events.changed();
            if (fallback != null && autoGenerate && autoReviewCardService != null) {
                autoReviewCardService.enqueueIfEligible(fallback);
            }
        }
    }

    public ExtractResponse extract(ExtractRequest request) {
        if (request == null) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "请至少上传 1 张学习笔记照片");
        }
        List<String> validImages = validateImages(request.images());

        String topic = request.topicName() == null ? "" : request.topicName().trim();
        String userNote = request.userNote() == null ? "" : request.userNote().trim();

        StringBuilder userPrompt = new StringBuilder();
        if (!topic.isEmpty()) {
            userPrompt.append("本次专注主题：").append(topic).append("\n");
        }
        if (!userNote.isEmpty()) {
            userPrompt.append("用户补充的话：").append(userNote).append("\n");
        }
        userPrompt.append("请结合以上语境，识别并整理这 ").append(validImages.size()).append(" 张学习照片的核心内容。");

        long startedAt = System.currentTimeMillis();
        ChatResult result = deepSeekClient.extractNotesFromImages(
                SYSTEM_PROMPT, userPrompt.toString(), validImages, EXTRACT_MAX_TOKENS);
        if (result == null || result.answer() == null || result.answer().isBlank()) {
            throw new ApiException(HttpStatus.BAD_GATEWAY, ErrorCode.AI_UPSTREAM_ERROR, "未能从照片中识别出有效内容");
        }

        String extracted = result.answer().trim();
        if (aiUsageService != null) {
            aiUsageService.record(AiUsageService.FEATURE_VISION_EXTRACT, validImages.size());
        }
        String combined = userNote.isEmpty()
                ? extracted
                : userNote + "\n\n【拍照笔记】\n" + extracted;

        log.info(
                "Extracted study note from {} image(s) topic={} chars={} model={} elapsedMs={}",
                validImages.size(),
                topic,
                extracted.length(),
                result.model(),
                System.currentTimeMillis() - startedAt);
        return new ExtractResponse(extracted, combined, result.model());
    }

    private List<String> validateImages(List<String> rawImages) {
        if (rawImages == null || rawImages.isEmpty()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "请至少上传 1 张学习笔记照片");
        }
        if (rawImages.size() > MAX_IMAGES) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "单次最多支持识别 " + MAX_IMAGES + " 张照片");
        }
        List<String> validImages = new ArrayList<>();
        for (String raw : rawImages) {
            String trimmed = raw == null ? "" : raw.trim();
            if (trimmed.isEmpty() || trimmed.length() > MAX_DATA_URL_LENGTH || !IMAGE_DATA_URL.matcher(trimmed).matches()) {
                throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "图片格式无效或体积过大");
            }
            validImages.add(trimmed);
        }
        return validImages;
    }
}
