package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.domain.DomainValidator;
import com.pomodoro408.domain.SessionStatus;
import com.pomodoro408.domain.StudySessionDto;
import com.pomodoro408.domain.StudyTaskRow;
import com.pomodoro408.domain.Subject;
import com.pomodoro408.domain.TaskStatus;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.repository.StudySessionRepository;
import com.pomodoro408.repository.StudyTaskRepository;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import org.springframework.stereotype.Service;

@Service
public class StatsService {

    private static final List<Subject> CORE_SUBJECTS = List.of(Subject.DS, Subject.CO, Subject.OS, Subject.CN);

    private final StudySessionRepository sessionRepository;
    private final StudyTaskRepository taskRepository;

    public StatsService(StudySessionRepository sessionRepository, StudyTaskRepository taskRepository) {
        this.sessionRepository = sessionRepository;
        this.taskRepository = taskRepository;
    }

    public StudySummary getSummary(String fromDateStr, String toDateStr, String timezoneStr) {
        ZoneId zone = DomainValidator.parseTimezone(timezoneStr);
        LocalDate today = LocalDate.now(zone);
        LocalDate from = fromDateStr == null || fromDateStr.isBlank()
                ? today
                : DomainValidator.parseDate(fromDateStr, "fromDate");
        LocalDate to = toDateStr == null || toDateStr.isBlank()
                ? today
                : DomainValidator.parseDate(toDateStr, "toDate");
        if (from.isAfter(to)) {
            throw ApiException.validation("fromDate must be <= toDate");
        }

        String fromUtc = DomainValidator.startOfDayUtc(from, zone);
        String toUtc = DomainValidator.startOfNextDayUtc(to, zone);
        List<StudySessionDto> sessions = sessionRepository.findActiveInRange(fromUtc, toUtc);

        long totalActualSeconds = 0L;
        long totalCompletedPomodoros = 0L;
        long totalCompletedNonManual = 0L;
        long totalInterrupted = 0L;
        long generalActualSeconds = 0L;

        Map<Subject, MutableBucket> subjectBuckets = new EnumMap<>(Subject.class);
        for (Subject s : CORE_SUBJECTS) {
            subjectBuckets.put(s, new MutableBucket());
        }

        Map<LocalDate, MutableBucket> dailyBuckets = new TreeMap<>();
        long spanDays = ChronoUnit.DAYS.between(from, to) + 1;
        if (spanDays <= 366) {
            for (LocalDate d = from; !d.isAfter(to); d = d.plusDays(1)) {
                dailyBuckets.put(d, new MutableBucket());
            }
        }

        for (StudySessionDto session : sessions) {
            long sec = session.actualSeconds();
            totalActualSeconds += sec;

            boolean isCompletedOrManual =
                    session.status() == SessionStatus.COMPLETED || session.status() == SessionStatus.MANUAL;
            boolean isCompleted = session.status() == SessionStatus.COMPLETED;
            boolean isInterrupted = session.status() == SessionStatus.INTERRUPTED;

            if (isCompletedOrManual) {
                totalCompletedPomodoros++;
            }
            if (isCompleted) {
                totalCompletedNonManual++;
            }
            if (isInterrupted) {
                totalInterrupted++;
            }

            if (session.subject() == Subject.GENERAL) {
                generalActualSeconds += sec;
            } else {
                subjectBuckets.get(session.subject()).add(sec, isCompletedOrManual, isCompleted, isInterrupted);
            }

            LocalDate localDate = UtcTime.parse(session.startedAt()).atZone(zone).toLocalDate();
            dailyBuckets.computeIfAbsent(localDate, k -> new MutableBucket())
                    .add(sec, isCompletedOrManual, isCompleted, isInterrupted);
        }

        long coreTotalSeconds = CORE_SUBJECTS.stream()
                .mapToLong(s -> subjectBuckets.get(s).actualSeconds)
                .sum();

        List<SubjectSummary> coreBreakdown = new ArrayList<>(CORE_SUBJECTS.size());
        for (Subject s : CORE_SUBJECTS) {
            MutableBucket b = subjectBuckets.get(s);
            double share = coreTotalSeconds == 0 ? 0.0 : (double) b.actualSeconds / coreTotalSeconds;
            coreBreakdown.add(new SubjectSummary(
                    s, b.actualSeconds, share, b.completedPomodoros, b.interruptedCount));
        }

        List<DailySummary> daily = new ArrayList<>(dailyBuckets.size());
        for (Map.Entry<LocalDate, MutableBucket> entry : dailyBuckets.entrySet()) {
            MutableBucket b = entry.getValue();
            daily.add(new DailySummary(
                    entry.getKey().toString(), b.actualSeconds, b.completedPomodoros, b.interruptedCount));
        }

        return new StudySummary(
                from.toString(),
                to.toString(),
                zone.getId(),
                totalActualSeconds,
                totalCompletedPomodoros,
                totalInterrupted,
                computeInterruptRate(totalCompletedNonManual, totalInterrupted),
                coreBreakdown,
                generalActualSeconds,
                daily);
    }

