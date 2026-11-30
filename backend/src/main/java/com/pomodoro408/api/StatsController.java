package com.pomodoro408.api;

import com.pomodoro408.service.StatsService;
import com.pomodoro408.service.StatsService.StudySummary;
import com.pomodoro408.service.StatsService.WeaknessReport;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/stats")
public class StatsController {

    private final StatsService statsService;

    public StatsController(StatsService statsService) {
        this.statsService = statsService;
    }

    @GetMapping("/summary")
    public StudySummary summary(
            @RequestParam(required = false) String fromDate,
            @RequestParam(required = false) String toDate,
            @RequestParam(required = false) String timezone) {
        return statsService.getSummary(fromDate, toDate, timezone);
    }

    @GetMapping("/weakness")
    public WeaknessReport weakness(
            @RequestParam(defaultValue = "14") int days,
            @RequestParam(required = false) String timezone) {
        return statsService.getWeaknessReport(days, timezone);
    }
}
