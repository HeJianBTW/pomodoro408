package com.pomodoro408.config;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.api.ErrorResponse;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.util.UrlPathHelper;

@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
public class BearerTokenAuthFilter extends OncePerRequestFilter {

    private static final Logger log = LoggerFactory.getLogger(BearerTokenAuthFilter.class);
    private static final String BEARER_PREFIX = "Bearer ";

    private final AppProperties appProperties;
    private final ObjectMapper objectMapper;
    private final UrlPathHelper urlPathHelper = new UrlPathHelper();

    public BearerTokenAuthFilter(AppProperties appProperties, ObjectMapper objectMapper) {
        this.appProperties = appProperties;
        this.objectMapper = objectMapper;
    }

    @Override
    protected void doFilterInternal(
            HttpServletRequest request, HttpServletResponse response, FilterChain filterChain)
            throws ServletException, IOException {
        String path = urlPathHelper.getPathWithinApplication(request);
        if ("GET".equalsIgnoreCase(request.getMethod()) && "/actuator/health".equals(path)) {
            filterChain.doFilter(request, response);
            return;
        }
        if (!requiresAuth(path)) {
            filterChain.doFilter(request, response);
            return;
        }

        String configuredToken = appProperties.getApiToken();
        String authHeader = request.getHeader("Authorization");
        if (configuredToken == null
                || configuredToken.isBlank()
                || authHeader == null
                || !authHeader.startsWith(BEARER_PREFIX)) {
            rejectUnauthorized(request, path, response);
            return;
        }

        String providedToken = authHeader.substring(BEARER_PREFIX.length());
        boolean matched = MessageDigest.isEqual(
                configuredToken.getBytes(StandardCharsets.UTF_8),
                providedToken.getBytes(StandardCharsets.UTF_8));
        if (!matched) {
            rejectUnauthorized(request, path, response);
            return;
        }

        filterChain.doFilter(request, response);
    }

    private boolean requiresAuth(String path) {
        return path.equals("/mcp")
                || path.startsWith("/mcp/")
                || path.equals("/api/v1")
                || path.startsWith("/api/v1/");
    }

    private void rejectUnauthorized(
            HttpServletRequest request, String path, HttpServletResponse response) throws IOException {
        log.warn("Rejected unauthorized request: {} {}", request.getMethod(), path);
        response.setStatus(HttpServletResponse.SC_UNAUTHORIZED);
        response.setContentType(MediaType.APPLICATION_JSON_VALUE);
        response.setCharacterEncoding(StandardCharsets.UTF_8.name());
        ErrorResponse body = ErrorResponse.of(
                ErrorCode.UNAUTHORIZED, "Missing or invalid Bearer token", Map.of());
        objectMapper.writeValue(response.getOutputStream(), body);
    }
}