    public WeaknessReport getWeaknessReport(Integer daysParam, String timezoneStr) {
        int days = daysParam == null ? 14 : daysParam;
        if (days < 1 || days > 365) {
            throw ApiException.validation("days must be between 1 and 365");
        }
        ZoneId zone = DomainValidator.parseTimezone(timezoneStr);
        LocalDate today = LocalDate.now(zone);
        LocalDate from = today.minusDays(days - 1L);

        String fromUtc = DomainValidator.startOfDayUtc(from, zone);
        String toUtc = DomainValidator.startOfNextDayUtc(today, zone);
        List<StudySessionDto> sessions = sessionRepository.findActiveInRange(fromUtc, toUtc);
        List<StudyTaskRow> activeTasks = taskRepository.findAllActive(null, null);

        Map<Subject, MutableBucket> buckets = new EnumMap<>(Subject.class);
        Map<Subject, Long> unfinishedTasks = new EnumMap<>(Subject.class);
        Map<Subject, Long> overdueTasks = new EnumMap<>(Subject.class);
        for (Subject s : CORE_SUBJECTS) {
            buckets.put(s, new MutableBucket());
            unfinishedTasks.put(s, 0L);
            overdueTasks.put(s, 0L);
        }

        for (StudySessionDto session : sessions) {
            MutableBucket b = buckets.get(session.subject());
            if (b == null) {
                continue;
            }
            boolean isCompletedOrManual =
                    session.status() == SessionStatus.COMPLETED || session.status() == SessionStatus.MANUAL;
            boolean isCompleted = session.status() == SessionStatus.COMPLETED;
            boolean isInterrupted = session.status() == SessionStatus.INTERRUPTED;
            b.add(session.actualSeconds(), isCompletedOrManual, isCompleted, isInterrupted);
        }

        String todayStr = today.toString();
        for (StudyTaskRow task : activeTasks) {
            if (!buckets.containsKey(task.subject()) || task.status() == TaskStatus.DONE) {
                continue;
            }
            unfinishedTasks.merge(task.subject(), 1L, Long::sum);
            if (task.dueDate() != null && task.dueDate().compareTo(todayStr) < 0) {
                overdueTasks.merge(task.subject(), 1L, Long::sum);
            }
        }

        long coreTotalSeconds = CORE_SUBJECTS.stream()
                .mapToLong(s -> buckets.get(s).actualSeconds)
                .sum();

        List<SubjectWeakness> subjects = new ArrayList<>(CORE_SUBJECTS.size());
        Subject weakest = CORE_SUBJECTS.get(0);
        long minSeconds = Long.MAX_VALUE;
        for (Subject s : CORE_SUBJECTS) {
            MutableBucket b = buckets.get(s);
            if (b.actualSeconds < minSeconds) {
                minSeconds = b.actualSeconds;
                weakest = s;
            }
            double share = coreTotalSeconds == 0 ? 0.0 : (double) b.actualSeconds / coreTotalSeconds;
            double avg = b.sessionCount == 0 ? 0.0 : (double) b.actualSeconds / b.sessionCount;
            double rate = computeInterruptRate(b.completedNonManual, b.interruptedCount);
            subjects.add(new SubjectWeakness(
                    s,
                    b.actualSeconds,
                    share,
                    b.sessionCount,
                    avg,
                    rate,
                    unfinishedTasks.get(s),
                    overdueTasks.get(s)));
        }

        return new WeaknessReport(days, from.toString(), todayStr, zone.getId(), weakest, subjects);
    }

    private double computeInterruptRate(long completedNonManual, long interrupted) {
        long denom = completedNonManual + interrupted;
        return denom == 0 ? 0.0 : (double) interrupted / denom;
    }

    private static final class MutableBucket {
        long actualSeconds;
        long sessionCount;
        long completedPomodoros;
        long completedNonManual;
        long interruptedCount;

        void add(long seconds, boolean isCompletedOrManual, boolean isCompleted, boolean isInterrupted) {
            actualSeconds += seconds;
            sessionCount++;
            if (isCompletedOrManual) {
                completedPomodoros++;
            }
            if (isCompleted) {
                completedNonManual++;
            }
            if (isInterrupted) {
                interruptedCount++;
            }
        }
    }

    public record StudySummary(
            String fromDate,
            String toDate,
            String timezone,
            long totalActualSeconds,
            long completedPomodoros,
            long interruptedCount,
            double interruptRate,
            List<SubjectSummary> coreSubjects,
            long generalActualSeconds,
            List<DailySummary> daily) {}

    public record SubjectSummary(
            Subject subject,
            long actualSeconds,
            double shareOfCore,
            long completedPomodoros,
            long interruptedCount) {}

    public record DailySummary(
            String date, long actualSeconds, long completedPomodoros, long interruptedCount) {}

    public record WeaknessReport(
            int days,
            String fromDate,
            String toDate,
            String timezone,
            Subject weakestSubject,
            List<SubjectWeakness> subjects) {}

    public record SubjectWeakness(
            Subject subject,
            long actualSeconds,
            double shareOfCore,
            long sessionCount,
            double averageSessionSeconds,
            double interruptRate,
            long unfinishedTaskCount,
            long overdueTaskCount) {}
}
